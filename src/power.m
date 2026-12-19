#import "policy.h"
#import <CoreFoundation/CoreFoundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <Security/AuthSession.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <dispatch/dispatch.h>
#import <xpc/xpc.h>
#import <spawn.h>
#import <signal.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import <sys/resource.h>
#import <fcntl.h>
#import <errno.h>
#import <stdio.h>
#import <stdlib.h>
#import <time.h>
#import <unistd.h>

#ifndef OWNER_UID
#error Set the authorized local user at build time
#endif
#ifndef SENSOR_HASH
#error Supply the pinned code hash
#endif
#define BASE "/Library/PrivilegedHelperTools/local.ApprovedWifiAwake"
#define CONTROL "local.ApprovedWifiAwake.control"
#define GUARD "local.ApprovedWifiAwake.guard"
#define REQUIREMENT "identifier \"local.ApprovedWifiAwake\" and cdhash H\"" SENSOR_HASH "\""

// All state and timers use the serial main queue. The guard has no enable path.
static bool guard, stopping;
static uint64_t started, latest, lease, ack, connectionID, nextID, guardID, retryAt;
static uint8_t profiles[2][32];
static size_t sizes[2];
static xpc_connection_t listener, safety;
static dispatch_source_t timer, term, intr, hangup;
static uint64_t now(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
}
static void event(const char *s) {
    // Only static event names. No names, radio identifiers, raw samples or profile hashes.
    fprintf(stderr, "%lld %s %s\n", (long long)time(NULL), guard ? "guard" : "control", s);
    fflush(stderr);
}
static bool rootfile(const struct stat *st) {
    return st->st_uid == 0 && S_ISREG(st->st_mode) && (st->st_mode & 0022) == 0 &&
           st->st_nlink == 1;
}
static bool enabled(void) {
    struct stat st;
    return !stopping && lstat(BASE "/enabled", &st) == 0 && rootfile(&st) && st.st_size == 0;
}
// Length-prefixed data from an immutable, root-private copy. No plist parser or shell input.
static bool loadPair(void) {
    int fd = open(BASE "/pair", O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return false;
    struct stat st;
    uint8_t buf[67];
    bool valid = fstat(fd, &st) == 0 && rootfile(&st) && (st.st_mode & 0077) == 0 &&
                 st.st_size >= 4 && st.st_size <= 66;
    ssize_t n = valid ? read(fd, buf, sizeof buf) : -1;
    close(fd);
    if (n < 4 || n != st.st_size || !buf[0] || buf[0] > 32 || !buf[1] || buf[1] > 32 ||
        n != 2 + buf[0] + buf[1])
        return false;
    sizes[0] = buf[0];
    sizes[1] = buf[1];
    memcpy(profiles[0], buf + 2, sizes[0]);
    memcpy(profiles[1], buf + 2 + sizes[0], sizes[1]);
    return pair_matches(profiles[0], sizes[0], profiles[0], sizes[0], profiles[1], sizes[1]);
}
static bool onAC(void) {
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return false;
    CFStringRef name = IOPSGetProvidingPowerSourceType(info);
    bool ok = name && CFEqual(name, CFSTR(kIOPSACPowerValue));
    CFRelease(info);
    return ok;
}
static bool currentUser(void) {
    struct stat st;
    if (stat("/dev/console", &st) != 0 || st.st_uid != OWNER_UID) return false;
    uid_t uid = (uid_t)-1;
    CFStringRef name = SCDynamicStoreCopyConsoleUser(NULL, &uid, NULL);
    if (!name) return false;
    bool ok =
        uid == OWNER_UID && CFStringGetLength(name) > 0 && !CFEqual(name, CFSTR("loginwindow"));
    CFRelease(name);
    return ok;
}
static bool graphicSession(xpc_connection_t remote) {
    SecuritySessionId actual = 0, sid = xpc_connection_get_asid(remote);
    SessionAttributeBits flags = 0;
    return sid && SessionGetInfo(sid, &actual, &flags) == noErr && actual == sid &&
           (flags & sessionHasGraphicAccess) != 0;
}
static int readState(void) {
    io_service_t root =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!root) return -1;
    CFTypeRef p =
        IORegistryEntryCreateCFProperty(root, CFSTR("SleepDisabled"), kCFAllocatorDefault, 0);
    IOObjectRelease(root);
    if (!p) return -1;
    int result = CFGetTypeID(p) == CFBooleanGetTypeID() ? (int)CFBooleanGetValue(p) : -1;
    CFRelease(p);
    return result;
}
// Only fixed Apple executable, arguments and environment. No delegated shell or general command
// API.
static bool apply(bool value) {
    if (value && (guard || stopping || !enabled())) return false;
    char *args[] = {"/usr/bin/pmset", "disablesleep", value ? "1" : "0", NULL};
    char *env[] = {"PATH=/usr/bin:/bin:/usr/sbin:/sbin", "HOME=/var/root", "LANG=C", NULL};
    pid_t pid = 0;
    posix_spawnattr_t a;
    if (posix_spawnattr_init(&a)) return false;
    short flags = POSIX_SPAWN_CLOEXEC_DEFAULT;
    int err = posix_spawnattr_setflags(&a, flags);
    if (!err) err = posix_spawn(&pid, args[0], NULL, &a, args, env);
    posix_spawnattr_destroy(&a);
    if (err) {
        event("pmset-spawn-failed");
        return false;
    }
    int status = 0;
    for (int i = 0; i < 100; i++) {
        pid_t done = waitpid(pid, &status, WNOHANG);
        if (done == pid) {
            if (WIFEXITED(status) && WEXITSTATUS(status) == 0) {
                event(value ? "requested-on" : "requested-off");
                return true;
            }
            break;
        }
        if (done < 0 && errno != EINTR) break;
        usleep(20000);
    }
    if (waitpid(pid, &status, WNOHANG) == 0) {
        kill(pid, SIGKILL);
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
        }
    }
    event("pmset-error-or-timeout");
    return false;
}
static void invalidateLease(void) {
    lease = 0;
    ack = 0;
}
static bool permitted(void) {
    return lease && ack && authorized(onAC(), currentUser(), enabled(), lease, ack, now());
}
static void enforce(void) {
    bool ok = permitted();
    int state = readState();
    if (!ok || state < 0) {
        if (!lease || !recent(lease, now(), LEASE) || !enabled() || !onAC() || !currentUser() ||
            state < 0)
            invalidateLease();
        if (state != 0 && now() >= retryAt) {
            retryAt = now() + SEC;
            if (apply(false)) retryAt = 0;
        }
    } else if (!guard && state == 0 && now() >= retryAt && permitted()) {
        if (!apply(true) || !permitted()) {
            invalidateLease();
            apply(false);
            retryAt = now() + SEC * 5;
        }
    }
}
static void contactGuard(uint64_t stamp, bool wanted) {
    if (!safety) {
        safety = xpc_connection_create_mach_service(GUARD, dispatch_get_main_queue(),
                                                    XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
        if (!safety) {
            invalidateLease();
            return;
        }
        uint64_t id = ++guardID;
        xpc_connection_set_event_handler(safety, ^(xpc_object_t err) {
          if (id != guardID) return;
          if (xpc_get_type(err) == XPC_TYPE_ERROR) {
              if (err == XPC_ERROR_CONNECTION_INVALID) safety = NULL;
              invalidateLease();
              enforce();
          }
        });
        xpc_connection_activate(safety);
    }
    xpc_object_t m = xpc_dictionary_create_empty();
    xpc_dictionary_set_uint64(m, "sample", stamp);
    xpc_dictionary_set_bool(m, "eligible", wanted);
    uint64_t id = guardID;
    xpc_connection_send_message_with_reply(
        safety, m, dispatch_get_main_queue(), ^(xpc_object_t reply) {
          if (id != guardID || !wanted || !lease || lease != stamp) return;
          if (xpc_get_type(reply) == XPC_TYPE_DICTIONARY &&
              xpc_dictionary_get_uint64(reply, "confirmed") == stamp &&
              recent(stamp, now(), MAX_TRANSIT)) {
              ack = stamp;
          } else
              invalidateLease();
          enforce();
        });
}
static void receive(xpc_connection_t peer, xpc_object_t obj, uint64_t id) {
    if (xpc_get_type(obj) == XPC_TYPE_ERROR) {
        if (id == connectionID) {
            connectionID = 0;
            invalidateLease();
            if (!guard) contactGuard(now(), false);
            enforce();
            event("peer-disconnected");
        }
        return;
    }
    if (xpc_get_type(obj) != XPC_TYPE_DICTIONARY ||
        xpc_connection_get_euid(peer) != (guard ? 0 : OWNER_UID))
        return;
    uint64_t stamp = xpc_dictionary_get_uint64(obj, "sample"), t = now();
    bool ok = stamp >= started && stamp > latest && recent(stamp, t, MAX_TRANSIT);
    if (stamp <= t && stamp > latest) latest = stamp;
    connectionID = id;
    if (guard) {
        ok = ok && xpc_dictionary_get_bool(obj, "eligible");
    } else {
        size_t n = 0;
        const void *identity = xpc_dictionary_get_data(obj, "network", &n);
        ok = ok && graphicSession(peer) &&
             pair_matches(identity, n, profiles[0], sizes[0], profiles[1], sizes[1]);
    }
    ok = ok && enabled() && onAC() && currentUser() && recent(stamp, now(), MAX_TRANSIT);
    if (ok)
        lease = stamp;
    else
        invalidateLease();
    if (guard) {
        ack = lease;
        xpc_object_t reply = xpc_dictionary_create_reply(obj);
        if (reply) {
            xpc_dictionary_set_uint64(reply, "confirmed", lease);
            xpc_connection_send_message(peer, reply);
        }
    } else
        contactGuard(stamp, ok);
    enforce();
}
static void acceptPeer(xpc_connection_t peer) {
    if (xpc_get_type(peer) != XPC_TYPE_CONNECTION) return;
    if (!guard && xpc_connection_set_peer_code_signing_requirement(peer, REQUIREMENT) != 0) {
        xpc_connection_cancel(peer);
        event("invalid-requirement");
        return;
    }
    uint64_t id = ++nextID;
    xpc_connection_set_target_queue(peer, dispatch_get_main_queue());
    xpc_connection_set_event_handler(peer, ^(xpc_object_t msg) {
      receive(peer, msg, id);
    });
    xpc_connection_activate(peer);
}
static dispatch_source_t handleSignal(int s) {
    signal(s, SIG_IGN);
    dispatch_source_t source =
        dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, s, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
      stopping = true;
      invalidateLease();
      enforce();
      event("stopped");
      exit(0);
    });
    dispatch_activate(source);
    return source;
}
int main(int argc, char **argv) {
    if (argc == 2 && !strcmp(argv[1], "--inspect")) {
        printf("AC=%d console=%d SleepDisabled=%d\n", onAC(), currentUser(), readState());
        return 0;
    }
    if (geteuid() != 0 || argc != 2 || (strcmp(argv[1], "guard") && strcmp(argv[1], "control")))
        return 64;
    guard = !strcmp(argv[1], "guard");
    started = now();
    umask(077);
    struct rlimit core = {0, 0};
    setrlimit(RLIMIT_CORE, &core);
    term = handleSignal(SIGTERM);
    intr = handleSignal(SIGINT);
    hangup = handleSignal(SIGHUP);
    // Recover a persisted override after an unclean shutdown before accepting any new lease.
    if (guard || readState() != 0) apply(false);
    if (!guard && !loadPair()) {
        event("invalid-pair");
        return 65;
    }
    listener = xpc_connection_create_mach_service(
        guard ? GUARD : CONTROL, dispatch_get_main_queue(), XPC_CONNECTION_MACH_SERVICE_LISTENER);
    if (!listener) return 66;
    xpc_connection_set_event_handler(listener, ^(xpc_object_t peer) {
      acceptPeer(peer);
    });
    xpc_connection_activate(listener);
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, SEC / 2, SEC / 20);
    dispatch_source_set_event_handler(timer, ^{
      enforce();
    });
    dispatch_activate(timer);
    event("ready");
    dispatch_main();
}

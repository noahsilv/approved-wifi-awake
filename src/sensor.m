#import "sensor.h"
#import <dispatch/dispatch.h>
#import <xpc/xpc.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>

bool system_on_ac(void) {
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return false;
    CFStringRef source = IOPSGetProvidingPowerSourceType(info);
    bool result = source && CFEqual(source, CFSTR(kIOPSACPowerValue));
    CFRelease(info);
    return result;
}

#ifdef CLOSED_LID_EXPERIMENT
// Called only on the app's main queue. Only a system Mach service can receive this.
static xpc_connection_t channel;
static uint64_t generation;
void pulse(uint64_t sampled, const void *identity, size_t count) {
    if (!channel) {
        channel = xpc_connection_create_mach_service("local.ApprovedWifiAwake.control",
                                                     dispatch_get_main_queue(),
                                                     XPC_CONNECTION_MACH_SERVICE_PRIVILEGED);
        if (!channel) return;
        uint64_t current = ++generation;
        xpc_connection_set_event_handler(channel, ^(xpc_object_t event) {
          if (event == XPC_ERROR_CONNECTION_INVALID && current == generation) channel = NULL;
        });
        xpc_connection_activate(channel);
    }
    xpc_object_t message = xpc_dictionary_create_empty();
    xpc_dictionary_set_uint64(message, "sample", sampled);
    if (identity && count > 0 && count <= 32)
        xpc_dictionary_set_data(message, "network", identity, count);
    xpc_connection_send_message(channel, message);
}

#else
#import "policy.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

// Default mode only affects idle sleep. It never invokes pmset or uses a system service.
static IOPMAssertionID assertion;

static bool activeOpenConsole(void) {
    struct stat console;
    if (stat("/dev/console", &console) != 0 || console.st_uid != getuid()) return false;
    io_service_t root =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!root) return false;
    CFTypeRef lid =
        IORegistryEntryCreateCFProperty(root, CFSTR("AppleClamshellState"), kCFAllocatorDefault, 0);
    IOObjectRelease(root);
    bool isOpen = lid && CFEqual(lid, kCFBooleanFalse);
    if (lid) CFRelease(lid);
    return isOpen;
}

static void releaseIdle(void) {
    if (assertion) IOPMAssertionRelease(assertion);
    assertion = 0;
}

// An OS-enforced timeout releases idle protection even if the app freezes.
void pulse(uint64_t sampled, const void *identity, size_t count) {
    if (!identity || count == 0 || count > 32 || !system_on_ac() || !activeOpenConsole()) {
        releaseIdle();
        return;
    }
    uint64_t t = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!recent(sampled, t, MAX_TRANSIT)) {
        releaseIdle();
        return;
    }
    double seconds = (double)(LEASE - (t - sampled)) / SEC;
    if (assertion) {
        CFNumberRef timeout = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &seconds);
        if (!timeout) {
            releaseIdle();
            return;
        }
        IOReturn result = IOPMAssertionSetProperty(assertion, kIOPMAssertionTimeoutKey, timeout);
        CFRelease(timeout);
        if (result == kIOReturnSuccess) return;
        releaseIdle();
    }
    IOPMAssertionID id = 0;
    if (IOPMAssertionCreateWithDescription(kIOPMAssertionTypePreventUserIdleSystemSleep,
                                           CFSTR("Approved Wi-Fi on AC with the lid open"), NULL,
                                           NULL, NULL, seconds, kIOPMAssertionTimeoutActionTurnOff,
                                           &id) == kIOReturnSuccess)
        assertion = id;
}
#endif

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <sys/stat.h>
#import <stdio.h>
#import <time.h>
#import <unistd.h>

static int property(io_service_t service, CFStringRef name) {
    CFTypeRef data = IORegistryEntryCreateCFProperty(service, name, kCFAllocatorDefault, 0);
    if (!data) return -1;
    int answer = CFGetTypeID(data) == CFBooleanGetTypeID() ? (int)CFBooleanGetValue(data) : -1;
    CFRelease(data);
    return answer;
}
static int power(void) {
    CFTypeRef snapshot = IOPSCopyPowerSourcesInfo();
    if (!snapshot) return -1;
    CFStringRef s = IOPSGetProvidingPowerSourceType(snapshot);
    int result = s ? (int)CFEqual(s, CFSTR(kIOPSACPowerValue)) : -1;
    CFRelease(snapshot);
    return result;
}
static double seconds(clockid_t id) {
    return ((double)clock_gettime_nsec_np(id)) / 1e9;
}
int main(int argc, char **argv) {
    int loops = argc == 2 ? atoi(argv[1]) : 1;
    printf("epoch,continuous,awake,lid,disabled,ac,locked,external,builtinAsleep,console\n");
    io_service_t root =
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!root) return 1;
    for (int i = 0; i < loops; i++)
        @autoreleasepool {
            int lid = property(root, CFSTR("AppleClamshellState")),
                disabled = property(root, CFSTR("SleepDisabled"));
            int ac = power();
            NSDictionary *user = CFBridgingRelease(CGSessionCopyCurrentDictionary());
            int lock = user ? [user[@"CGSSessionScreenIsLocked"] boolValue] : -1;
            uint32_t n = 0;
            CGDirectDisplayID displays[16];
            int ext = -1, asleep = -1;
            if (CGGetOnlineDisplayList(16, displays, &n) == kCGErrorSuccess) {
                ext = 0;
                for (uint32_t j = 0; j < n; j++) {
                    if (CGDisplayIsBuiltin(displays[j]))
                        asleep = CGDisplayIsAsleep(displays[j]);
                    else
                        ext++;
                }
            }
            struct stat st;
            int console = stat("/dev/console", &st) == 0 && st.st_uid == getuid();
            printf("%.3f,%.3f,%.3f,%d,%d,%d,%d,%d,%d,%d\n", seconds(CLOCK_REALTIME),
                   seconds(CLOCK_MONOTONIC_RAW), seconds(CLOCK_UPTIME_RAW), lid, disabled, ac, lock,
                   ext, asleep, console);
            fflush(stdout);
            if (i < loops - 1) usleep(500000);
        }
    IOObjectRelease(root);
    return 0;
}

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

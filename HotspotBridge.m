#import "HotspotBridge.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <net/if_mib.h>

static NSString *const SharingPath = @"/System/Library/PrivateFrameworks/Sharing.framework/Sharing";
static IMP originalUpdate = NULL;

// The session only holds a weak reference to the bridge, so the bridge can be deallocated.
@interface HSBridgeReference : NSObject
@property (nonatomic, weak) HotspotBridge *bridge;
@end
@implementation HSBridgeReference
@end

static NSInteger integerProperty(id obj, const char *selector) {
    SEL sel = sel_registerName(selector);
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return 0;
    char type[32] = {0};
    method_getReturnType(m, type, sizeof(type));
    // The call must use the exact return type: reading a byte-sized result as
    // NSInteger can include undefined upper bits.
    switch (type[0]) {
        case '@': {
            id value = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
            return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
        }
        case 'B': return ((bool (*)(id, SEL))objc_msgSend)(obj, sel) ? 1 : 0;
        case 'c': return ((signed char (*)(id, SEL))objc_msgSend)(obj, sel);
        case 'C': return ((unsigned char (*)(id, SEL))objc_msgSend)(obj, sel);
        case 's': return ((short (*)(id, SEL))objc_msgSend)(obj, sel);
        case 'S': return ((unsigned short (*)(id, SEL))objc_msgSend)(obj, sel);
        case 'i': return ((int (*)(id, SEL))objc_msgSend)(obj, sel);
        case 'I': return ((unsigned int (*)(id, SEL))objc_msgSend)(obj, sel);
        case 'l': case 'q': return ((long long (*)(id, SEL))objc_msgSend)(obj, sel);
        case 'L': case 'Q': return (NSInteger)((unsigned long long (*)(id, SEL))objc_msgSend)(obj, sel);
        default: return 0;
    }
}

static BOOL usableNetworkType(NSString *name) {
    return [name isKindOfClass:[NSString class]] && name.length > 0 &&
        ![name isEqualToString:@"None"] && ![name isEqualToString:@"Unknown"];
}

// Returns e.g. "LTE" or "5G"; "cellular" is the neutral key the app localizes.
static NSString *networkTypeName(id device) {
    // Sharing.framework exports SFHotspotNetworkTypeString(networkType) -> NSString,
    // the same mapping the device description uses.
    static NSString *(*typeString)(NSInteger) = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *handle = dlopen(SharingPath.fileSystemRepresentation, RTLD_LAZY);
        if (handle) typeString = (NSString *(*)(NSInteger))dlsym(handle, "SFHotspotNetworkTypeString");
    });
    if (typeString && [device respondsToSelector:sel_registerName("networkType")]) {
        NSString *name = typeString(integerProperty(device, "networkType"));
        if (usableNetworkType(name)) return name;
    }
    // Fallback if the function or property disappears: parse the description.
    NSString *description = [device description];
    NSRange start = [description rangeOfString:@"network type: "];
    if (start.location != NSNotFound) {
        NSUInteger begin = NSMaxRange(start);
        NSRange end = [description rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@",>"]
                                                   options:0 range:NSMakeRange(begin, description.length - begin)];
        if (end.location != NSNotFound) {
            NSString *name = [[description substringWithRange:NSMakeRange(begin, end.location - begin)]
                              stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (usableNetworkType(name)) return name;
        }
    }
    return @"cellular";
}

static void observedUpdate(id self, SEL cmd, id devices) {
    HSBridgeReference *reference = objc_getAssociatedObject(self, @selector(onDevices));
    HotspotBridge *bridge = reference.bridge;
    if (bridge && [devices isKindOfClass:[NSArray class]]) {
        NSMutableArray *result = [NSMutableArray array];
        for (id device in (NSArray *)devices) {
            // Read directly from SFRemoteHotspotDevice; no system logs.
            if (![device respondsToSelector:sel_registerName("deviceName")]) continue;
            NSString *name = ((id (*)(id, SEL))objc_msgSend)(device, sel_registerName("deviceName"));
            if (![name isKindOfClass:[NSString class]]) continue;
            NSInteger bars = integerProperty(device, "signalStrength");
            NSInteger battery = integerProperty(device, "batteryLife");
            // Charging is optional in the private API. Only use it when exposed.
            BOOL charging = NO;
            if ([device respondsToSelector:sel_registerName("isCharging")]) {
                charging = integerProperty(device, "isCharging") != 0;
            } else if ([device respondsToSelector:sel_registerName("charging")]) {
                charging = integerProperty(device, "charging") != 0;
            }
            [result addObject:@{ @"name": name, @"technology": networkTypeName(device),
                                 @"bars": @(bars), @"battery": @(battery), @"charging": @(charging) }];
        }
        NSArray *snapshot = [result copy];
        dispatch_async(dispatch_get_main_queue(), ^{ if (bridge.onDevices) bridge.onDevices(snapshot); });
    }
    if (originalUpdate) ((void (*)(id, SEL, id))originalUpdate)(self, cmd, devices);
}

@implementation HotspotBridge {
    id _session;
}
- (BOOL)running { return _session != nil; }
- (BOOL)start {
    if (_session) return YES;
    dlopen(SharingPath.fileSystemRepresentation, RTLD_LAZY);
    Class base = objc_getClass("SFRemoteHotspotSession");
    SEL update = sel_registerName("updatedFoundDeviceList:");
    Method method = base ? class_getInstanceMethod(base, update) : NULL;
    if (!method) return NO;
    Class subclass = objc_getClass("HSObservedHotspotSessionV3");
    if (!subclass) {
        subclass = objc_allocateClassPair(base, "HSObservedHotspotSessionV3", 0);
        if (!subclass) return NO;
        originalUpdate = method_getImplementation(method);
        class_addMethod(subclass, update, (IMP)observedUpdate, method_getTypeEncoding(method));
        objc_registerClassPair(subclass);
    }
    _session = [[subclass alloc] init];
    if (!_session) return NO;
    HSBridgeReference *reference = [HSBridgeReference new];
    reference.bridge = self;
    objc_setAssociatedObject(_session, @selector(onDevices), reference, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    ((void (*)(id, SEL))objc_msgSend)(_session, sel_registerName("startBrowsing"));
    return YES;
}
- (void)refresh {
    if (!_session) return;
    ((void (*)(id, SEL))objc_msgSend)(_session, sel_registerName("stopBrowsing"));
    ((void (*)(id, SEL))objc_msgSend)(_session, sel_registerName("startBrowsing"));
}
- (void)stop {
    if (!_session) return;
    ((void (*)(id, SEL))objc_msgSend)(_session, sel_registerName("stopBrowsing"));
    objc_setAssociatedObject(_session, @selector(onDevices), nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    _session = nil;
}
- (void)dealloc { [self stop]; }
@end

BOOL HSInterfaceByteCount(NSString *interfaceName, uint64_t *bytes) {
    unsigned int index = if_nametoindex(interfaceName.UTF8String);
    if (index == 0 || !bytes) return NO;
    // NET_RT_IFLIST2 can report wrapped 32-bit values; the interface MIB has the full counters.
    int mib[6] = { CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, (int)index, IFDATA_GENERAL };
    struct ifmibdata data;
    size_t length = sizeof(data);
    if (sysctl(mib, 6, &data, &length, NULL, 0) != 0) return NO;
    *bytes = data.ifmd_data.ifi_ibytes + data.ifmd_data.ifi_obytes;
    return YES;
}

#import <Foundation/Foundation.h>

@interface HotspotBridge : NSObject
@property (nonatomic, copy) void (^onDevices)(NSArray<NSDictionary<NSString *, id> *> *devices);
@property (nonatomic, readonly) BOOL running;
- (BOOL)start;
- (void)refresh;
- (void)stop;
@end

// Total bytes received and sent on an interface since boot (64-bit, same source as netstat).
// Returns NO if the interface does not exist.
BOOL HSInterfaceByteCount(NSString *interfaceName, uint64_t *bytes);

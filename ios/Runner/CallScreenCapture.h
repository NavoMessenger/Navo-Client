#import <Foundation/Foundation.h>

/// A single ReplayKit grant, scoped to one call. Captures only this app.
@interface CallScreenCapture : NSObject
- (void)publish:(void (^)(NSData* i420, int64_t timestampMs))handler;
@property(atomic, copy) void (^onInterrupted)(void);
@property(atomic, readonly) BOOL ready;
- (void)prepare:(void (^)(BOOL granted, NSString* failure))completion;
- (void)sendFailed;
- (void)stop;
@end

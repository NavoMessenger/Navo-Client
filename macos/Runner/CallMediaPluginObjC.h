#import <FlutterMacOS/FlutterMacOS.h>

NS_ASSUME_NONNULL_BEGIN

@interface CallMediaPluginObjC : NSObject <FlutterPlugin>
+ (void)registerWithRegistrar:(id<FlutterPluginRegistrar>)registrar;
+ (NSObject*)createViewAttachmentWithRegistrar:(id<FlutterPluginRegistrar>)registrar;
+ (void)disposeViewAttachment:(NSObject*)attachment;
@end

NS_ASSUME_NONNULL_END

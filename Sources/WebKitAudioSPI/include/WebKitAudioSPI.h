#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface VerticalAudioObservation : NSObject
+ (nullable instancetype)observe:(NSObject *)view change:(void (^)(BOOL audible))change;
- (void)invalidate;
@end

BOOL VerticalSetPageAudioMuted(NSObject *view, BOOL muted);
BOOL VerticalPageHasDisplayCapture(NSObject *view);
BOOL VerticalSetAllowsPictureInPictureMediaPlayback(NSObject *preferences, BOOL allowed);
BOOL VerticalWindowOcclusionDetectionEnabled(NSObject *webView);
BOOL VerticalSetWindowOcclusionDetectionEnabled(NSObject *webView, BOOL enabled);

NS_ASSUME_NONNULL_END

#import "WebKitAudioSPI.h"
#include <string.h>

static NSString * const AudioKey = @"_isPlayingAudio";
static char AudioContext;

@implementation VerticalAudioObservation {
    __weak NSObject *_view;
    void (^_change)(BOOL);
}

+ (instancetype)observe:(NSObject *)view change:(void (^)(BOOL))change {
    if (![view respondsToSelector:NSSelectorFromString(AudioKey)]) return nil;

    VerticalAudioObservation *observation = [[self alloc] init];
    @try {
        if (![[view valueForKey:AudioKey] isKindOfClass:NSNumber.class]) return nil;
        observation->_change = [change copy];
        [view addObserver:observation forKeyPath:AudioKey options:NSKeyValueObservingOptionNew context:&AudioContext];
        observation->_view = view;
        return observation;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

- (void)invalidate {
    NSObject *view = _view;
    _view = nil;
    _change = nil;
    if (!view) return;
    @try {
        [view removeObserver:self forKeyPath:AudioKey context:&AudioContext];
    } @catch (__unused NSException *exception) {
        // WebKit may have removed the registration while tearing down.
    }
}

- (void)dealloc {
    [self invalidate];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if (context != &AudioContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    id value = change[NSKeyValueChangeNewKey];
    if ([value isKindOfClass:NSNumber.class] && _change) _change([value boolValue]);
}

@end

BOOL VerticalSetPageAudioMuted(NSObject *view, BOOL muted) {
    SEL getter = NSSelectorFromString(@"_mediaMutedState");
    SEL setter = NSSelectorFromString(@"_setPageMuted:");
    if (![view respondsToSelector:getter] || ![view respondsToSelector:setter]) return NO;

    @try {
        NSMethodSignature *read = [view methodSignatureForSelector:getter];
        NSMethodSignature *write = [view methodSignatureForSelector:setter];
        if (!read || !write || read.numberOfArguments != 2 || write.numberOfArguments != 3 ||
            strcmp(read.methodReturnType, @encode(NSUInteger)) ||
            strcmp([write getArgumentTypeAtIndex:2], @encode(NSUInteger)) ||
            strcmp(write.methodReturnType, @encode(void))) return NO;

        NSNumber *state = [view valueForKey:@"_mediaMutedState"];
        if (![state isKindOfClass:NSNumber.class]) return NO;
        NSUInteger flags = state.unsignedIntegerValue;
        NSUInteger desired = muted ? flags | 1 : flags & ~(NSUInteger)1;
        if (desired != flags) {
            NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:write];
            invocation.selector = setter;
            [invocation setArgument:&desired atIndex:2];
            [invocation invokeWithTarget:view];
        }
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

BOOL VerticalPageHasDisplayCapture(NSObject *view) {
    NSString *key = @"_displayCaptureState";
    if (![view respondsToSelector:NSSelectorFromString(key)]) return NO;
    @try {
        return [[view valueForKey:key] integerValue] != 0;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static BOOL VerticalInvokeBoolSetter(NSObject *target, NSString *selectorName, BOOL value) {
    SEL setter = NSSelectorFromString(selectorName);
    if (![target respondsToSelector:setter]) return NO;
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:setter];
        if (!sig || sig.numberOfArguments != 3 ||
            strcmp([sig getArgumentTypeAtIndex:2], @encode(BOOL)) ||
            strcmp(sig.methodReturnType, @encode(void))) return NO;
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:sig];
        invocation.selector = setter;
        [invocation setArgument:&value atIndex:2];
        [invocation invokeWithTarget:target];
        return YES;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

BOOL VerticalSetAllowsPictureInPictureMediaPlayback(NSObject *preferences, BOOL allowed) {
    return VerticalInvokeBoolSetter(preferences, @"_setAllowsPictureInPictureMediaPlayback:", allowed);
}

BOOL VerticalWindowOcclusionDetectionEnabled(NSObject *webView) {
    SEL getter = NSSelectorFromString(@"_windowOcclusionDetectionEnabled");
    if (![webView respondsToSelector:getter]) return NO;
    @try {
        NSMethodSignature *sig = [webView methodSignatureForSelector:getter];
        if (!sig || sig.numberOfArguments != 2 ||
            strcmp(sig.methodReturnType, @encode(BOOL))) return NO;
        NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:sig];
        invocation.selector = getter;
        [invocation invokeWithTarget:webView];
        BOOL enabled = NO;
        [invocation getReturnValue:&enabled];
        return enabled;
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

BOOL VerticalSetWindowOcclusionDetectionEnabled(NSObject *webView, BOOL enabled) {
    return VerticalInvokeBoolSetter(webView, @"_setWindowOcclusionDetectionEnabled:", enabled);
}

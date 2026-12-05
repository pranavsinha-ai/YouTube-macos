#import <TargetConditionals.h>

#if TARGET_OS_IOS
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

// Defensive iPadOS/iOS 27.2+ guard for UIKit's gesture touch-delay crash:
//   NSInvalidArgumentException: *** -[__NSArrayM insertObject:atIndex:]: object cannot be nil
// inside -[UIGestureRecognizer _delayTouchesForEvent:inPhase:].
//
// In iOS 27.2.1 Release builds, _delayTouchesForEventIfNeeded: / _delayActiveEventsToRespondersIfNeeded
// may bypass objc_msgSend when calling _delayTouchesForEvent:inPhase:. Hooking at both the
// gesture-recognizer level AND UIWindow/UIApplication sendEvent: ensures:
//   1. Any gesture recognizer touching an event with nil delayedEventComponentDispatcher is repaired
//      from UIApplication's shared dispatcher before UIGestureEnvironment updates.
//   2. Any exception still raised inside UIKitCore's touch-delay pipeline is caught and logged cleanly
//      without terminating the app, and offending non-pan touch-delay recognizers are disarmed.

static IMP sOrigDelayTouchesForEventInPhase = NULL;
static IMP sOrigDelayTouchForEvent = NULL;
static IMP sOrigDelayTouchesForEventIfNeeded = NULL;
static IMP sOrigDelayActiveEvents = NULL;
static IMP sOrigWindowSendEvent = NULL;
static IMP sOrigAppSendEvent = NULL;

static id TubePadSharedDispatcher(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) { return nil; }
    SEL appSel = NSSelectorFromString(@"_gestureDelayedEventComponentDispatcher");
    if (![app respondsToSelector:appSel]) { return nil; }
    return ((id (*)(id, SEL))objc_msgSend)(app, appSel);
}

static BOOL TubePadEnsureDispatcherIfAvailable(UIGestureRecognizer *gr) {
    if (!gr) { return NO; }
    SEL getSel = NSSelectorFromString(@"delayedEventComponentDispatcher");
    if (![gr respondsToSelector:getSel]) { return YES; }
    id disp = ((id (*)(id, SEL))objc_msgSend)(gr, getSel);
    if (disp != nil) { return YES; }

    id shared = TubePadSharedDispatcher();
    if (shared != nil) {
        SEL setSel = NSSelectorFromString(@"setDelayedEventComponentDispatcher:");
        if ([gr respondsToSelector:setSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(gr, setSel, shared);
            disp = ((id (*)(id, SEL))objc_msgSend)(gr, getSel);
            if (disp != nil) { return YES; }
        }
    }
    return NO;
}

static void TubePadRepairEventRecognizers(UIWindow *window, UIEvent *event, BOOL disarmDelayFlagsOnNilDispatcher) {
    for (UIGestureRecognizer *gr in window.gestureRecognizers) {
        if (!TubePadEnsureDispatcherIfAvailable(gr) && disarmDelayFlagsOnNilDispatcher) {
            gr.delaysTouchesBegan = NO;
            gr.delaysTouchesEnded = NO;
        }
    }
    if (![event isKindOfClass:[UIEvent class]] || event.type != UIEventTypeTouches) {
        return;
    }
    NSSet<UITouch *> *touches = [event allTouches];
    for (UITouch *touch in touches) {
        for (UIGestureRecognizer *gr in touch.gestureRecognizers) {
            if (!TubePadEnsureDispatcherIfAvailable(gr) && disarmDelayFlagsOnNilDispatcher) {
                gr.delaysTouchesBegan = NO;
                gr.delaysTouchesEnded = NO;
            }
        }
        UIView *v = touch.view;
        while (v != nil) {
            for (UIGestureRecognizer *gr in v.gestureRecognizers) {
                if (!TubePadEnsureDispatcherIfAvailable(gr) && disarmDelayFlagsOnNilDispatcher) {
                    gr.delaysTouchesBegan = NO;
                    gr.delaysTouchesEnded = NO;
                }
            }
            v = v.superview;
        }
    }
}

static void TubePadLogAndRecoverFromException(NSException *exception, UIWindow *window, UIEvent *event, const char *site) {
    NSLog(@"[TubePad] Guarded UIKit exception at %s (%@): %@", site, exception.name, exception.reason);
    for (UIGestureRecognizer *gr in window.gestureRecognizers) {
        if (![gr isKindOfClass:[UIPanGestureRecognizer class]]) {
            gr.delaysTouchesBegan = NO;
            gr.delaysTouchesEnded = NO;
        }
        TubePadEnsureDispatcherIfAvailable(gr);
    }
    if ([event isKindOfClass:[UIEvent class]] && event.type == UIEventTypeTouches) {
        for (UITouch *touch in [event allTouches]) {
            NSLog(@"[TubePad] Touch view=%@ phase=%ld recognizers=%lu",
                  NSStringFromClass([touch.view class]),
                  (long)touch.phase,
                  (unsigned long)touch.gestureRecognizers.count);
            for (UIGestureRecognizer *gr in touch.gestureRecognizers) {
                if (![gr isKindOfClass:[UIPanGestureRecognizer class]]) {
                    gr.delaysTouchesBegan = NO;
                    gr.delaysTouchesEnded = NO;
                }
                TubePadEnsureDispatcherIfAvailable(gr);
            }
            UIView *v = touch.view;
            while (v != nil) {
                for (UIGestureRecognizer *gr in v.gestureRecognizers) {
                    if (![gr isKindOfClass:[UIPanGestureRecognizer class]]) {
                        gr.delaysTouchesBegan = NO;
                        gr.delaysTouchesEnded = NO;
                    }
                    TubePadEnsureDispatcherIfAvailable(gr);
                }
                v = v.superview;
            }
        }
    }
}

static void tubepad_delayTouchesForEvent_inPhase(id self, SEL _cmd, id event, NSInteger phase) {
    if (!sOrigDelayTouchesForEventInPhase) { return; }
    if (!TubePadEnsureDispatcherIfAvailable((UIGestureRecognizer *)self)) {
        return;
    }
    @try {
        ((void (*)(id, SEL, id, NSInteger))sOrigDelayTouchesForEventInPhase)(self, _cmd, event, phase);
    } @catch (NSException *exception) {
        NSLog(@"[TubePad] Guarded _delayTouchesForEvent:inPhase: on %@: %@",
              NSStringFromClass([self class]), exception.reason);
    }
}

static void tubepad_delayTouch_forEvent(id self, SEL _cmd, id touch, id event) {
    if (!sOrigDelayTouchForEvent) { return; }
    if (!TubePadEnsureDispatcherIfAvailable((UIGestureRecognizer *)self)) {
        return;
    }
    @try {
        ((void (*)(id, SEL, id, id))sOrigDelayTouchForEvent)(self, _cmd, touch, event);
    } @catch (NSException *exception) {
        NSLog(@"[TubePad] Guarded _delayTouch:forEvent: on %@: %@",
              NSStringFromClass([self class]), exception.reason);
    }
}

static void tubepad_delayTouchesForEventIfNeeded(id self, SEL _cmd, id event) {
    if (!sOrigDelayTouchesForEventIfNeeded) { return; }
    if (!TubePadEnsureDispatcherIfAvailable((UIGestureRecognizer *)self)) {
        return;
    }
    @try {
        ((void (*)(id, SEL, id))sOrigDelayTouchesForEventIfNeeded)(self, _cmd, event);
    } @catch (NSException *exception) {
        UIGestureRecognizer *gr = (UIGestureRecognizer *)self;
        gr.delaysTouchesBegan = NO;
        gr.delaysTouchesEnded = NO;
        NSLog(@"[TubePad] Guarded _delayTouchesForEventIfNeeded: on %@ (view=%@): %@",
              NSStringFromClass([gr class]), NSStringFromClass([gr.view class]), exception.reason);
    }
}

static void tubepad_delayActiveEventsToRespondersIfNeeded(id self, SEL _cmd) {
    if (!sOrigDelayActiveEvents) { return; }
    if (!TubePadEnsureDispatcherIfAvailable((UIGestureRecognizer *)self)) {
        return;
    }
    @try {
        ((void (*)(id, SEL))sOrigDelayActiveEvents)(self, _cmd);
    } @catch (NSException *exception) {
        UIGestureRecognizer *gr = (UIGestureRecognizer *)self;
        gr.delaysTouchesBegan = NO;
        gr.delaysTouchesEnded = NO;
        NSLog(@"[TubePad] Guarded _delayActiveEventsToRespondersIfNeeded on %@ (view=%@): %@",
              NSStringFromClass([gr class]), NSStringFromClass([gr.view class]), exception.reason);
    }
}

static void tubepad_window_sendEvent(id self, SEL _cmd, id event) {
    if (!sOrigWindowSendEvent) { return; }
    TubePadRepairEventRecognizers((UIWindow *)self, (UIEvent *)event, YES);
    @try {
        ((void (*)(id, SEL, id))sOrigWindowSendEvent)(self, _cmd, event);
    } @catch (NSException *exception) {
        TubePadLogAndRecoverFromException(exception, (UIWindow *)self, (UIEvent *)event, "UIWindow.sendEvent:");
    }
}

static void tubepad_app_sendEvent(id self, SEL _cmd, id event) {
    if (!sOrigAppSendEvent) { return; }
    @try {
        ((void (*)(id, SEL, id))sOrigAppSendEvent)(self, _cmd, event);
    } @catch (NSException *exception) {
        UIWindow *win = [event isKindOfClass:[UIEvent class]] ? [[(UIEvent *)event allTouches] anyObject].window : nil;
        TubePadLogAndRecoverFromException(exception, win, (UIEvent *)event, "UIApplication.sendEvent:");
    }
}

@interface TubePadIOSGestureDelayGuard : NSObject
@end

@implementation TubePadIOSGestureDelayGuard

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class grCls = [UIGestureRecognizer class];

        Method m1 = class_getInstanceMethod(grCls, NSSelectorFromString(@"_delayTouchesForEvent:inPhase:"));
        if (m1) {
            sOrigDelayTouchesForEventInPhase = method_setImplementation(m1, (IMP)tubepad_delayTouchesForEvent_inPhase);
        }

        Method m2 = class_getInstanceMethod(grCls, NSSelectorFromString(@"_delayTouch:forEvent:"));
        if (m2) {
            sOrigDelayTouchForEvent = method_setImplementation(m2, (IMP)tubepad_delayTouch_forEvent);
        }

        Method m3 = class_getInstanceMethod(grCls, NSSelectorFromString(@"_delayTouchesForEventIfNeeded:"));
        if (m3) {
            sOrigDelayTouchesForEventIfNeeded = method_setImplementation(m3, (IMP)tubepad_delayTouchesForEventIfNeeded);
        }

        Method m4 = class_getInstanceMethod(grCls, NSSelectorFromString(@"_delayActiveEventsToRespondersIfNeeded"));
        if (m4) {
            sOrigDelayActiveEvents = method_setImplementation(m4, (IMP)tubepad_delayActiveEventsToRespondersIfNeeded);
        }

        Method mWin = class_getInstanceMethod([UIWindow class], @selector(sendEvent:));
        if (mWin) {
            sOrigWindowSendEvent = method_setImplementation(mWin, (IMP)tubepad_window_sendEvent);
        }

        Method mApp = class_getInstanceMethod([UIApplication class], @selector(sendEvent:));
        if (mApp) {
            sOrigAppSendEvent = method_setImplementation(mApp, (IMP)tubepad_app_sendEvent);
        }

        NSLog(@"[TubePad] Installed iPadOS UIKit gesture delay guard.");
    });
}

@end
#endif

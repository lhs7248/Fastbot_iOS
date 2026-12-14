#import <Foundation/Foundation.h>
#import <math.h>

// XCTest's interaction options are private and may change across SDKs.
// Use the synchronous block only when the ABI matches. Never resend a gesture.
static inline BOOL FBHasInteractionOptions(NSObject *app) {
    SEL sel=NSSelectorFromString(@"_performWithInteractionOptions:block:");
    if (![app respondsToSelector:sel]) return NO;
    NSMethodSignature *sig=[app methodSignatureForSelector:sel];
    return sig.numberOfArguments==4 && !strcmp(sig.methodReturnType,@encode(void)) &&
        (!strcmp([sig getArgumentTypeAtIndex:2],@encode(NSUInteger)) ||
         !strcmp([sig getArgumentTypeAtIndex:2],@encode(unsigned int))) &&
        !strcmp([sig getArgumentTypeAtIndex:3],"@?");
}
static inline void FBScopedInteraction(NSObject *app, BOOL enabled, void (^block)(void)) {
    if (!enabled || !FBHasInteractionOptions(app)) { block(); return; }
    SEL sel=NSSelectorFromString(@"_performWithInteractionOptions:block:");
    NSMethodSignature *signature=[app methodSignatureForSelector:sel];
    if (!strcmp([signature getArgumentTypeAtIndex:2],@encode(unsigned int))) {
        typedef void (*Perform32)(id,SEL,unsigned int,void (^)(void));
        ((Perform32)[app methodForSelector:sel])(app,sel,3u,block);
        return;
    }
    typedef void (*Perform)(id,SEL,NSUInteger,void (^)(void));
    Perform perform=(Perform)[app methodForSelector:sel];
    // The explorer validates the live target before dispatch and observes
    // the next tree after the gesture. Never wait for unrelated animations.
    perform(app,sel,1u|2u,block);
}

// Conservative lower bound. Do not estimate a usable fraction of a stalled
// observation/dispatch cycle. Relaunch intervals are accounted separately.
static inline double FBStalledSeconds(double cycle,double overlap,double blockedGestures) {
    double net=MAX(0,cycle-MAX(0,overlap));
    // A dense tree can take seconds to serialize without any idle wait.
    // Charge slow native dispatches directly, and cover long uninstrumented
    // stalls without double charging the same period.
    return net>=10 ? net : MIN(net,blockedGestures);
}
static inline double FBActiveSeconds(double wall,double launch,double recovery,double stalled,double tail) {
    return MAX(0,wall-launch-recovery-stalled-tail);
}

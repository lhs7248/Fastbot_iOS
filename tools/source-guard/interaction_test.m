#import "FBInteractionEvidence.h"
int main(void) { @autoreleasepool {
    NSArray *screen=@[@0,@0,@390,@850], *off=@[@0,@900,@40,@45];
    NSCAssert(FBOffscreenBranch(screen,off,YES,NO),@"outside leaf");
    NSCAssert(!FBOffscreenBranch(screen,off,NO,NO),@"wrapper may have visible children");
    NSCAssert(FBOffscreenBranch(screen,off,NO,YES),@"outside native row");
    NSCAssert(!FBOffscreenBranch(screen,@[@0,@830,@40,@45],YES,NO),@"partly visible leaf");
    NSString *fixture=NSProcessInfo.processInfo.environment[@"FASTBOT_PREVIEW_REPLAY"];
    if (fixture.length) {
        NSData *data=[NSData dataWithContentsOfFile:fixture];
        NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
        NSCAssert(FBPreviewSurface(snapshot),@"passive centered preview");
    }
    NSCAssert(!FBPreviewSurface(@{@"frame":screen}),@"empty tree is insufficient");
    NSDictionary *before=@{@"act":@"SCROLL_TOP_DOWN",@"fingerprint":@"a",@"activity":@"p",@"path":@[@1],
                           @"viewport":@[@[@"id",@"one",@[]]]};
    NSDictionary *effect=@{@"act":before[@"act"],@"beforeFingerprint":@"a",@"effect":@"changed"};
    NSMutableDictionary *page=[@{@"activityKey":@"p",@"candidates":@[@{@"entryToken":@"id",@"nativePath":@[@1,@2],@"label":@"one"},
        @{@"entryToken":@"clock",@"nativePath":@[@2,@1],@"label":@"updated"}]} mutableCopy];
    NSCAssert([FBActionOutcome(before,effect,page,NO) isEqual:@"no_change"],@"unrelated label");
    page[@"candidates"]=@[@{@"entryToken":@"id",@"nativePath":@[@1,@2],@"label":@"two"}];
    NSCAssert([FBActionOutcome(before,effect,page,NO) isEqual:@"viewport_changed"],@"visible records");
    NSCAssert([FBActionOutcome(before,nil,page,NO) isEqual:@"unknown"],@"missing observation");
    NSCAssert(FBUnsafeInteraction(@"提交任务") && FBUnsafeInteraction(@"Start Meeting") &&
              !FBUnsafeInteraction(@"Record 1") && !FBUnsafeInteraction(@"取消注销"),@"risk scope");
    NSCAssert(FBUnsafeInteraction(@"打电话") && FBUnsafeInteraction(@"打電話") &&
              FBUnsafeInteraction(@"+1 (555) 010-0000") && FBUnsafeInteraction(@"Dial") &&
              !FBUnsafeInteraction(@"电话记录") && !FBUnsafeInteraction(@"2026年"), @"dialing risk");
    NSDictionary *camera=@{@"children":@[@{@"label":@"相机选取器"},@{@"label":@"视频"}]};
    NSCAssert(FBCaptureSurface(camera),@"camera controls");
    NSDictionary *gallery=@{@"children":@[@{@"label":@"照片"},@{@"label":@"视频"}]};
    NSCAssert(!FBCaptureSurface(gallery),@"ordinary media tabs");
    NSDictionary *d=@{@"reason":@"no_hittable_target",@"lookups":@[@{@"reason":@"no_live_match"}]};
    NSCAssert([FBLookupOutcome(d) isEqual:@"no_live_match"],@"lookup loss");
} return 0; }

#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import "FBVisualObstruction.h"
#import "FBTreeAdapter.h"
#import "FBPhotoPermission.h"
#import "FBRecoverableActionIssue.h"
#import "FBOutcomeReserve.h"
#import "FBSystemCredentialPrompt.h"
#import "FBFrontierEvidenceBudget.h"

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSDictionary *inner=@{@"kind":@"other",@"label":@"取消",@"frame":@[@50,@420,@140,@44],@"nativePath":@[@1,@0,@0]};
        NSDictionary *outside=@{@"kind":@"button",@"label":@"取消",@"frame":@[@50,@70,@140,@44],@"nativePath":@[@0]};
        NSDictionary *danger=@{@"kind":@"other",@"label":@"去注销",@"frame":@[@190,@420,@140,@44],@"nativePath":@[@1,@1,@0]};
        NSDictionary *dialog=@{@"kind":@"other",@"frame":@[@50,@300,@280,@170],@"children":@[
            @{@"kind":@"other",@"children":@[inner]},@{@"kind":@"other",@"children":@[danger]}]};
        NSDictionary *tree=@{@"frame":@[@0,@0,@390,@844],@"children":@[outside,dialog]};
        NSDictionary *innerCandidate=@{@"clickable":@YES,@"nativePath":inner[@"nativePath"]};
        NSDictionary *outsideCandidate=@{@"clickable":@YES,@"nativePath":outside[@"nativePath"]};
        NSCAssert(FBAccountCancelTarget(tree,@[outsideCandidate,innerCandidate])==innerCandidate,@"only cancel inside the wrapped dialog can be selected");
        NSCAssert(!FBAccountCancelTarget(tree,@[outsideCandidate]),@"outside cancel cannot substitute for a missing dialog target");
        NSString *cancelReplay = NSProcessInfo.processInfo.environment[@"FASTBOT_ACCOUNT_CANCEL_REPLAY"];
        if (cancelReplay.length) {
            NSData *data = [NSData dataWithContentsOfFile:cancelReplay];
            NSDictionary *archive = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            NSDictionary *snapshot = archive[@"snapshot"];
            NSCAssert(snapshot, @"archived cancellation dialog is available");
            NSArray *actions = [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"][@"candidates"];
            NSDictionary *target = FBAccountCancelTarget(snapshot, actions);
            NSCAssert([target[@"label"] isEqual:@"取消"], @"archived cancellation dialog resolves its actual cancel control");
            for (NSDictionary *action in actions) {
                NSCAssert(![action[@"label"] isEqual:@"去注销"] || ![action[@"clickable"] boolValue],
                    @"archived destructive control is excluded from clicks");
            }
            NSLog(@"Archived account cancellation dialog replay passed");
        }
        NSCAssert(FBDensityEvidenceBucket(199)==0, @"normal page uses normal evidence budget");
        NSCAssert(FBDensityEvidenceBucket(200)==1 && FBDensityEvidenceBucket(499)==1, @"medium dense page bucket");
        NSCAssert(FBDensityEvidenceBucket(500)==2 && FBDensityEvidenceBucket(800)==2, @"one separate high density bucket");
        NSCAssert(FBShouldCaptureExitFailure(@"exit_loop",0,NO) && FBShouldCaptureExitFailure(@"exit_unavailable",3,NO), @"failed exits have independent evidence slots");
        NSCAssert(!FBShouldCaptureExitFailure(@"cycle",0,NO) && !FBShouldCaptureExitFailure(@"exit_limit",4,NO) && !FBShouldCaptureExitFailure(@"exit_loop",0,YES), @"failure evidence is bounded and deduplicated");
        NSCAssert(FBShouldCaptureModalFailure(0,NO) && FBShouldCaptureModalFailure(3,NO) && !FBShouldCaptureModalFailure(4,NO) && !FBShouldCaptureModalFailure(0,YES),@"modal failure evidence is independently bounded");
        CGColorSpaceRef glyphGray=CGColorSpaceCreateDeviceGray();
        for(int shape=0;shape<3;shape++) {
            unsigned char glyph[25][25];memset(glyph,245,sizeof(glyph));
            for(int i=2;i<23;i++)for(int j=2;j<23;j++) {
                if((shape==0&&(abs(i-j)<=1||abs(i+j-24)<=1)) || (shape==1&&(abs(i-12)<=1||abs(j-12)<=1)) || (shape==2&&abs(i-j)<=1))glyph[i][j]=40;
            }
            CGContextRef ctx=CGBitmapContextCreate(glyph,25,25,8,25,glyphGray,(CGBitmapInfo)kCGImageAlphaNone);
            CGImageRef image=CGBitmapContextCreateImage(ctx);
            NSCAssert(FBHasVisualCloseGlyph(image,CGRectMake(0,0,25,25),@[@0,@0,@25,@25])==(shape==0),@"only crossed diagonals are close glyph evidence");
            CGImageRelease(image);CGContextRelease(ctx);
        }
        CGColorSpaceRelease(glyphGray);
        NSString *sheetReplay=NSProcessInfo.processInfo.environment[@"FASTBOT_UNLABELED_SHEET_REPLAY"];
        if(sheetReplay.length) {
            NSData *data=[NSData dataWithContentsOfFile:sheetReplay];
            NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            NSArray *hints=[FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"sample"][@"sheetDismissHints"];
            NSCAssert(hints.count==1,@"one structural hint from real unlabeled sheet");
            NSString *imagePath=[[sheetReplay stringByDeletingPathExtension] stringByAppendingPathExtension:@"png"];
            CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:imagePath],NULL);
            NSCAssert(source,@"archived screenshot required");
            CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);
            NSArray *f=snapshot[@"frame"]; CGRect viewport=CGRectMake([f[0] doubleValue],[f[1] doubleValue],[f[2] doubleValue],[f[3] doubleValue]);
            NSCAssert(FBHasVisualCloseGlyph(image,viewport,hints[0][@"bounds"]),@"archived X glyph verified");
            NSCAssert(!FBHasVisualCloseGlyph(image,viewport,@[@410,@350,@427,@367]),@"unrelated icon is not a close glyph");
            CGImageRelease(image);CFRelease(source);
        }
        NSCAssert(FBSystemUpdateCredentialPrompt(@[@"输入密码以在今晚更新",@"稍后提醒我"]), @"system update passcode overlay");
        NSCAssert(FBSystemUpdateCredentialPrompt(@[@"Enter Passcode to Update Tonight",@"Remind Me Later"]), @"English update overlay");
        NSCAssert(!FBSystemUpdateCredentialPrompt(@[@"输入密码",@"登录"]), @"ordinary app sign-in is distinct");
        NSCAssert(!FBSystemUpdateCredentialPrompt(@[@"更新应用",@"稍后提醒我"]), @"ordinary update message is distinct");
        NSCAssert(FBOutcomeReserve(0, NO) == 4, @"minimum generic observation reserve");
        NSCAssert(FBOutcomeReserve(16.4, NO) >= 18.4, @"slow navigation must reserve a confirmed final observation");
        NSCAssert(FBOutcomeReserve(100, NO) == 25, @"generic observation reserve is bounded");
        NSCAssert(FBOutcomeReserve(20, YES) == 8, @"existing reviewed business policy is unchanged");
        NSCAssert(FBIsRecoverableActionIssue(@"Failed to no matches found for Elements matching predicate 'identifier == x'", @""), @"stale course");
        NSCAssert(FBIsRecoverableActionIssue(@"Failed to tap StaticText: No matches found", @""), @"stale text");
        NSString *missingSnapshot = @"Failed to get matching snapshot: No matches found for Elements matching predicate 'identifier == x'";
        NSCAssert(FBIsRecoverableActionIssue(missingSnapshot,@""), @"stale matching snapshot");
        NSCAssert(FBIsRecoverableActionIssue([@"UI Automation Failure: " stringByAppendingString:missingSnapshot],@""), @"decorated stale matching snapshot");
        NSCAssert(!FBIsRecoverableActionIssue(missingSnapshot,@"Application crashed"), @"snapshot failure with crash is fatal");
        NSCAssert(!FBIsRecoverableActionIssue(@"Failed to get matching snapshot: hierarchy unavailable",@""), @"unrelated snapshot errors remain fatal");
        NSCAssert(!FBIsRecoverableActionIssue(@"Failed to tap: no matches found", @"Application crashed"), @"fatal issue");
        NSCAssert(!FBIsRecoverableActionIssue(@"Failed to launch", @"no matches found"), @"unrelated operation");
        NSString *failure = @"Failed to determine hittability of Processing assets... StaticText: Activation point invalid and no suggested hit points based on element frame";
        NSException *interruption = [NSException exceptionWithName:@"_XCTestCaseInterruptionException" reason:nil userInfo:nil];
        NSCAssert(FBMayResumeTargetInterruption(interruption, FBIsRecoverableActionIssue(failure, @""), NO, YES), @"matched target only");
        NSCAssert(!FBMayResumeTargetInterruption(interruption, NO, NO, YES), @"unmatched exception");
        NSCAssert(!FBMayResumeTargetInterruption(interruption, YES, YES, YES), @"mixed failures");
        NSCAssert(!FBMayResumeTargetInterruption(interruption, YES, NO, NO), @"app gone");
        NSCAssert(!FBMayResumeTargetInterruption([NSException exceptionWithName:@"other" reason:nil userInfo:nil], YES, NO, YES), @"other exception");
        for (NSString *reason in @[@"App crashed", @"SIGSEGV", @"Lost connection", @"Process terminated"]) {
            NSCAssert(!FBIsRecoverableActionIssue(failure, reason), @"fatal issue");
            NSException *fatal = [NSException exceptionWithName:interruption.name reason:reason userInfo:nil];
            NSCAssert(!FBMayResumeTargetInterruption(fatal, YES, NO, YES), @"fatal exception");
        }
        NSArray *choices = @[@"限制访问…", @"允许完全访问", @"不允许"];
        NSString *title = @"“Sample”想要完全访问你的照片图库";
        NSCAssert([FBPhotoAccessChoice(YES, @"full", @"Sample", title, choices) isEqual:@"允许完全访问"], @"system prompt");
        NSCAssert(!FBPhotoAccessChoice(NO, @"full", @"Sample", title, choices), @"app imitation");
        NSCAssert(!FBPhotoAccessChoice(YES, @"manual", @"Sample", title, choices), @"opt in required");
        NSCAssert(!FBPhotoAccessChoice(YES, @"full", @"Other", title, choices), @"wrong app");
        NSCAssert(!FBPhotoAccessChoice(YES, @"full", @"Sample", @"Sample 想访问通讯录", choices), @"wrong permission");
        NSCAssert(!FBPhotoAccessChoice(YES, @"full", @"Sample", title, [choices arrayByAddingObject:@"允许完全访问"]), @"ambiguous");
        unsigned char pixels[64][64];
        memset(pixels, 140, sizeof(pixels));
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        CGContextRef ctx = CGBitmapContextCreate(pixels, 64, 64, 8, 64, gray, (CGBitmapInfo)kCGImageAlphaNone);
        CGImageRef blank = CGBitmapContextCreateImage(ctx);
        NSCAssert(!FBHasCenteredCard(blank), @"empty background");
        CGImageRelease(blank);
        CGContextSetGrayFillColor(ctx, 1, 1);
        CGContextFillRect(ctx, CGRectMake(3, 22, 58, 20));
        CGImageRef modal = CGBitmapContextCreateImage(ctx);
        NSCAssert(FBHasCenteredCard(modal), @"centered overlay");
        CGImageRelease(modal);
        CGContextRelease(ctx);
        CGColorSpaceRelease(gray);
        CGRect screen = CGRectMake(0, 0, 440, 956);
        NSDictionary *left = @{@"recognition":@"native_role", @"clickable":@YES, @"liveMatchCount":@1,
                               @"bounds":@[@10,@878,@44,@922]};
        NSMutableDictionary *right = [left mutableCopy];
        right[@"bounds"] = @[@396,@878,@430,@922];
        NSArray *pair = @[left, right];
        BOOL (^visible)(NSDictionary *) = ^BOOL(NSDictionary *c) { return YES; };
        NSDictionary *cancel = @{@"recognition":@"native_role", @"clickable":@YES, @"liveMatchCount":@1,
                                  @"bounds":@[@33,@502,@220,@560], @"label":@"取消"};
        NSDictionary *confirm = @{@"recognition":@"native_role", @"clickable":@YES, @"liveMatchCount":@1,
                                   @"bounds":@[@219,@502,@408,@560], @"label":@"继续"};
        NSCAssert(FBCenteredDismissal(@[cancel,confirm],screen,visible) == cancel, @"verified cancel pair");
        NSCAssert(!FBCenteredDismissal(@[cancel,confirm],screen,^BOOL(NSDictionary *c){return c == cancel;}), @"ambiguous overlay");
        NSMutableDictionary *exit = [cancel mutableCopy]; exit[@"label"] = @"退出流程";
        NSMutableDictionary *stay = [confirm mutableCopy]; stay[@"label"] = @"继续流程";
        NSCAssert(FBCenteredDismissal(@[exit,stay],screen,visible) == stay, @"cancel exit without domain route");
        NSCAssert(FBCenteredDismissalForExit(@[exit,stay],screen,visible,YES) == exit, @"confirmed regional exit honors exit pair");
        exit[@"label"] = @"退出账号"; stay[@"label"] = @"继续使用";
        NSCAssert(FBCenteredDismissalForExit(@[exit,stay],screen,visible,YES) == stay, @"account-related confirmation remains protected");
        exit[@"label"] = @"退出流程";
        stay[@"label"] = @"立即提交";
        NSCAssert(!FBCenteredDismissal(@[exit,stay],screen,visible), @"no arbitrary confirmation");
        NSCAssert(FBInteractiveToolbar(pair, screen, visible).count == 2, @"interactive toolbar");
        NSCAssert(!FBInteractiveToolbar(pair, screen, ^BOOL(NSDictionary *c) { return c == left; }), @"covered button");
        right[@"navigationTabID"] = @"tab";
        NSCAssert(!FBInteractiveToolbar(pair, screen, visible), @"background tab");
        [right removeObjectForKey:@"navigationTabID"];
        right[@"recognition"] = @"inferred_label";
        NSCAssert(!FBInteractiveToolbar(pair, screen, visible), @"inferred label");
        if (argc == 4 && [@(argv[1]) hasSuffix:@".json"]) {
            for (int i = 1; i <= 3; ++i) {
                NSData *data = [NSData dataWithContentsOfFile:@(argv[i])];
                NSDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
                NSArray *items = [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"sample"][@"candidates"];
                NSCAssert(snapshot && (FBInteractiveToolbar(items, screen, visible).count == 2) == (i == 1), @"tree replay");
                NSCAssert(!FBInteractiveToolbar(items, screen, ^BOOL(NSDictionary *c) { return NO; }), @"covered tree");
                NSLog(@"tree replay %d: %lu candidates", i, (unsigned long)items.count);
            }
            return 0;
        }
        for (int i = 1; i < argc; ++i) {
            NSURL *url = [NSURL fileURLWithPath:@(argv[i])];
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
            NSCAssert(source, @"missing fixture");
            CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
            NSCAssert(FBHasCenteredCard(image) == (i == 1), @"unexpected screenshot classification: %@", url.lastPathComponent);
            CGImageRelease(image);
            CFRelease(source);
        }
    }
    return 0;
}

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
        NSString *expiredQuery=@"UI Automation Failure: Failed to no matches found for first query match sequence: `Descendants matching type Button` -> `Elements matching predicate 'label == close'`, given input App element pid: 1400";
        NSCAssert(FBIsRecoverableActionIssue(expiredQuery,nil),@"expired query sequence");
        NSCAssert(!FBIsRecoverableActionIssue(expiredQuery,@"process crashed"),@"fatal overrides stale");
        NSCAssert(!FBIsRecoverableActionIssue(@"Failed to no matches found for first query match sequence: unknown",nil),@"unscoped query rejected");
        NSString *barPath=NSProcessInfo.processInfo.environment[@"FASTBOT_UNSELECTED_BAR_REPLAY"];
        if (barPath.length) {
            NSData *data=[NSData dataWithContentsOfFile:barPath];
            NSDictionary *snap=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            NSUInteger tabs=0;
            for (NSDictionary *c in [FBTreeAdapter pageFromSnapshot:snap bundleID:@"replay"][@"candidates"]) {
                if ([c[@"navigationNativeBottomBar"] boolValue]) ++tabs;
                NSCAssert(![c[@"navigationSelected"] boolValue],@"no inferred selection");
            }
            NSCAssert(tabs==5,@"unselected native bar remains discoverable");
        }
        NSString *menuPath=NSProcessInfo.processInfo.environment[@"FASTBOT_MENU_REPLAY"];
        if (menuPath.length) {
            NSData *data=[NSData dataWithContentsOfFile:menuPath];
            NSDictionary *snap=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            NSUInteger tabs=0,items=0;
            for (NSDictionary *c in [FBTreeAdapter pageFromSnapshot:snap bundleID:@"replay"][@"candidates"]) {
                NSCAssert([c[@"bounds"][1] doubleValue]>=415,@"background or shield exposed");
                if (c[@"navigationTabID"]) ++tabs;
                else if ([c[@"clickable"] boolValue]) ++items;
            }
            NSCAssert(tabs==5 && items>=4,@"menu and visible tabs remain reachable");
        }
        NSString *noticePath=NSProcessInfo.processInfo.environment[@"FASTBOT_NOTICE_REPLAY"];
        if (noticePath.length) {
            NSData *data=[NSData dataWithContentsOfFile:noticePath];
            NSDictionary *snap=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            NSArray *items=[FBTreeAdapter pageFromSnapshot:snap bundleID:@"replay"][@"candidates"];
            CGRect frame=CGRectMake(0,0,[snap[@"frame"][2] doubleValue],[snap[@"frame"][3] doubleValue]);
            NSDictionary *choice=FBCenteredDismissal(items,frame,^BOOL(NSDictionary *c){return YES;});
            NSCAssert([choice[@"label"] isEqual:@"稍后再读"],@"only defer on paired notice");
            NSCAssert(!FBCenteredDismissal(items,frame,^BOOL(NSDictionary *c){return NO;}),@"covered defer blocked");
        }
        NSString *picker=NSProcessInfo.processInfo.environment[@"FASTBOT_PICKER_REPLAY"];
        if (picker.length) {
            NSData *data=[NSData dataWithContentsOfFile:picker];
            NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            BOOL back=NO;
            for (NSDictionary *c in [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"][@"candidates"]) {
                NSCAssert(![c[@"role"] isEqual:@"cell"], @"no auto selection");
                back |= [c[@"navigationHeaderDismiss"] boolValue];
            }
            NSCAssert(back,@"native back retained");
        }
        NSString *stem=NSProcessInfo.processInfo.environment[@"FASTBOT_SHEET_REPLAY"];
        if (stem.length) {
            NSData *data=[NSData dataWithContentsOfFile:[stem stringByAppendingPathExtension:@"json"]];
            NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            NSArray *hints=[FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"][@"sheetDismissHints"];
            NSCAssert(hints.count==1,@"expected unique sheet hint");
            NSURL *url=[NSURL fileURLWithPath:[stem stringByAppendingPathExtension:@"png"]];
            CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
            NSCAssert(source,@"missing screenshot");
            CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);
            NSArray *f=snapshot[@"frame"];
            CGRect screen=CGRectMake([f[0] doubleValue],[f[1] doubleValue],[f[2] doubleValue],[f[3] doubleValue]);
            NSCAssert(FBHasVisualCloseGlyph(image,screen,hints[0][@"bounds"]),@"unverified close glyph");
            CGImageRelease(image);CFRelease(source);
        }
        NSString *headerReplay = NSProcessInfo.processInfo.environment[@"FASTBOT_HEADER_BACK_REPLAY"];
        if (headerReplay.length) {
            NSDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:headerReplay] options:0 error:nil][@"snapshot"];
            NSArray *candidates = [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"][@"candidates"];
            NSArray *targets = [FBTreeAdapter scopedHeaderReturnTargets:candidates];
            NSCAssert(targets.count == 2, @"overlapping native representations resolve to one return location");
            NSMutableArray *ambiguous = [targets mutableCopy];
            NSMutableDictionary *separate = [targets.lastObject mutableCopy];
            separate[@"originalBounds"] = @[@12,@120,@36,@144];
            [ambiguous addObject:separate];
            NSCAssert(![FBTreeAdapter scopedHeaderReturnTargets:ambiguous].count, @"separate buttons do not form one return location");
        }
        NSString *layoutReplay = NSProcessInfo.processInfo.environment[@"FASTBOT_LAYOUT_BACK_REPLAY"];
        if (layoutReplay.length) {
            NSDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:layoutReplay] options:0 error:nil][@"snapshot"];
            NSArray *hints = [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"][@"layoutBackHints"];
            NSCAssert(hints.count == 1, @"one header-aligned layout return hint");
            NSString *png = [[layoutReplay stringByDeletingPathExtension] stringByAppendingPathExtension:@"png"];
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:png], NULL);
            CGImageRef image = CGImageSourceCreateImageAtIndex(source,0,NULL);
            NSArray *f = snapshot[@"frame"];
            CGPoint point;
            NSCAssert(FBVisualBackTapPoint(image,CGRectMake([f[0] doubleValue],[f[1] doubleValue],[f[2] doubleValue],[f[3] doubleValue]),hints.firstObject,&point), @"layout-backed chevron verified");
            CGImageRelease(image);
            CFRelease(source);
        }
        NSString *backReplay = NSProcessInfo.processInfo.environment[@"FASTBOT_BACK_CHEVRON_REPLAY"];
        if (backReplay.length) {
            NSData *data = [NSData dataWithContentsOfFile:backReplay];
            NSDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
            NSArray *candidates = [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"][@"candidates"];
            NSArray *hints = [candidates filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"backChevronBounds != nil"]];
            NSCAssert(hints.count == 1, @"archived header exposes one visual back hint");
            NSString *png = [[backReplay stringByDeletingPathExtension] stringByAppendingPathExtension:@"png"];
            CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:png], NULL);
            NSCAssert(source, @"archived back screenshot available");
            CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
            NSArray *f = snapshot[@"frame"];
            CGRect viewport = CGRectMake([f[0] doubleValue],[f[1] doubleValue],[f[2] doubleValue],[f[3] doubleValue]);
            NSCAssert(FBHasVisualBackChevron(image,viewport,hints.firstObject[@"backChevronBounds"]),@"real back chevron is verified");
            NSCAssert(!FBHasVisualBackChevron(image,viewport,@[@40,@77,@60,@97]),@"blank header space is not a back chevron");
            CGPoint tap;
            NSDictionary *hint = hints.firstObject;
            NSCAssert(FBVisualBackTapPoint(image,viewport,hint,&tap),@"verified arrow inside matching control has a tap point");
            NSMutableDictionary *stale = [hint mutableCopy];
            stale[@"originalBounds"] = @[@40,@62,@169,@112];
            NSCAssert(!FBVisualBackTapPoint(image,viewport,stale,&tap),@"arrow outside the native control cannot be tapped");
            CGImageRelease(image);
            CFRelease(source);
        }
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
        for(int shape=0;shape<5;shape++) {
            unsigned char glyph[25][25];memset(glyph,245,sizeof(glyph));
            for(int i=2;i<23;i++)for(int j=2;j<23;j++) {
                if(((shape==0 || (shape==3 && i>=6 && i<=18) || (shape==4 && i>=8 && i<=16))&&(abs(i-j)<=1||abs(i+j-24)<=1)) || (shape==1&&(abs(i-12)<=1||abs(j-12)<=1)) || (shape==2&&abs(i-j)<=1))glyph[i][j]=40;
            }
            CGContextRef ctx=CGBitmapContextCreate(glyph,25,25,8,25,glyphGray,(CGBitmapInfo)kCGImageAlphaNone);
            CGImageRef image=CGBitmapContextCreateImage(ctx);
            NSCAssert(FBHasVisualCloseGlyph(image,CGRectMake(0,0,25,25),@[@0,@0,@25,@25])==(shape==0||shape==3),@"only crossed diagonals are close glyph evidence");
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
        NSArray *notice=@[@"自动填充不可用",@"若要自动填充密码，请在设置中为一个或多个App启用自动填充。"];
        NSCAssert(!FBAutofillNotice(notice,@[@"好"]),@"partial alert");
        NSCAssert([FBAutofillNotice(@[notice[0],@"若要自动填充密码，请在设置中为一个或多个 App 启用自动填充。"],@[@"好",@"打开自动填充与密码"]) isEqual:@"好"],@"spaced notice");
        NSCAssert([FBAutofillNotice(@[notice[0],@"若要自动填充密码，请在“自动填充与密码”设置中打开“从至少一个 App 自动填充”。"],@[@"好",@"打开自动填充与密码"]) isEqual:@"好"],@"single provider notice");
        NSArray *micText=@[@"允许“App”访问麦克风？"], *micButtons=@[@"不允许",@"允许"];
        NSCAssert(FBMicrophonePrompt(@"allow",@"App",micText,micButtons) && !FBMicrophonePrompt(@"manual",@"App",micText,micButtons) && !FBMicrophonePrompt(@"allow",@"Other",micText,micButtons),@"microphone policy");
        NSArray *noticeChoices=@[@"打开自动填充与密码",@"好"];
        NSCAssert([FBAutofillNotice(notice,noticeChoices) isEqual:@"好"],@"exact informational acknowledgement");
        NSCAssert(!FBAutofillNotice(@[@"注销"],noticeChoices) && !FBAutofillNotice(notice,@[@"好",@"注销"]),@"no generic OK");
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
        NSString *indexed=@"UI Automation Failure: Failed to get matching snapshot: No matches found for Element at index 2 from input {(StaticText, StaticText)}";
        NSCAssert(FBIsRecoverableActionIssue(indexed,@""),@"expired alert index");
        NSCAssert(!FBIsRecoverableActionIssue(indexed,@"Application crashed"),@"crash wins");
        NSCAssert(!FBIsRecoverableActionIssue([indexed stringByReplacingOccurrencesOfString:@"index 2" withString:@"index invalid"],@""),@"malformed index");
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
        NSDictionary *option=@{@"label":@"允许完全访问",@"frame":@"A"};
        NSCAssert(FBPhotoButtonLabels(@[option,option]).count==1,@"same system button");
        NSCAssert(FBPhotoButtonLabels(@[option,@{@"label":option[@"label"],@"frame":@"B"}]).count==2,@"distinct buttons");
        NSString *request=@"允许“Sample”访问相机？";
        NSArray *cameraPair=@[@"不允许",@"允许"];
        NSCAssert([FBCameraAccessChoice(YES,@"allow",@"Sample",request,cameraPair) isEqual:@"允许"],@"system camera");
        NSCAssert(!FBCameraAccessChoice(NO,@"allow",@"Sample",request,cameraPair),@"app imitation");
        NSCAssert(!FBCameraAccessChoice(YES,@"manual",@"Sample",request,cameraPair),@"manual");
        NSCAssert(!FBCameraAccessChoice(YES,@"allow",@"Other",request,cameraPair),@"other app");
        NSCAssert(!FBCameraAccessChoice(YES,@"allow",@"Sample",@"允许“Sample”访问麦克风？",cameraPair),@"other permission");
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

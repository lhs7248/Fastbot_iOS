#import "FBInteractionClock.h"
#import "FBInteractionEvidence.h"
#import "FBSourceExplorer.h"
#import "FBRecoverableActionIssue.h"
#import "FBVisualObstruction.h"
#import "FBOutcomeReserve.h"
#import "FBSystemCredentialPrompt.h"
#import "FBFrontierEvidenceBudget.h"
#import <Vision/Vision.h>
#import "FBPhotoPermission.h"
#import <UIKit/UIKit.h>
#import "FBExplorationGuard.h"
#import "FBExplorationGraph.h"
#import "FBSourceEngine.h"
#import "FBTreeAdapter.h"
#import "FBReadOnlyPolicy.h"
#import "FBBusinessDepth.h"
#import <QuartzCore/QuartzCore.h>

static void FBAudit(NSFileHandle *file, NSDictionary *event);
static NSInteger FBProbeSystemCredentialScreen(XCUIScreenshot *screenshot) {
    CGImageRef image = screenshot.image.CGImage;
    if (!image) return -1;
    VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
    request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    request.recognitionLanguages = @[@"zh-Hans", @"en-US"];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image options:@{}];
    if (![handler performRequests:@[request] error:nil]) return -1;
    NSMutableArray *lines = [NSMutableArray array];
    for (VNRecognizedTextObservation *observation in request.results) {
        NSString *line = [observation topCandidates:1].firstObject.string;
        if (line.length) [lines addObject:line];
    }
    return FBSystemUpdateCredentialPrompt(lines) ? 1 : 0;
}
// XCTest may report a failed query or gesture directly to the test case.
static BOOL FBPerformTargetOperation(XCTestCase *testCase, XCUIApplication *app, void (^operation)(void)) {
    if (@available(iOS 14.5, *)) {
        __block BOOL rejected = NO;
        __block NSString *unexpected = nil;
        XCTExpectedFailureOptions *options = [XCTExpectedFailureOptions nonStrictOptions];
        options.issueMatcher = ^BOOL(XCTIssue *issue) {
            if (!FBIsRecoverableActionIssue(issue.compactDescription, issue.detailedDescription)) {
                unexpected = issue.compactDescription ?: @"unexpected XCTest issue";
                return NO;
            }
            rejected = YES;
            return YES;
        };
        BOOL previous = testCase.continueAfterFailure;
        @try {
            testCase.continueAfterFailure = YES;
            XCTExpectFailureWithOptionsInBlock(@"Fastbot target changed during an action", options, operation);
        } @catch (NSException *exception) {
            // XCTest can interrupt even after accepting the expected target issue.
            if (!FBMayResumeTargetInterruption(exception, rejected, unexpected != nil,
                                               app.state == XCUIApplicationStateRunningForeground)) @throw;
            NSLog(@"SOURCE_TARGET_INTERRUPTION recovered=1");
        } @finally {
            testCase.continueAfterFailure = previous;
        }
        if (unexpected) @throw [NSException exceptionWithName:@"FastbotUnexpectedXCTIssue" reason:unexpected userInfo:nil];
        if (rejected && app.state != XCUIApplicationStateRunningForeground)
            @throw [NSException exceptionWithName:@"FastbotTargetUnavailable" reason:@"Target left foreground during action" userInfo:nil];
        return !rejected;
    }
    operation();
    return YES;
}

static NSError *FBError(NSString *message) {
    return [NSError errorWithDomain:@"FastbotSourceExplorer"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}
// Native calls already in flight cannot be interrupted. Recheck at every
// observation/dispatch boundary so no subsequent operation starts after expiry.
static BOOL FBCheckDispatch(FBBusinessDepth *business, NSTimeInterval time,
                            NSString * __strong *stopReason, NSError * __strong *runError,
                            NSFileHandle *audit) {
    if([business canDispatchAtTime:time])return YES;
    BOOL idleExpired=business.configured && [business expiredAtTime:time];
    *stopReason=idleExpired?@"business_depth_timeout":@"time_budget";
    if(idleExpired)*runError=FBError(@"Business transition or novelty idle reached 180 seconds");
    FBAudit(audit,@{@"kind":@"safety_gate",@"reason":*stopReason,@"boundary":@"observation_or_native_dispatch"});
    return NO;
}
static NSString *FBKind(XCUIElementType type) {
    switch (type) {
    case XCUIElementTypeAlert:
        return @"alert";
    case XCUIElementTypeSheet:
        return @"sheet";
    case XCUIElementTypeKeyboard:
        return @"keyboard";
    case XCUIElementTypeKey:
        return @"key";
    case XCUIElementTypeStatusBar:
        return @"statusBar";
    case XCUIElementTypeTabBar:
        return @"tabBar";
    case XCUIElementTypeTabGroup:
        return @"tabGroup";
    case XCUIElementTypeTab:
        return @"tab";
    case XCUIElementTypeButton:
        return @"button";
    case XCUIElementTypeLink:
        return @"link";
    case XCUIElementTypeCell:
        return @"cell";
    case XCUIElementTypeSwitch:
        return @"switch";
    case XCUIElementTypeTextField:
        return @"textField";
    case XCUIElementTypeSecureTextField:
        return @"secureTextField";
    case XCUIElementTypeTextView:
        return @"textView";
    case XCUIElementTypeScrollView:
        return @"scrollView";
    case XCUIElementTypeTable:
        return @"table";
    case XCUIElementTypeCollectionView:
        return @"collectionView";
    case XCUIElementTypeWebView:
        return @"webView";
    case XCUIElementTypeStaticText:
        return @"staticText";
    default:
        return @"other";
    }
}
// One remote snapshot, then local traversal. Do not query every live node separately.
static NSDictionary *FBNormalize(id<XCUIElementSnapshot> node, NSUInteger depth, NSUInteger *remaining, NSArray *nativePath, BOOL *inputVisible, NSArray *viewport) {
    if (!node || ![FBTreeAdapter consumeSnapshotNodeAtDepth:depth remaining:remaining])
        return nil;
    NSArray *rawChildren = node.children;
    if (rawChildren.count>20000) { *remaining=0; return nil; }
    NSMutableArray *childHints = [NSMutableArray array];
    for (id<XCUIElementSnapshot> child in rawChildren) {
        if (![child.identifier isEqual:@"SystemInputAssistantView"] &&
            node.elementType!=XCUIElementTypeKeyboard && ![node.identifier isEqual:@"SystemInputAssistantView"]) continue;
        CGRect childFrame=child.frame;
        [childHints addObject:@{@"identifier": child.identifier ?: @"",
            @"frame":@[@(childFrame.origin.x),@(childFrame.origin.y),@(childFrame.size.width),@(childFrame.size.height)]}];
    }
    CGRect f = node.frame;
    NSDictionary *hint=@{@"kind":FBKind(node.elementType), @"identifier":node.identifier ?: @"",
        @"children":childHints, @"frame":@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]};
    if ([FBTreeAdapter isSystemInputContainer:hint]) {
        // Preserve only context, never keyboard labels, suggestions or input values.
        if ([FBTreeAdapter inputVisibleForPrunedNode:hint viewport:viewport]) *inputVisible = YES;
        return nil;
    }
    BOOL secure = node.elementType == XCUIElementTypeSecureTextField;
    NSMutableArray *children = [NSMutableArray array];
    NSUInteger childIndex = 0;
    for (id<XCUIElementSnapshot> child in rawChildren) {
        NSUInteger index=childIndex++;
        if (!*remaining) break;
        CGRect r=child.frame;
        BOOL listRow=child.elementType==XCUIElementTypeCell &&
            (node.elementType==XCUIElementTypeTable || node.elementType==XCUIElementTypeCollectionView);
        if (child.elementType!=XCUIElementTypeKeyboard && child.elementType!=XCUIElementTypeAlert &&
            child.elementType!=XCUIElementTypeSheet && ![child.identifier isEqual:@"SystemInputAssistantView"] &&
            FBOffscreenBranch(viewport,@[@(r.origin.x),@(r.origin.y),@(r.size.width),@(r.size.height)],
                              child.children.count==0,listRow)) continue;
        NSDictionary *desc = FBNormalize(child, depth + 1, remaining, [nativePath arrayByAddingObject:@(index)], inputVisible, viewport);
        if (desc)
            [children addObject:desc];
    }
    // Input values never enter XML or persisted snapshots.
    return @{
        @"type" : @(node.elementType),
        @"nativePath" : nativePath,
        @"kind" : FBKind(node.elementType),
        @"identifier" : node.identifier ?: @"",
        @"label" : secure ? @"" : (node.label ?: @""),
        @"value" : @"",
        @"enabled" : @(node.enabled),
        @"selected" : @(node.selected),
        @"frame" : @[ @(f.origin.x), @(f.origin.y), @(f.size.width), @(f.size.height) ],
        @"children" : children
    };
}
// Observation queries do not execute actions. A reviewed selector must have one
// exact native identity/frame and be hittable now; geometry alone is insufficient.
static BOOL FBObservationVisible(XCUIApplication *app, NSDictionary *node, NSTimeInterval deadline) {
    if(CACurrentMediaTime()>=deadline || ![node[@"frame"] isKindOfClass:NSArray.class])return NO;
    XCUIElementQuery *query=[app descendantsMatchingType:[node[@"type"] unsignedIntegerValue]];
    query=[query matchingPredicate:[NSPredicate predicateWithFormat:@"identifier == %@ AND label == %@",node[@"identifier"] ?: @"",node[@"label"] ?: @""]];
    NSUInteger inspected=0,matches=0;BOOL visible=NO;
    for(XCUIElement *element in query.allElementsBoundByIndex) {
        if(++inspected>32 || CACurrentMediaTime()>=deadline)return NO;
        CGRect f=element.frame;NSArray *a=node[@"frame"];
        if(f.origin.x!=[a[0] doubleValue]||f.origin.y!=[a[1] doubleValue]||f.size.width!=[a[2] doubleValue]||f.size.height!=[a[3] doubleValue])continue;
        matches++;visible=element.exists && element.hittable;
    }
    return CACurrentMediaTime()<deadline && matches==1 && visible;
}
// A live indexed query can be invalidated between reading count and label.
static NSString *FBSystemPermissionButton(XCUIElement *modal, NSDictionary *env, NSString *appName) {
    NSError *error=nil;
    id<XCUIElementSnapshot> root=[modal snapshotWithError:&error];
    if (!root || error) { NSLog(@"SOURCE_PERMISSION snapshot_missing"); return nil; }
    NSMutableArray *texts=[NSMutableArray arrayWithObject:root.label ?: @""];
    NSMutableArray *buttons=[NSMutableArray array];
    NSMutableArray *stack=[NSMutableArray arrayWithObject:root];
    NSUInteger remaining=256;
    while (stack.count) {
        if (!remaining--) return nil;
        id<XCUIElementSnapshot> node=stack.lastObject;
        [stack removeLastObject];
        if (node.elementType==XCUIElementTypeButton && !CGRectIsEmpty(node.frame))
            [buttons addObject:@{@"label":node.label ?: @"",@"frame":NSStringFromCGRect(node.frame)}];
        if (node.label.length && node.elementType!=XCUIElementTypeButton) [texts addObject:node.label];
        [stack addObjectsFromArray:node.children ?: @[]];
    }
    NSString *prompt=[texts componentsJoinedByString:@" "];
    NSArray *labels=FBPhotoButtonLabels(buttons);
    if (!env) return root.elementType==XCUIElementTypeAlert ? FBAutofillNotice(texts,labels) : nil;
    NSString *choice=FBPhotoAccessChoice(YES,env[@"FASTBOT_PHOTO_ACCESS"],appName,prompt,labels);
    if (!choice) choice=FBCameraAccessChoice(YES,env[@"FASTBOT_CAMERA_ACCESS"],appName,prompt,labels);
    if (!choice && FBMicrophonePrompt(env[@"FASTBOT_MICROPHONE_ACCESS"],appName,texts,labels)) choice=@"microphone";
    NSLog(@"SOURCE_PERMISSION raw=%lu distinct=%lu approved=%d",(unsigned long)buttons.count,(unsigned long)labels.count,choice!=nil);
    return choice;
}
static XCUIElement *FBDismissButton(XCUIElement *modal) {
    NSPredicate *labels = [NSPredicate predicateWithFormat:@"label IN %@",
        @[@"取消", @"关闭", @"稍后", @"Cancel", @"Close", @"Later", @"Not Now"]];
    XCUIElementQuery *buttons = [modal.buttons matchingPredicate:labels];
    if (buttons.count != 1) return nil;
    XCUIElement *button = buttons.firstMatch;
    return button.enabled && button.hittable ? button : nil;
}
static XCUIElement *FBFreshSingleTarget(XCUIApplication *app, NSDictionary *target, NSTimeInterval groupDeadline, NSMutableDictionary *diagnostic) {
    diagnostic[@"complete"]=@NO;
    diagnostic[@"expectedMatches"]=target[@"liveMatchCount"] ?: @0;
    diagnostic[@"matches"]=@0;
    diagnostic[@"inspected"]=@0;
    if (CACurrentMediaTime() >= groupDeadline) { diagnostic[@"reason"]=@"group_timeout"; return nil; }
    // A reviewed return control has snapshot-unique bounds. Resolve
    // their exact native path and verify the live identity, frame and hittability.
    if (([target[@"recognition"] isEqual:@"inferred_header_back"] || target[@"backChevronBounds"] ||
         [target[@"navigationHeaderDismiss"] boolValue]) &&
        [target[@"liveMatchCount"] unsignedIntegerValue]==1) {
        NSArray *path=target[@"nativePath"];
        if(![path isKindOfClass:NSArray.class]||!path.count||path.count>60){diagnostic[@"reason"]=@"invalid_native_path";return nil;}
        XCUIElement *cursor=app;
        for(id index in path){
            if(![index isKindOfClass:NSNumber.class]||[index doubleValue]!=[index integerValue]||[index integerValue]<0||[index unsignedIntegerValue]>4095){diagnostic[@"reason"]=@"invalid_native_path";return nil;}
            cursor=[[cursor childrenMatchingType:XCUIElementTypeAny] elementBoundByIndex:[index unsignedIntegerValue]];
        }
        id<XCUIElementSnapshot> live=[cursor snapshotWithError:nil];
        if(CACurrentMediaTime()>=groupDeadline){diagnostic[@"reason"]=@"group_timeout";return nil;}
        CGRect frame=live.frame;
        BOOL identity=live && live.enabled && live.elementType==[target[@"type"] unsignedIntegerValue] && [(live.identifier ?: @"") isEqual:(target[@"identifier"] ?: @"")] && [(live.label ?: @"") isEqual:(target[@"label"] ?: @"")] && [FBTreeAdapter target:target matchesLiveBounds:@[@(frame.origin.x),@(frame.origin.y),@(CGRectGetMaxX(frame)),@(CGRectGetMaxY(frame))]];
        BOOL hittable=identity && cursor.hittable;
        if(CACurrentMediaTime()>=groupDeadline){diagnostic[@"reason"]=@"group_timeout";return nil;}
        diagnostic[@"complete"]=@YES;diagnostic[@"matches"]=identity?@1:@0;diagnostic[@"inspected"]=@1;diagnostic[@"method"]=@"reviewed_native_path";diagnostic[@"reason"]=hittable?@"matched":@"target_stale_or_not_hittable";
        return hittable?cursor:nil;
    }
    XCUIElementQuery *query = [app descendantsMatchingType:[target[@"type"] unsignedIntegerValue]];
    NSString *identifier = target[@"identifier"], *label = target[@"label"];
    query = [query matchingPredicate:[FBTreeAdapter livePredicateForTarget:target]];
    XCUIElement *match = nil;
    NSUInteger matches = 0, inspected = 0;
    NSTimeInterval lookupDeadline = MIN(groupDeadline, CACurrentMediaTime() + (label.length || identifier.length ? 4 : 12));
    for (XCUIElement *element in query.allElementsBoundByIndex) {
        diagnostic[@"inspected"]=@(++inspected);
        if (CACurrentMediaTime() > lookupDeadline) { diagnostic[@"reason"]=@"query_timeout"; return nil; }
        if (inspected > (label.length || identifier.length ? 32 : 256)) { diagnostic[@"reason"]=@"query_limit"; return nil; }
        id<XCUIElementSnapshot> live = [element snapshotWithError:nil];
        if (!live) { diagnostic[@"reason"]=@"snapshot_failed"; return nil; }
        if (!live.enabled) continue;
        CGRect f = live.frame;
        if (![FBTreeAdapter target:target matchesLiveBounds:@[
                @(f.origin.x), @(f.origin.y), @(CGRectGetMaxX(f)), @(CGRectGetMaxY(f))]]) continue;
        diagnostic[@"matches"]=@(++matches);
        // Same-identity RN ancestor/leaf pairs must agree with the snapshot count.
        if (element.hittable) match = element;
    }
    // Native calls cannot be preempted; never treat an over-budget scan as complete.
    if (CACurrentMediaTime() > lookupDeadline) { diagnostic[@"reason"]=@"query_timeout"; return nil; }
    if (matches>0 && matches != [target[@"liveMatchCount"] unsignedIntegerValue]) {
        diagnostic[@"reason"]=@"live_match_count_mismatch"; return nil;
    }
    diagnostic[@"complete"]=@YES;
    diagnostic[@"reason"]=matches==0 ? @"no_live_match" : match ? @"matched" : @"not_hittable";
    return matches == [target[@"liveMatchCount"] unsignedIntegerValue] ? match : nil;
}
static XCUIElement *FBFreshTarget(XCUIApplication *app, NSDictionary *target, NSDictionary **resolved, NSMutableDictionary *diagnostic) {
    NSArray *alternatives=target[@"alternatives"] ?: @[target];
    NSTimeInterval deadline=CACurrentMediaTime()+12;
    NSDictionary *result=[FBTreeAdapter uniqueLiveTargetForCandidates:alternatives lookup:^NSDictionary *(NSDictionary *candidate) {
        NSMutableDictionary *status=[NSMutableDictionary dictionary];
        XCUIElement *element=FBFreshSingleTarget(app,candidate,deadline,status);
        if (element) status[@"element"]=element;
        return status;
    } diagnostics:diagnostic];
    if (CACurrentMediaTime() >= deadline) { diagnostic[@"reason"]=@"group_timeout"; return nil; }
    if (resolved) *resolved=result[@"candidate"];
    return result[@"element"];
}
static XCUIElement *FBBackButton(XCUIApplication *app) {
    for (NSString *label in @[ @"返回", @"Back", @"后退", @"关闭", @"Close", @"取消", @"Cancel", @"完成", @"Done" ]) {
        XCUIElementQuery *q =
            [app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label ==[c] %@", label]];
        if (q.count == 1 && q.firstMatch.enabled && q.firstMatch.hittable)
            return q.firstMatch;
    }
    return nil;
}
static BOOL FBBack(XCUIApplication *app, XCUIElement *button, NSString *gesture) {
    if (button) {
        [button tap];
        return YES;
    }
    if (!app.exists || app.state != XCUIApplicationStateRunningForeground || CGRectIsEmpty(app.frame)) return NO;
    if ([gesture isEqualToString:@"preview_tap"]) {
        [app tap];
    } else if ([gesture isEqualToString:@"drawer_swipe_left"] || [gesture isEqualToString:@"drawer_swipe_right"]) {
        BOOL left = [gesture isEqualToString:@"drawer_swipe_left"];
        XCUICoordinate *start = [app coordinateWithNormalizedOffset:CGVectorMake(left ? .55 : .45, .5)];
        XCUICoordinate *end = [app coordinateWithNormalizedOffset:CGVectorMake(left ? .04 : .96, .5)];
        [start pressForDuration:.1 thenDragToCoordinate:end];
    } else {
        XCUICoordinate *edge = [app coordinateWithNormalizedOffset:CGVectorMake(0.01, 0.5)];
        [edge pressForDuration:0.1 thenDragToCoordinate:
            [app coordinateWithNormalizedOffset:CGVectorMake(0.8, 0.5)]];
    }
    return YES;
}
static void FBAudit(NSFileHandle *file, NSDictionary *event) {
    NSMutableDictionary *entry = [event mutableCopy];
    entry[@"timestamp"] = [[NSISO8601DateFormatter new] stringFromDate:[NSDate date]];
    NSData *data = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
    if (data) {
        [file writeData:data];
        [file writeData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [file synchronizeFile];
    }
}
@implementation FBSourceExplorer
- (BOOL)runWithTestCase:(XCTestCase *)testCase
            environment:(NSDictionary<NSString *, NSString *> *)env
                  error:(NSError **)error {
    NSTimeInterval runStarted=CACurrentMediaTime();
    FBReadOnlyPolicy *policy = [[FBReadOnlyPolicy alloc] initWithEnvironment:env];
    if (!policy.valid) { if (error) *error=FBError(@"Invalid read-only safety configuration"); return NO; }
    NSString *bundle = env[@"BUNDLEID"];
    NSInteger minutes = [env[@"duration"] integerValue];
    if (!bundle.length || minutes < 1) {
        if (error)
            *error = FBError(@"BUNDLEID and positive duration are required");
        return NO;
    }
    NSTimeInterval throttle = MAX(0, [env[@"throttle"] doubleValue] / 1000.0);
    NSString *runID = env[@"FASTBOT_RUN_ID"];
    if (!runID.length) runID = NSUUID.UUID.UUIDString;
    if ([runID rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"] invertedSet]].location != NSNotFound ||
        !runID.length || runID.length > 100) {
        if (error) *error = FBError(@"Invalid evidence run identifier");
        return NO;
    }
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *directory = [[documents stringByAppendingPathComponent:@"fastbot-evidence"]
        stringByAppendingPathComponent:runID];
    NSString *stopPath = [directory stringByAppendingPathComponent:@"stop.json"];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:directory
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:error])
        return NO;
    NSString *auditPath = [directory stringByAppendingPathComponent:@"exploration.jsonl"];
    [[NSFileManager defaultManager] createFileAtPath:auditPath contents:nil attributes:nil];
    NSFileHandle *audit = [NSFileHandle fileHandleForWritingAtPath:auditPath];
    unsigned int seed = [env[@"FASTBOT_SEED"] longLongValue] ?: 42;
    FBSourceEngine *engine = [[FBSourceEngine alloc] initWithStorageDirectory:directory
                                                                     bundleID:bundle
                                                                         seed:seed];
    XCUIApplication *app = [[XCUIApplication alloc] initWithBundleIdentifier:bundle];
    XCUIApplication *springboard =
        [[XCUIApplication alloc] initWithBundleIdentifier:@"com.apple.springboard"];
    if (!engine || !audit) {
        if (error)
            *error = FBError(@"Cannot initialize source engine or audit file");
        [audit closeFile];
        return NO;
    }
    // Keep failures alive across the per-action autorelease pools. Publish only on return.
    NSError *runError = nil;
    FBExplorationGuard *guard = [FBExplorationGuard new];
    NSMutableSet *recoveredCards=[NSMutableSet set];
    NSUInteger steps = 0, rejected = 0, failures = 0, recoveries = 0;
    BOOL success = NO, selectionExhausted = NO;
    BOOL preserveProcess=[env[@"FASTBOT_PRESERVE_PROCESS"] isEqualToString:@"1"];
    NSString *stopReason = @"time_budget";
    NSString *strategy = env[@"FASTBOT_EXPLORATION_POLICY"] ?: @"baseline";
    BOOL regionEnabled = [@[@"region", @"shadow", @"frontier", @"adaptive"] containsObject:strategy];
    guard.adaptiveEnabled = [strategy isEqual:@"adaptive"];
    guard.nativePriorityEnabled = [@[@"frontier",@"adaptive"] containsObject:strategy];
    FBExplorationGraph *graph = nil;
    if ([@[@"shadow", @"frontier", @"adaptive"] containsObject:strategy] && !policy.readOnly)
    {
        NSData *payload = [[NSData alloc] initWithBase64EncodedString:env[@"FASTBOT_HISTORY"] ?: @"" options:0];
        NSDictionary *history = payload.length ? [NSJSONSerialization JSONObjectWithData:payload options:0 error:nil] : nil;
        graph = [[FBExplorationGraph alloc] initWithPolicy:strategy history:history];
    }
    BOOL exitUnavailable = NO, attemptedDismiss = NO;
    NSString *pendingPermission=nil;
    NSTimeInterval nextHintRead = 0;
    NSTimeInterval devNoticeDeadline=0,devReadyDeadline=0;
    NSTimeInterval obstructedSince = -1;
    NSString *selectionExhaustedContext = nil;
    NSString *lastXML = nil;
    NSMutableSet *diagnosticPages = [NSMutableSet set];
    NSMutableSet *diagnosticContexts = [NSMutableSet set];
    NSMutableSet *densityEvidenceBuckets = [NSMutableSet set];
    NSMutableSet *exitFailureEvidencePages = [NSMutableSet set];
    NSMutableSet *modalFailureEvidencePages = [NSMutableSet set];
    NSDictionary *lastVisualSheetHint=nil, *pendingVisualSheetHint=nil;
    NSString *pendingVisualSheetPage=nil;
    NSString *pendingAccountCancelPage=nil;
    BOOL pendingExitFeedback=NO;
    NSDictionary *pendingForward=nil;
    NSString *mainNavigationGroup=nil;
    NSUInteger visualSheetAttempts=0;
    NSTimeInterval nextVisualSheetAttempt=0;
    NSTimeInterval duration = minutes * 60;
    double remainingSeconds = [env[@"FASTBOT_SECONDS"] doubleValue];
    if ([strategy isEqual:@"adaptive"] && remainingSeconds > 0 && remainingSeconds < duration)
        duration = remainingSeconds;
    NSTimeInterval deadline = runStarted + duration;
    NSTimeInterval relaunchStarted=0, relaunchSeconds=0;
    FBBusinessDepth *business=[[FBBusinessDepth alloc] initWithEnvironment:env startTime:runStarted deadline:deadline];
    if(!business.valid){[audit closeFile];[engine close];if(error)*error=FBError(@"Invalid bounded business profile");return NO;}
    BOOL verifyForward=[strategy isEqual:@"adaptive"] && !policy.readOnly && !business.configured;
    BOOL accountForRelaunch=!preserveProcess && !policy.readOnly && !business.configured &&
        (verifyForward || [strategy isEqual:@"shadow"]);
    NSTimeInterval startupSeconds=0, stalledSeconds=0, observationTail=0;
    BOOL bounded=accountForRelaunch && FBHasInteractionOptions(app);
    __block double blockedGestures=0;
    BOOL (^gesture)(void (^)(void))=^BOOL(void (^body)(void)){
        double before=CACurrentMediaTime();
        @try {
            return FBPerformTargetOperation(testCase,app,^{ FBScopedInteraction(app,bounded,body); });
        } @finally {
            double elapsed=CACurrentMediaTime()-before;
            if (elapsed>=2) blockedGestures+=elapsed;
        }
    };
    BOOL finalSnapshotAvailable=NO;
    BOOL initialCredentialProbe = YES;
    NSUInteger noEffectsAtCredentialProbe = 0;
    NSTimeInterval nextCredentialProbe = 0;
    NSTimeInterval longestActionSeconds = 0;
    NSTimeInterval regionExitConfirmationUntil = 0;
    NSString *visualBackTappedPage = nil;
    NSString *passivePreviewPage=nil;
    NSTimeInterval previewReadyUntil=0,emptySince=0;
    NSTimeInterval nextKeyboardDismissal = 0;
    BOOL reserveLogged = NO;
    NSMutableSet *executedExcluded=[NSMutableSet set];
    NSArray *excludedModules=[NSJSONSerialization JSONObjectWithData:[(env[@"FASTBOT_BLOCKED_MODULES"] ?: @"[]") dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    @try {
        NSMutableDictionary *launch = [NSMutableDictionary dictionary];
        for (NSString *pair in [env[@"launchenv"] componentsSeparatedByString:@":"]) {
            NSRange separator = [pair rangeOfString:@"="];
            if (separator.location != NSNotFound)
                launch[[pair substringToIndex:separator.location]] =
                    [pair substringFromIndex:separator.location + 1];
        }
        app.launchEnvironment = launch;
        if(preserveProcess){
            if(app.state != XCUIApplicationStateRunningForeground) @throw [NSException exceptionWithName:@"PreserveProcess" reason:@"Existing app must be foreground; no launch permitted" userInfo:nil];
        } else if ([env[@"FASTBOT_USE_HOST_PRELAUNCH"] isEqualToString:@"1"] && !launch.count &&
                   app.state >= XCUIApplicationStateRunningBackgroundSuspended) {
            // The host already cold-started this bundle immediately before
            // collector readiness. Do not terminate it a second time at the
            // XCTest boundary; recoveries later in the run remain unchanged.
            if (app.state != XCUIApplicationStateRunningForeground) [app activate];
            FBAudit(audit,@{@"kind":@"initial_launch",@"method":@"host_prelaunch_reused"});
        } else {
            [app launch];
            FBAudit(audit,@{@"kind":@"initial_launch",@"method":@"xctest_launch"});
        }
        NSLog(@"SOURCE_ENGINE engine=android-reuseq-source tree=xctest-accessibility seed=%u artifact=%@",
              seed,directory);
        FBAudit(audit,@{@"kind":@"safety_profile",@"readOnly":@(policy.readOnly),@"automaticAlerts":@NO,
            @"reviewedLabelsOnly":@(policy.readOnly),@"noveltySeconds":@(policy.noveltySeconds),
            @"measurement":business.configured?@"business_profile":@"accessibility_context_novelty",@"businessCoverageClaimed":@(business.configured),@"noveltyContextOnly":@(!business.configured)});
        if (accountForRelaunch) {
            startupSeconds=CACurrentMediaTime()-runStarted;
            deadline+=startupSeconds+4;
            business=[[FBBusinessDepth alloc] initWithEnvironment:env startTime:runStarted deadline:deadline];
            FBAudit(audit,@{@"kind":@"interaction_clock",@"scopedOptions":@(bounded),@"startupSeconds":@(startupSeconds)});
        }
        while (CACurrentMediaTime() < deadline) {
            NSTimeInterval cycleStart=CACurrentMediaTime(), priorRecovery=relaunchSeconds;
            blockedGestures=0;
            BOOL recovering=relaunchStarted>0;
            if (accountForRelaunch && stalledSeconds+relaunchSeconds>90+MIN(600,duration/2)) {
                stopReason=@"interaction_overhead_exhausted";
                runError=FBError(@"Interaction overhead exceeded host reserve");
                break;
            }
            @try {
            @autoreleasepool {
                if (audit.offsetInFile >= 256ULL*1024*1024) {
                    stopReason=@"structured_evidence_budget_exceeded";
                    runError=FBError(@"Structured action evidence reached 256 MiB");
                    break;
                }
                if(business.configured && [business expiredAtTime:CACurrentMediaTime()]) {
                    stopReason=@"business_depth_timeout";runError=FBError(@"Business transition or novelty idle reached 180 seconds");break;
                }
                NSDictionary *stop = [NSJSONSerialization JSONObjectWithData:
                    [NSData dataWithContentsOfFile:stopPath] ?: [NSData data] options:0 error:nil];
                if ([stop[@"runID"] isEqualToString:runID] &&
                    [@[@"js_error", @"validation_stop"] containsObject:stop[@"reason"]]) {
                    stopReason = [stop[@"reason"] isEqual:@"js_error"] ? @"external_js_error" : @"validation_stop";
                    runError = FBError(@"Host requested exploration stop; preserving failure evidence");
                    FBAudit(audit, @{@"kind":@"stop_requested", @"reason":stopReason});
                    break;
                }
                if (!policy.readOnly && !business.configured &&
                    (initialCredentialProbe || (guard.noEffectCount >= noEffectsAtCredentialProbe + 2 && CACurrentMediaTime() >= nextCredentialProbe))) {
                    initialCredentialProbe = NO;
                    noEffectsAtCredentialProbe = guard.noEffectCount;
                    nextCredentialProbe = CACurrentMediaTime() + 10;
                    XCUIScreenshot *picture = XCUIScreen.mainScreen.screenshot;
                    NSInteger credential = FBProbeSystemCredentialScreen(picture);
                    if (credential != 0) FBAudit(audit,@{@"kind":@"system_credential_probe",@"result":credential > 0 ? @"update_passcode_prompt" : @"unavailable"});
                    if (credential > 0) {
                        [graph invalidate];
                        finalSnapshotAvailable = NO;
                        stopReason = @"system_credential_prompt";
                        runError = FBError(@"System update passcode prompt requires manual dismissal");
                        XCTAttachment *attachment = [XCTAttachment attachmentWithScreenshot:picture];
                        attachment.name = @"system-credential-prompt";
                        attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
                        [testCase addAttachment:attachment];
                        break;
                    }
                }
                if (policy.readOnly && (springboard.alerts.firstMatch.exists || app.alerts.firstMatch.exists || app.sheets.firstMatch.exists)) {
                    stopReason=@"readonly_alert_blocked";
                    runError=FBError(@"Read-only safety gate blocks unreviewed modal alert or sheet");
                    FBAudit(audit,@{@"kind":@"safety_gate",@"reason":stopReason});
                    break;
                }
                XCUIElement *modal = nil;
                BOOL systemAlert = !policy.readOnly && springboard.alerts.firstMatch.exists;
                if (pendingPermission && !systemAlert) {
                    FBAudit(audit, @{@"kind":pendingPermission, @"result":@"alert_disappeared"});
                    pendingPermission=nil;
                    attemptedDismiss = NO;
                    obstructedSince = -1;
                    continue;
                }
                if (systemAlert) {
                    modal = springboard.alerts.firstMatch;
                } else if (!policy.readOnly) {
                    if (app.alerts.firstMatch.exists) modal = app.alerts.firstMatch;
                    else if (app.sheets.firstMatch.exists) modal = app.sheets.firstMatch;
                }
                if (modal && (pendingForward || pendingExitFeedback)) {
                    [engine recordExecutionResult:NO];
                    [guard discardInterruptedAction];
                    FBAudit(audit,@{@"kind":pendingForward ? @"forward_feedback" : @"exit_postcondition",
                                    @"result":@"interrupted",@"exitType":@"navigation"});
                    pendingForward=nil;
                    pendingExitFeedback=NO;
                }
                if (modal) {
                    [graph invalidate];
                    if (obstructedSince < 0) obstructedSince = CACurrentMediaTime();
                    [guard confirmExhaustion:NO atTime:obstructedSince];
                    selectionExhausted = NO;
                    if (!attemptedDismiss) {
                        if (!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit)) break;
                        __block BOOL tapped = NO, photo = NO, camera=NO, microphone=NO;
                        BOOL completed = FBPerformTargetOperation(testCase, app, ^{
                            XCUIElement *button = nil;
                            if (systemAlert && ([env[@"FASTBOT_PHOTO_ACCESS"] isEqual:@"full"] || [env[@"FASTBOT_CAMERA_ACCESS"] isEqual:@"allow"] || [env[@"FASTBOT_MICROPHONE_ACCESS"] isEqual:@"allow"])) {
                                NSString *choice=FBSystemPermissionButton(modal,env,app.label);
                                if (choice) {
                                    camera=[@[@"允许",@"Allow"] containsObject:choice];
                                    microphone=[choice isEqual:@"microphone"];
                                    photo=!camera && !microphone;
                                    XCUIElementQuery *matching=[modal.buttons matchingPredicate:
                                        [NSPredicate predicateWithFormat:@"label == %@",microphone ? @"允许" : choice]];
                                    if (matching.count>=1 && [choice isEqual:FBSystemPermissionButton(modal,env,app.label)])
                                        button=matching.firstMatch;
                                }
                            }
                            if (!photo && !camera && !microphone) button = FBDismissButton(modal);
                            if (!systemAlert && !button && modal.elementType==XCUIElementTypeAlert) {
                                NSString *ack=FBSystemPermissionButton(modal,nil,nil);
                                if (ack && [ack isEqual:FBSystemPermissionButton(modal,nil,nil)]) {
                                    XCUIElementQuery *match=[modal.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@",ack]];
                                    if (match.count==1) button=match.firstMatch;
                                }
                            }
                            if (button && button.enabled && button.hittable) {
                                tapped = YES;
                                [button tap];
                            }
                        });
                        // Initial snapshots can precede the alert buttons. Reinspect until
                        // the existing deadline, but never replay a dispatched tap.
                        attemptedDismiss = tapped || !completed;
                        NSString *permission=microphone ? @"microphone_permission" : photo ? @"photo_permission" : camera ? @"camera_permission" : nil;
                        pendingPermission=tapped && completed ? permission : nil;
                        FBAudit(audit,@{@"kind":permission ?: @"modal_observation",
                            @"systemAlert":@(systemAlert), @"reason":microphone ? @"allow_microphone" : photo ? @"allow_full_access" : camera ? @"allow_camera" : @"native_alert_or_sheet",
                            @"result":!completed ? @"target_changed" : tapped ? @"tap_sent" : @"no_safe_target"});
                    }
                    if (CACurrentMediaTime() - obstructedSince >= 3 || deadline - CACurrentMediaTime() < 1) {
                        stopReason = @"modal_obstruction";
                        XCTAttachment *picture = [XCTAttachment attachmentWithScreenshot:XCUIScreen.mainScreen.screenshot];
                        picture.name = @"blocked-native-modal"; picture.lifetime = XCTAttachmentLifetimeKeepAlways;
                        [testCase addAttachment:picture];
                        runError = FBError(@"Modal remains after checking for a safe dismissal");
                        break;
                    }
                    [NSThread sleepForTimeInterval:0.5];
                    continue;
                }
                if (attemptedDismiss) obstructedSince = -1;
                attemptedDismiss = NO;
                XCUIApplicationState appState = app.state;
                if (appState != XCUIApplicationStateRunningForeground) {
                    [graph resetContextAt:CACurrentMediaTime()];
                    if (pendingForward) {
                        [engine recordExecutionResult:NO];
                        [guard clearPending];
                        pendingForward=nil;
                        FBAudit(audit,@{@"kind":@"forward_feedback",@"result":@"interrupted"});
                    }
                    if (pendingExitFeedback) {
                        [engine recordExecutionResult:NO];
                        [guard clearPending];
                        pendingExitFeedback = NO;
                        FBAudit(audit, @{@"kind":@"exit_postcondition", @"exitType":@"navigation", @"result":@"interrupted"});
                    }
                    if (pendingAccountCancelPage) {
                        FBAudit(audit, @{@"kind":@"exit_postcondition", @"exitType":@"account_cancel", @"result":@"interrupted"});
                        pendingAccountCancelPage = nil;
                    }
                    if (preserveProcess) {
                        stopReason = @"preserved_process_unavailable";
                        FBAudit(audit, @{@"kind": @"preserved_process_state", @"applicationState": @(appState)});
                        runError = FBError([NSString stringWithFormat:@"Existing process lost foreground (state %ld)", (long)appState]);
                        break;
                    }
                    [business invalidatePending];finalSnapshotAvailable=NO;
                    if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                    [app activate];
                }
                NSError *snapshotError = nil;
                NSTimeInterval started = CACurrentMediaTime();
                id<XCUIElementSnapshot> snapshot = [app snapshotWithError:&snapshotError];
                NSUInteger limit=regionEnabled && !policy.readOnly && failures ? 16000 : 5000;
                NSUInteger remaining = limit;
                BOOL inputVisible = NO;
                CGRect viewportFrame=snapshot.frame;
                NSArray *viewport=@[@(viewportFrame.origin.x),@(viewportFrame.origin.y),@(viewportFrame.size.width),@(viewportFrame.size.height)];
                NSMutableDictionary *normalized = [FBNormalize(snapshot, 0, &remaining, @[], &inputVisible, viewport) mutableCopy];
                if (relaunchStarted && normalized && remaining && !snapshotError &&
                    app.state==XCUIApplicationStateRunningForeground) {
                    NSTimeInterval pause=CACurrentMediaTime()-relaunchStarted;
                    relaunchStarted=0;
                    relaunchSeconds+=pause;
                    FBAudit(audit,@{@"kind":@"recovery_observed",@"overheadSeconds":@(pause)});
                    if (accountForRelaunch) {
                        // Stay within the host monitor's teardown allowance. Never
                        // change a configured business or preserved-process budget.
                        if (relaunchSeconds>90) {
                            stopReason=@"recovery_overhead_exhausted";
                            runError=FBError(@"Relaunch overhead exceeded host reserve");
                            break;
                        }
                        deadline+=pause;
                        business=[[FBBusinessDepth alloc] initWithEnvironment:env startTime:runStarted deadline:deadline];
                    }
                }
                if (remaining && limit>5000)
                    FBAudit(audit,@{@"kind":@"expanded_snapshot",@"nodeCount":@(limit-remaining)});
                if (normalized) normalized[@"inputVisible"] = @(inputVisible);
                if(business.configured && normalized && remaining>0 && !snapshotError) {
                    NSTimeInterval visibilityDeadline=MIN(deadline,CACurrentMediaTime()+3);
                    NSDictionary *observed=[business snapshotByResolvingVisibility:normalized resolver:^BOOL(NSDictionary *node) {
                        return FBObservationVisible(app,node,visibilityDeadline);
                    }];
                    if(observed && CACurrentMediaTime()<visibilityDeadline)normalized=[observed mutableCopy];
                    else { normalized=nil;FBAudit(audit,@{@"kind":@"business_observation_rejected",@"reason":@"visibility_unavailable_or_bounded"}); }
                }
                if(normalized && remaining>0 && !snapshotError) {
                    NSTimeInterval observedAt=CACurrentMediaTime();
                    BOOL foreground = app.state == XCUIApplicationStateRunningForeground;
                    [business observeSnapshot:normalized foreground:foreground atTime:observedAt];
                    if (observedAt < deadline || business.configured || !foreground)
                        finalSnapshotAvailable = observedAt < deadline && foreground;
                } else finalSnapshotAvailable=NO;
                NSDictionary *page =
                    normalized && remaining && !snapshotError ? [FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:normalized] bundleID:bundle] : nil;
                if (regionEnabled && page && remaining && !snapshotError && !policy.readOnly && !business.configured) {
                    if ([pendingForward[@"openedPreview"] boolValue] && !previewReadyUntil)
                        previewReadyUntil=MIN(deadline-4,CACurrentMediaTime()+3);
                    if (previewReadyUntil && !inputVisible && CACurrentMediaTime()<previewReadyUntil &&
                        ![policy runtimeErrorInSnapshot:normalized] && !FBPreviewSurface(normalized) &&
                        [page[@"candidates"] count]<=3) {
                        FBAudit(audit,@{@"kind":@"settling",@"reason":@"await_preview_surface"});
                        [NSThread sleepForTimeInterval:0.2];
                        continue;
                    }
                    previewReadyUntil=0;
                    if (verifyForward && !inputVisible && ![page[@"candidates"] count] &&
                        ([pendingForward[@"openedPreview"] boolValue] || [passivePreviewPage isEqual:page[@"pageKey"]]) &&
                        FBPreviewSurface(normalized)) {
                        passivePreviewPage=page[@"pageKey"];
                        NSMutableDictionary *preview=[page mutableCopy];
                        preview[@"escapeGesture"]=@"preview_tap";
                        page=preview;
                    } else passivePreviewPage=nil;
                    BOOL drawerVisible = [page[@"escapeGesture"] hasPrefix:@"drawer_swipe_"];
                    if (!mainNavigationGroup && !inputVisible && !drawerVisible) {
                        NSMutableSet *selectedGroups = [NSMutableSet set];
                        for (NSDictionary *candidate in page[@"candidates"]) {
                            if ([candidate[@"navigationNativeBottomBar"] boolValue] &&
                                [candidate[@"navigationSelected"] boolValue] && candidate[@"navigationGroup"])
                                [selectedGroups addObject:candidate[@"navigationGroup"]];
                        }
                        if (selectedGroups.count == 1) mainNavigationGroup = selectedGroups.anyObject;
                    }
                    NSMutableArray *scopedCandidates = [NSMutableArray array];
                    for (NSDictionary *candidate in page[@"candidates"]) {
                        if (candidate[@"navigationTabID"] &&
                            (drawerVisible || ![candidate[@"navigationNativeBottomBar"] boolValue] ||
                             ![candidate[@"navigationGroup"] isEqual:mainNavigationGroup])) {
                            NSMutableDictionary *localControl = [candidate mutableCopy];
                            [localControl removeObjectsForKeys:@[@"navigationTabID", @"navigationGroup", @"navigationSelected", @"navigationNativeBottomBar"]];
                            [scopedCandidates addObject:localControl];
                        } else {
                            [scopedCandidates addObject:candidate];
                        }
                    }
                    NSMutableDictionary *scopedPage = [page mutableCopy];
                    scopedPage[@"candidates"] = scopedCandidates;
                    page = scopedPage;
                }
                if (page && remaining && !snapshotError && !business.configured && !preserveProcess &&
                    [env[@"FASTBOT_DEV_404"] isEqual:@"1"]) {
                    BOOL known=[policy knownDevelopmentNotice:normalized environment:env];
                    if (!known) devReadyDeadline=0;
                    if (known && !devNoticeDeadline) {
                        if (!devReadyDeadline) devReadyDeadline=MIN(deadline-1,CACurrentMediaTime()+4);
                        if (pendingForward || pendingExitFeedback) {
                            [engine recordExecutionResult:NO];
                            FBAudit(audit,@{@"kind":pendingForward?@"forward_feedback":@"exit_postcondition",@"result":@"interrupted"});
                            pendingForward=nil;pendingExitFeedback=NO;
                        }
                        [guard discardInterruptedAction];[graph invalidate];
                        __block BOOL sent=NO;
                        BOOL ok=gesture(^{
                            NSError *err=nil;
                            id<XCUIElementSnapshot> fresh=[app snapshotWithError:&err];
                            if (!fresh || err || !CGRectEqualToRect(fresh.frame,viewportFrame)) return;
                            NSUInteger budget=5000; BOOL input=NO;
                            NSDictionary *tree=FBNormalize(fresh,0,&budget,@[],&input,viewport);
                            if (!tree || !budget || ![policy knownDevelopmentNotice:tree environment:env]) return;
                            XCUIElementQuery *q=[app.buttons matchingPredicate:[NSPredicate predicateWithFormat:@"label == %@",@"Dismiss"]];
                            if (q.count!=1) return;
                            XCUIElement *dismiss=q.firstMatch;
                            if (dismiss.enabled && dismiss.hittable && app.state==XCUIApplicationStateRunningForeground &&
                                CACurrentMediaTime()<devReadyDeadline) { sent=YES; [dismiss tap]; }
                        });
                        if (!sent && CACurrentMediaTime()<devReadyDeadline) {
                            FBAudit(audit,@{@"kind":@"settling",@"reason":@"dismiss_not_ready"});
                            [NSThread sleepForTimeInterval:0.15];
                            continue;
                        }
                        FBAudit(audit,@{@"kind":@"known_dev_notice",@"reason":@"grayrules_http_404",@"result":sent?(ok?@"sent":@"dispatch_interrupted"):@"unverified"});
                        if (sent) {devNoticeDeadline=CACurrentMediaTime()+3;finalSnapshotAvailable=NO;continue;}
                    } else if (known && CACurrentMediaTime()<devNoticeDeadline) {
                        [NSThread sleepForTimeInterval:0.15];continue;
                    } else if (!known && devNoticeDeadline && ![policy runtimeErrorInSnapshot:normalized]) {
                        FBAudit(audit,@{@"kind":@"known_dev_notice",@"result":@"cleared"});
                        devNoticeDeadline=0;
                    }
                }
                NSArray *visualHints=page[@"sheetDismissHints"];
                NSDictionary *visualHint=visualHints.count==1 ? visualHints.firstObject : nil;
                if (page && remaining > 0 && !snapshotError) {
                    BOOL sameHint=visualHint && [visualHint[@"bounds"] isEqual:lastVisualSheetHint[@"bounds"]] &&
                        [visualHint[@"nativePath"] isEqual:lastVisualSheetHint[@"nativePath"]];
                    if (!sameHint) { visualSheetAttempts=0; lastVisualSheetHint=visualHint; }
                    if (pendingVisualSheetHint) {
                        BOOL stillPresent=visualHint && [visualHint[@"bounds"] isEqual:pendingVisualSheetHint[@"bounds"]] &&
                            [visualHint[@"nativePath"] isEqual:pendingVisualSheetHint[@"nativePath"]];
                        BOOL observedDismissed=!stillPresent && visualHints.count==0 && ![page[@"pageKey"] isEqual:pendingVisualSheetPage];
                        FBAudit(audit,@{@"kind":@"visual_sheet_dismissal_observation",@"result":observedDismissed?@"observed_absent":@"unconfirmed",
                            @"sourcePage":pendingVisualSheetPage ?: @"",@"pageKey":page[@"pageKey"]});
                        pendingVisualSheetHint=nil;pendingVisualSheetPage=nil;
                    }
                    if (visualBackTappedPage && ![visualBackTappedPage isEqual:page[@"pageKey"]])
                        visualBackTappedPage = nil;
                    failures = 0;
                    if ([pendingForward[@"viewport"] count] && [pendingForward[@"activity"] isEqual:page[@"activityKey"]] &&
                        [pendingForward[@"viewport"] isEqual:FBViewport(page,pendingForward[@"path"])]) {
                        NSMutableDictionary *local=[page mutableCopy];
                        local[@"localScrollUnchanged"]=@YES;
                        page=local;
                    }
                    NSDictionary *effect = [guard observePage:page inputVisible:inputVisible];
                    if (pendingExitFeedback) {
                        BOOL confirmed = [effect[@"exitOutcome"] isEqual:@"confirmed"];
                        [engine recordExecutionResult:confirmed];
                        if (confirmed && [page[@"structureToken"] length]) {
                            NSString *arrival = [@"return/" stringByAppendingString:page[@"structureToken"]];
                            [guard observeRecoveryProgress:arrival atTime:CACurrentMediaTime()];
                        }
                        FBAudit(audit, @{@"kind":@"navigation_feedback",
                            @"result":confirmed ? @"accepted" : @"rejected",
                            @"exitOutcome":effect[@"exitOutcome"] ?: @"unobserved",
                            @"destinationPage":page[@"pageKey"] ?: @""});
                        pendingExitFeedback = NO;
                    }
                    if (effect)
                        FBAudit(audit, effect);
                    if (pendingForward) {
                        NSString *outcome=pendingForward[@"awaitingGraph"] ? @"unknown" : FBActionOutcome(pendingForward,effect,page,inputVisible);
                        if ([outcome isEqual:@"scene_changed"]) {
                            // A tree change alone may only reflect a refresh or overlay.
                            // A skipped frame must never credit a later action.
                            pendingForward=@{@"awaitingGraph":@YES};
                        } else {
                        BOOL accepted=[@[@"viewport_changed",@"input_opened",@"tab_arrived",@"selection_changed"] containsObject:outcome];
                        [engine recordExecutionResult:accepted];
                        if ([outcome isEqual:@"unknown"]) [graph invalidate];
                        FBAudit(audit,@{@"kind":@"forward_feedback",@"result":outcome,@"accepted":@(accepted)});
                        pendingForward=nil;
                        }
                    }
                }
                NSArray *candidates = page[@"candidates"];
                XCUIScreenshot *observationImage = nil;
                if (page && remaining > 0) {
                    lastXML = page[@"xml"];
                    NSDictionary *checkpoint = @{@"xml":lastXML, @"pageKey":page[@"pageKey"],
                        @"fingerprint":guard.fingerprint, @"nodeCount":page[@"nodeCount"] ?: @0,
                        @"timestamp":[[NSISO8601DateFormatter new] stringFromDate:NSDate.date],
                        @"snapshot":normalized};
                    NSString *observedKey=page[@"pageKey"];
                    NSString *evidenceStem=[@"observed-" stringByAppendingString:observedKey];
                    NSString *diagnosticContext=page[@"activityKey"] ?: observedKey;
                    if(![diagnosticContext containsString:@"/header/"] && ![diagnosticContext containsString:@"/tab/"])diagnosticContext=observedKey;
                    BOOL normalEvidence = diagnosticContexts.count < 16 && ![diagnosticContexts containsObject:diagnosticContext];
                    NSUInteger densityBucket = FBDensityEvidenceBucket(candidates.count);
                    BOOL denseEvidence = densityBucket && ![densityEvidenceBuckets containsObject:@(densityBucket)];
                    if ((normalEvidence || denseEvidence) && ![diagnosticPages containsObject:evidenceStem]) {
                        NSError *writeError=nil;
                        NSData *treeData=[NSJSONSerialization dataWithJSONObject:checkpoint options:0 error:&writeError];
                        NSString *treePath=[directory stringByAppendingPathComponent:[evidenceStem stringByAppendingString:@".json"]];
                        NSString *imagePath=[directory stringByAppendingPathComponent:[evidenceStem stringByAppendingString:@".png"]];
                        observationImage = app.screenshot;
                        NSData *imageData = observationImage.PNGRepresentation;
                        if(!treeData || !imageData || ![treeData writeToFile:treePath options:NSDataWritingAtomic error:&writeError] || ![imageData writeToFile:imagePath options:NSDataWritingAtomic error:&writeError]){stopReason=@"evidence_write_failed";runError=writeError ?: FBError(@"Cannot preserve page evidence");break;}
                        [diagnosticPages addObject:evidenceStem];
                        if (normalEvidence) [diagnosticContexts addObject:diagnosticContext];
                        if (denseEvidence) {
                            [densityEvidenceBuckets addObject:@(densityBucket)];
                            FBAudit(audit,@{@"kind":@"density_evidence",@"bucket":@(densityBucket),@"candidateCount":@(candidates.count),@"pageKey":observedKey});
                        }
                    }
                    NSString *selectedTab = @"";
                    for (NSDictionary *candidate in candidates) {
                        if ([candidate[@"navigationSelected"] boolValue]) {
                            if (selectedTab.length) { selectedTab = @""; break; }
                            selectedTab = candidate[@"label"];
                        }
                    }
                    FBAudit(audit,@{@"kind":@"page_observation",@"selectedNavigationTab":selectedTab,@"pageKey":observedKey,@"activityKey":page[@"activityKey"] ?: @"",@"timestamp":checkpoint[@"timestamp"],@"monotonicSeconds":@(CACurrentMediaTime()),@"evidenceStem":evidenceStem,@"evidenceAvailable":@([diagnosticPages containsObject:evidenceStem]),@"classification":business.configured?@"reviewed_business_profile":@"unclassified_context"});
                    NSError *checkpointError = nil;
                    NSData *checkpointData = [NSJSONSerialization dataWithJSONObject:checkpoint options:0 error:&checkpointError];
                    if (!checkpointData || ![checkpointData writeToFile:
                            [directory stringByAppendingPathComponent:@"checkpoint.json"]
                            options:NSDataWritingAtomic error:&checkpointError]) {
                        stopReason = @"evidence_write_failed";
                        runError = checkpointError ?: FBError(@"Cannot persist exploration checkpoint");
                        break;
                    }
                }
                if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                NSString *runtimeError=normalized ? [policy runtimeErrorInSnapshot:normalized] : nil;
                if(runtimeError){
                    stopReason=@"app_runtime_error_overlay";
                    FBAudit(audit,@{@"kind":@"app_error",@"reason":stopReason,@"message":runtimeError,@"pageKey":page[@"pageKey"] ?: @""});
                    runError=FBError(runtimeError);break;
                }
                NSArray *toolbarExit = nil;
                BOOL dismissingCard = NO;
                if (page && !snapshotError && remaining && !inputVisible &&
                    !policy.readOnly && !business.configured) {
                    XCUIScreenshot *picture = observationImage ?: app.screenshot;
                    BOOL card = FBHasCenteredCard(picture.image.CGImage);
                    NSArray *toolbar = nil;
                    if (pendingAccountCancelPage) {
                        NSMutableSet *remainingCancelPaths = [NSMutableSet set];
                        FBCollectCancellationPaths(normalized, CGRectGetHeight(viewportFrame), remainingCancelPaths);
                        BOOL confirmed = !card && ![page[@"pageKey"] isEqual:pendingAccountCancelPage] &&
                            !remainingCancelPaths.count && [candidates count] > 0;
                        FBAudit(audit, @{@"kind":@"exit_postcondition", @"exitType":@"account_cancel",
                            @"result":confirmed ? @"confirmed" : @"unconfirmed",
                            @"sourcePage":pendingAccountCancelPage, @"pageKey":page[@"pageKey"]});
                        pendingAccountCancelPage = nil;
                    }
                    if (card) {
                        NSDictionary *accountCancel = FBAccountCancelTarget(normalized, candidates);
                        if (accountCancel) {
                            if (CACurrentMediaTime() < deadline && obstructedSince < 0) {
                                obstructedSince = CACurrentMediaTime();
                                __block BOOL didTap = NO;
                                FBPerformTargetOperation(testCase, app, ^{
                                    XCUIElement *cancel = FBFreshSingleTarget(app, accountCancel,
                                        MIN(deadline, CACurrentMediaTime() + 3), [NSMutableDictionary dictionary]);
                                    if (cancel && CACurrentMediaTime() < deadline) {
                                        [cancel tap];
                                        didTap = YES;
                                    }
                                });
                                FBAudit(audit, @{@"kind":@"modal_observation", @"reason":@"account_cancellation_dialog",
                                    @"result":didTap ? @"cancel_dispatched" : @"cancel_unverified"});
                                if (didTap) {
                                    pendingAccountCancelPage = page[@"pageKey"];
                                    [graph invalidate];
                                    finalSnapshotAvailable = NO;
                                    continue;
                                }
                            }
                        }
                        NSTimeInterval probeDeadline = MIN(deadline, CACurrentMediaTime() + 2);
                        BOOL (^verified)(NSDictionary *) = ^BOOL(NSDictionary *candidate) {
                            if ([candidate[@"type"] unsignedIntegerValue] != XCUIElementTypeButton ||
                                CACurrentMediaTime() >= probeDeadline) return NO;
                            __block XCUIElement *element = nil;
                            BOOL resolved = FBPerformTargetOperation(testCase, app, ^{
                                element = FBFreshSingleTarget(app, candidate, probeDeadline, [NSMutableDictionary dictionary]);
                            });
                            return resolved && element != nil;
                        };
                        BOOL confirmRegionExit = CACurrentMediaTime() <= regionExitConfirmationUntil;
                        NSDictionary *dismissal = FBCenteredDismissalForExit(candidates, viewportFrame, verified, confirmRegionExit);
                        if (dismissal) {
                            toolbarExit = [guard preferredExclusionsForCandidates:candidates labels:@[dismissal[@"label"]] reviewedBack:nil];
                            dismissingCard = toolbarExit != nil;
                            if (dismissingCard) {
                                if (obstructedSince < 0) obstructedSince = CACurrentMediaTime();
                                if (CACurrentMediaTime() - obstructedSince >= 8) {
                                    NSTimeInterval now=CACurrentMediaTime();
                            NSString *key=page[@"pageKey"];
                            NSUInteger prior=[guard recoveryFailuresAtTime:now];
                            if ([strategy isEqual:@"adaptive"] && !policy.readOnly && !business.configured &&
                                !preserveProcess && key.length && [modalFailureEvidencePages containsObject:key] &&
                                ![recoveredCards containsObject:key] && recoveredCards.count<2 && prior<2 &&
                                now-obstructedSince>=8 && deadline-now>30 && !pendingForward && !pendingExitFeedback &&
                                !pendingAccountCancelPage && app.state==XCUIApplicationStateRunningForeground) {
                                if (!FBCheckDispatch(business,now,&stopReason,&runError,audit)) break;
                                [recoveredCards addObject:key];
                                [guard recordRecoveryAtTime:now];
                                ++recoveries;
                                FBAudit(audit,@{@"kind":@"recovery",@"reason":@"persistent_visual_obstruction",
                                    @"method":@"relaunch_without_data_clear",@"attempt":@(recoveries),
                                    @"consecutiveRecoveries":@(prior+1),@"fingerprint":guard.fingerprint ?: @""});
                                NSLog(@"SOURCE_RECOVERY attempt=%lu reason=persistent_visual_obstruction",(unsigned long)recoveries);
                                [graph resetContextAt:now];
                                [guard clearPending];
                                [business invalidatePending];
                                finalSnapshotAvailable=NO;
                                obstructedSince=-1;
                                relaunchStarted=CACurrentMediaTime();
                                [app terminate];
                                if (!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit)) break;
                                [app launch];
                                failures=0;
                                continue;
                            }
                            stopReason = @"suspected_modal_obstruction";
                                    runError = FBError(@"Verified dismissal failed to clear obstruction");
                                    break;
                                }
                                FBAudit(audit,@{@"kind":@"modal_observation",@"reason":@"verified_centered_dismissal",@"regionalExitContext":@(confirmRegionExit)});
                            }
                        }
                        toolbar = dismissingCard ? nil : FBInteractiveToolbar(candidates, viewportFrame, verified);
                        if (toolbar.count) {
                            for (NSDictionary *control in toolbar) {
                                if ([@[@"取消", @"关闭", @"Cancel", @"Close"] containsObject:control[@"label"]]) {
                                    toolbarExit = [guard preferredExclusionsForCandidates:candidates
                                        labels:@[control[@"label"]] reviewedBack:nil];
                                    break;
                                }
                            }
                            FBAudit(audit, @{@"kind":@"interactive_toolbar", @"pageKey":page[@"pageKey"],
                                             @"verifiedButtons":@(toolbar.count), @"preferDismiss":@(toolbarExit != nil)});
                        }
                    }
                    if (card && !toolbar.count && !dismissingCard) {
                        [graph invalidate];
                        if (obstructedSince < 0) {
                            obstructedSince = CACurrentMediaTime();
                            XCTAttachment *attachment = [XCTAttachment attachmentWithScreenshot:picture];
                            attachment.name = @"suspected-modal-obstruction";
                            attachment.lifetime = XCTAttachmentLifetimeKeepAlways;
                            [testCase addAttachment:attachment];
                            NSString *modalPage=page[@"pageKey"], *stem=@"";
                            if(FBShouldCaptureModalFailure(modalFailureEvidencePages.count,[modalFailureEvidencePages containsObject:modalPage])) {
                                stem=[@"observed-modal-failure-" stringByAppendingString:modalPage];
                                NSDictionary *evidence=@{@"pageKey":modalPage,@"nodeCount":page[@"nodeCount"],@"xml":page[@"xml"],
                                    @"fingerprint":guard.fingerprint,@"snapshot":normalized,@"timestamp":[[NSISO8601DateFormatter new] stringFromDate:NSDate.date]};
                                NSError *writeError=nil;
                                NSData *treeData=[NSJSONSerialization dataWithJSONObject:evidence options:0 error:&writeError];
                                NSData *imageData=picture.PNGRepresentation;
                                if(!treeData || !imageData || ![treeData writeToFile:[directory stringByAppendingPathComponent:[stem stringByAppendingString:@".json"]] options:NSDataWritingAtomic error:&writeError] ||
                                   ![imageData writeToFile:[directory stringByAppendingPathComponent:[stem stringByAppendingString:@".png"]] options:NSDataWritingAtomic error:&writeError]) {
                                    stopReason=@"evidence_write_failed";runError=writeError ?: FBError(@"Cannot preserve obstruction evidence");break;
                                }
                                [modalFailureEvidencePages addObject:modalPage];
                            }
                            FBAudit(audit,@{@"kind":@"modal_observation",@"reason":@"suspected_centered_card",@"candidateCount":@(candidates.count),
                                            @"pageKey":modalPage,@"evidenceStem":stem});
                        }
                        [guard confirmExhaustion:NO atTime:obstructedSince];
                        selectionExhausted = NO;
                        // Let transient countdown cards expire without tapping through the overlay.
                        if (CACurrentMediaTime() - obstructedSince >= 8 || deadline - CACurrentMediaTime() < 1) {
                            stopReason = @"suspected_modal_obstruction";
                            runError = FBError(@"Persistent visual obstruction without a verified dismissal");
                            break;
                        }
                        [NSThread sleepForTimeInterval:0.5];
                        continue;
                    }
                }
                if (!dismissingCard) obstructedSince = -1;
                if (!business.configured && page && remaining > 0 && !snapshotError &&
                    [policy knownContextExpired:page atTime:CACurrentMediaTime()]) {
                    stopReason = @"known_context_timeout";
                    FBAudit(audit,@{@"kind":@"safety_gate",@"reason":stopReason,@"noveltySeconds":@(policy.noveltySeconds)});
                    runError = FBError(@"No reviewed accessibility context within the configured time budget");
                    break;
                }
                NSDictionary *reviewedBack=nil;
                if (policy.readOnly) for (NSDictionary *candidate in candidates) {
                    if (([@[@"返回",@"Back",@"后退",@"关闭",@"Close",@"取消",@"Cancel"] containsObject:candidate[@"label"]] || [candidate[@"recognition"] isEqual:@"inferred_header_back"]) && [candidate[@"clickable"] boolValue]) {
                        if (reviewedBack) { reviewedBack=nil; break; }
                        reviewedBack=candidate;
                    }
                }
                BOOL canGoBack=policy.readOnly ? reviewedBack!=nil : app.state == XCUIApplicationStateRunningForeground;
                NSString *actionContext=[guard exhaustionContextForCandidates:candidates canGoBack:canGoBack];
                if (selectionExhausted && ![selectionExhaustedContext isEqual:actionContext])
                    selectionExhausted = NO;
                BOOL regionEligible = !dismissingCard && !policy.readOnly && !business.configured &&
                    page && remaining > 0 && !snapshotError && canGoBack;
                BOOL layeredNavigation = regionEligible && !inputVisible;
                if (!layeredNavigation) [graph invalidate];
                BOOL graphArrival=NO;
                if (graph && layeredNavigation) {
                    if ([strategy isEqual:@"adaptive"] && CACurrentMediaTime() >= nextHintRead) {
                        nextHintRead = CACurrentMediaTime() + 10;
                        NSData *data = [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:@"retest.json"]];
                        if (data.length && data.length < 16384) {
                            id hints = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                            if ([hints isKindOfClass:NSDictionary.class] && [hints[@"runID"] isEqual:runID])
                                [graph updateRetestHints:hints[@"entries"]];
                        }
                    }
                    NSTimeInterval graphStart = CACurrentMediaTime();
                    NSMutableDictionary *observation = [[graph observe:page blocked:[guard exclusionsForCandidates:candidates]
                                                        time:graphStart] mutableCopy];
                    observation[@"graphObserveMs"] = @((CACurrentMediaTime()-graphStart)*1000);
                    FBAudit(audit, observation);
                    graphArrival=[observation[@"confirmedEntry"] length]>0;
                    if ([observation[@"confirmedEntry"] length] && [observation[@"scene"] length]) {
                        NSString *arrival = [NSString stringWithFormat:@"%@>%@", observation[@"confirmedEntry"], observation[@"scene"]];
                        if ([guard observeConfirmedRoute:arrival scene:observation[@"scene"] atTime:graphStart]) {
                            FBAudit(audit, @{@"kind":@"recovery_budget_reset", @"reason":@"sustained_scene_arrivals"});
                        }
                    }
                    if ([strategy isEqual:@"adaptive"] && [observation[@"confirmedEntry"] length])
                        NSLog(@"FB_ROUTE %@ %@ %@", [[NSISO8601DateFormatter new] stringFromDate:NSDate.date],
                              observation[@"scene"], observation[@"confirmedEntry"]);
                }
                if (pendingForward[@"awaitingGraph"]) {
                    [engine recordExecutionResult:graphArrival];
                    FBAudit(audit,@{@"kind":@"forward_feedback",@"result":graphArrival ? @"scene_changed" : @"unconfirmed_scene",
                        @"accepted":@(graphArrival)});
                    pendingForward=nil;
                }
                NSArray *regionExit = regionEligible && regionEnabled ? (inputVisible ?
                    [guard keyboardExitExclusionsForPage:page atTime:CACurrentMediaTime()] : [guard regionExclusionsForPage:page atTime:CACurrentMediaTime()]) : nil;
                if (regionEligible && regionEnabled && (guard.navigationOutcome || guard.cooldownHits)) {
                    FBAudit(audit, @{@"kind":@"region_observation", @"outcome":guard.navigationOutcome ?: @"cooldown",
                                     @"cooldownHits":@(guard.cooldownHits), @"pageKey":page[@"pageKey"]});
                }
                if (regionEligible && regionEnabled && guard.regionDecision) {
                    if ([@[@"cycle", @"region_budget"] containsObject:guard.regionDecision])
                        [graph settleRegionAt:CACurrentMediaTime() loop:[guard.regionDecision isEqual:@"cycle"]];
                    FBAudit(audit, @{@"kind":@"region_decision", @"reason":guard.regionDecision,
                        @"step":@(guard.exitAttempts), @"scene":guard.regionScene, @"pageKey":page[@"pageKey"], @"hasExit":@(regionExit != nil)});
                    NSString *failurePage=page[@"pageKey"];
                    if (FBShouldCaptureExitFailure(guard.regionDecision,exitFailureEvidencePages.count,
                                                   [exitFailureEvidencePages containsObject:failurePage])) {
                        NSString *stem=[@"observed-exit-failure-" stringByAppendingString:failurePage];
                        NSDictionary *evidence=@{@"pageKey":failurePage,@"nodeCount":page[@"nodeCount"],@"xml":page[@"xml"],
                            @"fingerprint":guard.fingerprint,@"snapshot":normalized,@"timestamp":[[NSISO8601DateFormatter new] stringFromDate:NSDate.date]};
                        NSError *writeError=nil;
                        NSData *treeData=[NSJSONSerialization dataWithJSONObject:evidence options:0 error:&writeError];
                        NSData *imageData=app.screenshot.PNGRepresentation;
                        if (!treeData || !imageData || ![treeData writeToFile:[directory stringByAppendingPathComponent:[stem stringByAppendingString:@".json"]] options:NSDataWritingAtomic error:&writeError] ||
                            ![imageData writeToFile:[directory stringByAppendingPathComponent:[stem stringByAppendingString:@".png"]] options:NSDataWritingAtomic error:&writeError]) {
                            stopReason=@"evidence_write_failed"; runError=writeError ?: FBError(@"Cannot preserve failed exit evidence"); break;
                        }
                        [exitFailureEvidencePages addObject:failurePage];
                        FBAudit(audit,@{@"kind":@"exit_failure_evidence",@"reason":guard.regionDecision,@"pageKey":failurePage,@"evidenceStem":stem});
                    }
                }
                if (regionExit) selectionExhausted = NO;
                // Once the final-observation reserve begins, neither recovery
                // nor a new model action may change the currently observed UI.
                NSTimeInterval outcomeReserve = accountForRelaunch ? 4 : FBOutcomeReserve(longestActionSeconds, policy.readOnly);
                if (!policy.readOnly && CACurrentMediaTime() >= deadline - outcomeReserve) {
                    if (accountForRelaunch && finalSnapshotAvailable &&
                        CACurrentMediaTime()-cycleStart<10 && !recovering && !pendingForward && !pendingExitFeedback) {
                        observationTail=MAX(0,CACurrentMediaTime()-(deadline-4));
                        break;
                    }
                    if (!reserveLogged) {
                        reserveLogged = YES;
                        FBAudit(audit,@{@"kind":@"outcome_reserve",@"seconds":@(outcomeReserve),
                                       @"longestActionSeconds":@(longestActionSeconds)});
                    }
                    [NSThread sleepForTimeInterval:0.1];
                    continue;
                }
                if (regionEligible && regionEnabled && !inputVisible && visualHint && visualSheetAttempts<2 &&
                    CACurrentMediaTime()>=nextVisualSheetAttempt && ((verifyForward && !visualSheetAttempts) || regionExit || [guard regionNeedsExitAtTime:CACurrentMediaTime()] ||
                    [guard regionalExitBackoffAtTime:CACurrentMediaTime()])) {
                    // The unlabelled accessibility element remains outside the
                    // model candidate pool. Only a fresh matching tree AND a
                    // verified visible X glyph can dispatch this bounded dismissal.
                    nextVisualSheetAttempt=CACurrentMediaTime()+5;
                    ++visualSheetAttempts;
                    __block BOOL dispatched=NO;
                    BOOL completed=FBPerformTargetOperation(testCase,app,^{
                        NSError *freshError=nil;
                        id<XCUIElementSnapshot> fresh=[app snapshotWithError:&freshError];
                        if(!fresh || freshError || app.state!=XCUIApplicationStateRunningForeground)return;
                        CGRect f=fresh.frame;
                        if(!CGRectEqualToRect(f,viewportFrame) || !CGRectEqualToRect(f,app.frame))return;
                        NSUInteger freshRemaining=5000;BOOL freshInput=NO;
                        NSDictionary *freshRaw=FBNormalize(fresh,0,&freshRemaining,@[],&freshInput,@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]);
                        if(!freshRaw || !freshRemaining || freshInput)return;
                        NSArray *freshHints=[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:freshRaw] bundleID:bundle][@"sheetDismissHints"];
                        if(freshHints.count!=1 || ![freshHints.firstObject isEqual:visualHint])return;
                        XCUIScreenshot *freshShot=app.screenshot;
                        if(!FBHasVisualCloseGlyph(freshShot.image.CGImage,f,visualHint[@"bounds"]) || CACurrentMediaTime()>=deadline-outcomeReserve)return;
                        NSArray *b=visualHint[@"bounds"];
                        double x=([b[0] doubleValue]+[b[2] doubleValue])/2, y=([b[1] doubleValue]+[b[3] doubleValue])/2;
                        [[app coordinateWithNormalizedOffset:CGVectorMake((x-CGRectGetMinX(f))/CGRectGetWidth(f),(y-CGRectGetMinY(f))/CGRectGetHeight(f))] tap];
                        dispatched=YES;
                    });
                    FBAudit(audit,@{@"kind":@"visual_sheet_dismissal",@"result":completed && dispatched?@"dispatched":@"unverified",
                        @"pageKey":page[@"pageKey"],@"attempt":@(visualSheetAttempts)});
                    if(completed && dispatched) {
                        pendingVisualSheetHint=visualHint;pendingVisualSheetPage=page[@"pageKey"];
                        [graph invalidate];finalSnapshotAvailable=NO;continue;
                    }
                }
                if (regionEligible && regionEnabled && inputVisible && !regionExit &&
                    [guard keyboardRegionNeedsExitAtTime:CACurrentMediaTime()] && CACurrentMediaTime() >= nextKeyboardDismissal) {
                    nextKeyboardDismissal = CACurrentMediaTime()+10;
                    __block BOOL dismissed = NO;
                    BOOL inspected = FBPerformTargetOperation(testCase,app,^{
                        XCUIElement *keyboard = app.keyboards.firstMatch;
                        if (!keyboard.exists) return;
                        // Only an explicit keyboard-dismiss control is eligible.
                        // Return, Search, and Done may submit input, so never use them here.
                        XCUIElementQuery *matches = [[keyboard descendantsMatchingType:XCUIElementTypeAny]
                            matchingPredicate:[NSPredicate predicateWithFormat:@"label IN %@",@[@"Hide keyboard",@"Dismiss keyboard",@"隐藏键盘",@"收起键盘"]]];
                        if (matches.count==1 && matches.firstMatch.enabled && matches.firstMatch.hittable) {
                            [matches.firstMatch tap]; dismissed=YES;
                        }
                    });
                    FBAudit(audit,@{@"kind":@"keyboard_dismissal",@"result":inspected && dismissed ? @"explicit_hide_dispatched" : @"unavailable"});
                    if (inspected && dismissed) { finalSnapshotAvailable=NO; continue; }
                }
                BOOL regionalRecovery = regionEligible && regionEnabled && !regionExit &&
                    [guard regionalRecoveryRequiredAtTime:CACurrentMediaTime()];
                if (regionEligible && regionEnabled && !regionExit && !regionalRecovery &&
                    [guard regionalExitBackoffAtTime:CACurrentMediaTime()]) {
                    [NSThread sleepForTimeInterval:0.5];
                    continue;
                }
                if (!verifyForward || !layeredNavigation || candidates.count || regionExit ||
                    passivePreviewPage || regionalRecovery || [page[@"layoutBackHints"] count]) emptySince=0;
                else {
                    if (!emptySince) emptySince=CACurrentMediaTime();
                    if (CACurrentMediaTime()-emptySince<5) {
                        FBAudit(audit,@{@"kind":@"settling",@"reason":@"empty_content_grace"});
                        [NSThread sleepForTimeInterval:0.3];
                        continue;
                    }
                }
                BOOL forwardAvailable = layeredNavigation && [guard hasForwardActionForCandidates:candidates];
                BOOL exhaustionCandidate = !regionExit && page && remaining > 0 && !snapshotError &&
                    (selectionExhausted || (layeredNavigation ? !forwardAvailable :
                        ![guard hasAvailableActionForCandidates:candidates canGoBack:canGoBack]));
                BOOL oversizedRecovery=regionEnabled && !policy.readOnly && !business.configured &&
                    !preserveProcess && !remaining && !snapshotError && failures>=2 &&
                    app.state==XCUIApplicationStateRunningForeground;
                BOOL confirmedExhaustion = oversizedRecovery || regionalRecovery || [guard confirmExhaustion:exhaustionCandidate
                                                               atTime:CACurrentMediaTime() context:actionContext];
                if (exhaustionCandidate && !confirmedExhaustion) {
                    FBAudit(audit, @{@"kind":@"settling", @"reason":@"confirm_exhaustion",
                        @"fingerprint":guard.fingerprint, @"candidateCount":@(candidates.count)});
                    [NSThread sleepForTimeInterval:0.5];
                    continue;
                }
                NSArray *exitExclusions = !regionalRecovery && confirmedExhaustion && layeredNavigation && !(selectionExhausted && exitUnavailable) ?
                    [guard exhaustedExitExclusionsForCandidates:candidates] : nil;
                if (confirmedExhaustion && !exitExclusions) {
                    NSUInteger reopened = (regionalRecovery || oversizedRecovery) ? 0 : [guard beginNextPassForCandidates:candidates canGoBack:canGoBack];
                    if (reopened) {
                        selectionExhausted = NO;
                        FBAudit(audit, @{@"kind":@"exploration_pass", @"reason":@"revisit_effective_transitions",
                            @"reopenedActions":@(reopened), @"fingerprint":guard.fingerprint});
                        continue;
                    }
                    if(preserveProcess){stopReason=@"no_progress_exhausted";runError=FBError(@"Existing process exhausted; automatic restart disabled");break;}
                    NSTimeInterval recoveryTime = CACurrentMediaTime();
                    NSUInteger consecutiveRecoveries = [guard recoveryFailuresAtTime:recoveryTime];
                    if (consecutiveRecoveries >= 2) {
                        stopReason = oversizedRecovery ? @"snapshot_capacity_exhausted" : regionalRecovery ? @"regional_escape_exhausted" : @"no_progress_exhausted";
                        FBAudit(audit, @{
                            @"kind" : @"exploration_exhausted",
                            @"reason" : stopReason,
                            @"fingerprint" : guard.fingerprint,
                            @"candidateCount" : @(candidates.count),
                            @"totalRecoveries" : @(recoveries),
                            @"consecutiveRecoveries" : @(consecutiveRecoveries)
                        });
                        runError =
                            FBError(regionalRecovery ? @"Regional escape failed after two recoveries without sustained progress" : @"No unblocked accessibility actions after two recoveries without sustained progress");
                        break;
                    }
                    ++recoveries;
                    [guard recordRecoveryAtTime:recoveryTime];
                    selectionExhausted = NO;
                    FBAudit(audit, @{
                        @"kind" : @"recovery",
                        @"reason" : oversizedRecovery ? @"snapshot_capacity" : regionalRecovery ? @"regional_escape_exhausted" : @"no_available_action",
                        @"method" : @"relaunch_without_data_clear",
                        @"attempt" : @(recoveries),
                        @"consecutiveRecoveries" : @(consecutiveRecoveries+1),
                        @"fingerprint" : guard.fingerprint ?: @""
                    });
                    NSLog(@"SOURCE_RECOVERY attempt=%lu reason=%@",
                          (unsigned long)recoveries,regionalRecovery ? @"regional_escape_exhausted" : @"no_available_action");
                    [graph resetContextAt:CACurrentMediaTime()];
                    [guard clearPending];
                    if (pendingExitFeedback) [engine recordExecutionResult:NO];
                    pendingExitFeedback = NO;
                    pendingAccountCancelPage = nil;
                    [business invalidatePending];finalSnapshotAvailable=NO;
                    if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                    relaunchStarted=CACurrentMediaTime();
                    [app terminate];
                    if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                    [app launch];
                    failures = 0;
                    [NSThread sleepForTimeInterval:MAX(throttle, 0.5)];
                    continue;
                }
                if (!page || remaining == 0 || snapshotError) {
                    if (pendingForward || pendingExitFeedback) {
                        [engine recordExecutionResult:NO];
                        [guard discardInterruptedAction];
                        [graph invalidate];
                        FBAudit(audit,@{@"kind":pendingForward ? @"forward_feedback" : @"exit_postcondition",@"result":@"unknown"});
                        pendingForward=nil;
                        pendingExitFeedback=NO;
                    }
                    FBAudit(audit, @{
                        @"kind" : @"snapshot_rejected",
                        @"reason" : remaining == 0 ? @"node_limit" : @"no_actionable_elements",
                        @"nodeCount" : @(limit-remaining), @"nodeBudget":@(limit)
                    });
                    if (++failures >= 10) {
                        stopReason = @"snapshot_unavailable";
                        runError = FBError(@"No usable accessibility tree after 10 attempts");
                        break;
                    }
                    [NSThread sleepForTimeInterval:MAX(throttle, 0.5)];
                    continue;
                }
                lastXML = page[@"xml"];
                if (diagnosticPages.count < 12 && ![diagnosticPages containsObject:page[@"pageKey"]]) {
                    [diagnosticPages addObject:page[@"pageKey"]];
                    NSData *nativeData = [NSJSONSerialization dataWithJSONObject:normalized options:0 error:nil];
                    if (![nativeData writeToFile:[directory stringByAppendingPathComponent:
                            [NSString stringWithFormat:@"native-tree-%@.json", page[@"pageKey"]]]
                            options:NSDataWritingAtomic error:nil]) {
                        stopReason = @"evidence_write_failed";
                        runError = FBError(@"Cannot persist native snapshot");
                        break;
                    }
                    XCTAttachment *tree = [XCTAttachment attachmentWithData:nativeData
                        uniformTypeIdentifier:@"public.json"];
                    tree.name = [@"source-native-tree-" stringByAppendingString:page[@"pageKey"]];
                    tree.lifetime = XCTAttachmentLifetimeKeepAlways;
                    [testCase addAttachment:tree];
                }
                // The setup and evidence write above can consume the remaining budget.
                if (CACurrentMediaTime() >= deadline - outcomeReserve) {
                    [NSThread sleepForTimeInterval:0.1];
                    continue;
                }
                NSError *decisionError = nil;
                NSMutableArray *exclusions = [(layeredNavigation ? [guard forwardSelectionExclusionsForCandidates:candidates] :
                    [guard selectionExclusionsForCandidates:candidates]) mutableCopy];
                if (policy.readOnly && !reviewedBack) [exclusions addObject:@{@"act":@"BACK"}];
                NSArray *navigationExclusions = (policy.readOnly || inputVisible || (layeredNavigation && guard.hasObservedParent)) ? nil :
                    [guard navigationExclusionsForCandidates:candidates];
                BOOL graphMayPlan = layeredNavigation && !guard.protectingArrival && !toolbarExit && !regionExit && !exitExclusions && !navigationExclusions;
                NSArray *planMask = graphMayPlan ? [graph maskForPlanWithAllowedExclusions:exclusions] : nil;
                NSString *graphDecisionReason = graph ? (graphMayPlan ? graph.selectionReason : @"guard_priority") : nil;
                NSDictionary *action = [engine nextActionForXML:lastXML
                                                        pageKey:page[@"activityKey"] ?: page[@"pageKey"]
                                               excludingActions:toolbarExit ?: regionExit ?: exitExclusions ?: navigationExclusions ?: planMask ?: exclusions
                                                          error:&decisionError];
                if (!toolbarExit && !regionExit && !exitExclusions && (navigationExclusions || planMask) && [action[@"act"] isEqual:@"NOP"]) {
                    if (planMask) graphDecisionReason = @"native_no_action";
                    navigationExclusions = nil;
                    planMask = nil;
                    action = [engine nextActionForXML:lastXML
                                             pageKey:page[@"activityKey"] ?: page[@"pageKey"]
                                    excludingActions:exclusions
                                               error:&decisionError];
                }
                if (!action) {
                    stopReason = @"engine_error";
                    FBAudit(audit, @{
                        @"kind" : @"engine_error",
                        @"reason" : decisionError.localizedDescription ?: @"no action"
                    });
                    runError = decisionError ?: FBError(@"Engine returned no action");
                    break;
                }
                NSDictionary *selectedTarget = nil;
                NSMutableDictionary *targetDiagnostic=[NSMutableDictionary dictionary];
                NSString *act = action[@"act"];
                NSString *state = [action[@"sid"] length] ? action[@"sid"] : page[@"pageKey"];
                BOOL executed = NO, businessClickAllowed=NO;
                NSString *navigationMethod = nil;
                NSString *reason = @"unsupported_action";
                if ([act isEqualToString:@"NOP"] &&
                    [action[@"reason"] isEqualToString:@"no_available_action"]) {
                    selectionExhausted = YES;
                    selectionExhaustedContext = actionContext;
                    exitUnavailable = exitExclusions != nil;
                    reason = @"no_available_action";
                }
                if (exitExclusions && ![act isEqual:@"NOP"]) selectionExhausted = NO;
                if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                if ([act isEqualToString:@"BACK"] && !policy.readOnly) {
                    __block XCUIElement *button = nil;
                    __block BOOL visualBack = NO, visualTapAttempted = NO;
                    BOOL drawer = [page[@"escapeGesture"] hasPrefix:@"drawer_swipe_"];
                    BOOL backResolved = drawer || FBPerformTargetOperation(testCase, app, ^{
                        button = FBBackButton(app);
                        if (button || !regionEnabled || inputVisible || !(regionExit || exitExclusions)) return;
                        NSTimeInterval lookupDeadline = MIN(deadline-outcomeReserve, CACurrentMediaTime()+3);
                        for (NSDictionary *target in [FBTreeAdapter scopedHeaderReturnTargets:candidates]) {
                            button = FBFreshSingleTarget(app, target, lookupDeadline, targetDiagnostic);
                            if (button) return;
                        }
                        NSArray *hints = [candidates filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
                            ^BOOL(NSDictionary *item, NSDictionary *bindings) { return item[@"backChevronBounds"] != nil; }]];
                        BOOL layoutBack = hints.count == 0;
                        if (layoutBack) hints = page[@"layoutBackHints"];
                        if (hints.count != 1) {
                            targetDiagnostic[@"visualBack"] = hints.count ? @"ambiguous" : @"missing_hint";
                            return;
                        }
                        NSDictionary *hint = hints.firstObject;
                        if (!layoutBack) {
                            if (!FBHasVisualBackChevron(app.screenshot.image.CGImage, viewportFrame, hint[@"backChevronBounds"])) {
                                targetDiagnostic[@"visualBack"] = @"glyph_unverified";
                                return;
                            }
                            targetDiagnostic[@"visualBack"] = @"glyph_verified";
                            button = FBFreshSingleTarget(app, hint, MIN(deadline, CACurrentMediaTime()+3), targetDiagnostic);
                            visualBack = button != nil;
                            if (button || ![targetDiagnostic[@"matches"] isEqual:@1] ||
                                ![targetDiagnostic[@"complete"] boolValue]) return;
                        }
                        if ([visualBackTappedPage isEqual:page[@"pageKey"]] || visualHints.count) return;
                        if (layoutBack) targetDiagnostic[@"visualBack"] = @"layout_hint_unconfirmed";

                        NSError *freshError = nil;
                        id<XCUIElementSnapshot> fresh = [app snapshotWithError:&freshError];
                        CGRect frame = fresh.frame;
                        if (!fresh || freshError || !CGRectEqualToRect(frame, viewportFrame) ||
                            !CGRectEqualToRect(frame, app.frame) || app.state != XCUIApplicationStateRunningForeground) return;
                        NSUInteger budget = 5000;
                        BOOL freshInput = NO;
                        NSDictionary *tree = FBNormalize(fresh, 0, &budget, @[], &freshInput, viewport);
                        if (!tree || !budget || freshInput) return;
                        NSDictionary *freshPage = [FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:tree] bundleID:bundle];
                        if (![freshPage[@"pageKey"] isEqual:page[@"pageKey"]] || [freshPage[@"sheetDismissHints"] count]) return;
                        NSArray *freshHints = [freshPage[@"candidates"] filteredArrayUsingPredicate:
                            [NSPredicate predicateWithFormat:@"backChevronBounds != nil"]];
                        if (layoutBack && freshHints.count == 0) freshHints = freshPage[@"layoutBackHints"];
                        if (freshHints.count != 1 || ![freshHints.firstObject isEqual:hint]) return;

                        CGPoint point;
                        XCUIScreenshot *shot = app.screenshot;
                        if (FBHasCenteredCard(shot.image.CGImage) ||
                            !FBVisualBackTapPoint(shot.image.CGImage, frame, hint, &point) ||
                            CACurrentMediaTime() >= deadline-outcomeReserve) return;
                        targetDiagnostic[@"visualBack"] = layoutBack ? @"layout_glyph_verified" : @"glyph_verified";
                        visualTapAttempted = YES;
                        [[app coordinateWithNormalizedOffset:CGVectorMake(point.x,point.y)] tap];
                    });
                    if (visualTapAttempted) visualBackTappedPage = page[@"pageKey"];
                    navigationMethod = visualTapAttempted ? @"visual_verified_coordinate" : visualBack ? @"visual_verified_native_button" : button ? @"native_button" : page[@"escapeGesture"];
                    __block BOOL backExecuted = visualTapAttempted;
                    BOOL backDispatched = backResolved && (visualTapAttempted || gesture(^{
                        backExecuted = FBBack(app, button, page[@"escapeGesture"]);
                    }));
                    if (passivePreviewPage) passivePreviewPage=nil;
                    executed = backDispatched && backExecuted;
                    reason = backDispatched ? @"no_native_back_target" : @"target_stale_or_not_hittable";
                } else if(preserveProcess && ([@[@"ACTIVATE",@"START",@"RESTART"] containsObject:act])){
                    stopReason=@"restart_action_blocked";runError=FBError(@"Model lifecycle action disabled in preserved-process mode");break;
                } else if ([act isEqualToString:@"ACTIVATE"] || [act isEqualToString:@"START"]) {
                    [app activate];
                    executed = YES;
                } else if ([act isEqualToString:@"RESTART"]) {
                    [app terminate];
                    if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                    [app launch];
                    executed = YES;
                } else {
                    NSDictionary *effectiveAction=action;
                    if (policy.readOnly && [act isEqual:@"BACK"] && reviewedBack) {
                        effectiveAction=@{@"act":@"CLICK",@"pos":reviewedBack[@"bounds"]};
                        navigationMethod=@"reviewed_native_button";
                    }
                    NSDictionary *target = [FBTreeAdapter targetForAction:effectiveAction candidates:candidates];
                    if (policy.readOnly && target) {
                        NSError *freshError=nil;
                        id<XCUIElementSnapshot> fresh=[app snapshotWithError:&freshError];
                        NSUInteger freshRemaining=5000;
                        BOOL freshInput=NO;
                        CGRect f=fresh.frame;
                        NSMutableDictionary *freshRaw=[FBNormalize(fresh,0,&freshRemaining,@[],&freshInput,@[@(f.origin.x),@(f.origin.y),@(f.size.width),@(f.size.height)]) mutableCopy];
                        if(freshRaw)freshRaw[@"inputVisible"]=@(freshInput);
                        // Validate every alternative before a live query can resolve it. Never fall back on a failed raw snapshot.
                        NSArray *alternatives=target[@"alternatives"] ?: @[target];
                        BOOL allowed=freshRaw!=nil && freshRemaining>0 && !freshError;
                        for (NSDictionary *candidate in alternatives)
                            if (![policy allowsAction:effectiveAction target:candidate inSnapshot:freshRaw]) allowed=NO;
                        // BACK uses the validated native return control. Edge gestures are not a substitute for a working button.
                        if (!allowed) { target=nil; targetDiagnostic[@"reason"]=@"readonly_fresh_snapshot_rejected"; }
                    }
                    if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                    __block NSDictionary *resolvedTarget = nil;
                    __block XCUIElement *element = nil;
                    if (target && [@[@"CLICK",@"LONG_CLICK"] containsObject:effectiveAction[@"act"]] && !policy.readOnly) {
                        for (NSDictionary *item in (target[@"alternatives"] ?: @[target])) {
                            if (FBUnsafeInteraction(item[@"label"]) || FBUnsafeInteraction(item[@"identifier"]) ||
                                [item[@"secure"] boolValue]) {
                                target=nil;
                                targetDiagnostic[@"reason"]=@"unsafe_interaction";
                                break;
                            }
                        }
                    }
                    NSTimeInterval lookupStart=CACurrentMediaTime();
                    if (target && !FBPerformTargetOperation(testCase, app, ^{
                        NSDictionary *match = nil;
                        element = FBFreshTarget(app, target, &match, targetDiagnostic);
                        resolvedTarget = match;
                    })) {
                        element = nil;
                        targetDiagnostic[@"reason"] = @"target_stale_or_not_hittable";
                    }
                    targetDiagnostic[@"lookupMs"]=@((CACurrentMediaTime()-lookupStart)*1000);
                    targetDiagnostic[@"outcome"]=FBLookupOutcome(targetDiagnostic);
                    target = resolvedTarget ?: target;
                    selectedTarget = target;
                    if (!selectionExhausted)
                        reason = targetDiagnostic[@"reason"] ?: (target ? @"target_stale_or_not_hittable" : @"no_unique_action_target");
                    if (policy.readOnly && element && (springboard.alerts.firstMatch.exists || app.alerts.firstMatch.exists || app.sheets.firstMatch.exists)) {
                        element=nil;
                        reason=@"readonly_alert_blocked";
                        targetDiagnostic[@"reason"]=reason;
                    }
                    if(!FBCheckDispatch(business,CACurrentMediaTime(),&stopReason,&runError,audit))break;
                    if (element) {
                        businessClickAllowed=policy.readOnly && [act isEqual:@"CLICK"] && [effectiveAction[@"act"] isEqual:@"CLICK"];
                        if ([effectiveAction[@"act"] isEqualToString:@"CLICK"]) {
                            executed = gesture(^{ [element tap]; });
                            if (!executed) reason = @"target_stale_or_not_hittable";
                            NSString *text = action[@"text"];
                            if (executed && !policy.readOnly && !regionEnabled && [target[@"editable"] boolValue] && [text isKindOfClass:NSString.class] &&
                                text.length && text.length <= 128) {
                                executed = gesture(^{ [element typeText:text]; });
                                if (!executed) reason = @"target_stale_or_not_hittable";
                            }
                        } else if (!policy.readOnly && [act isEqualToString:@"LONG_CLICK"]) {
                            executed = gesture(^{ [element pressForDuration:1]; });
                            if (!executed) reason = @"target_stale_or_not_hittable";
                        } else if ([target[@"scrollable"] boolValue]) {
                            if ([act isEqualToString:@"SCROLL_BOTTOM_UP"] ||
                                [act isEqualToString:@"SCROLL_BOTTOM_UP_N"]) {
                                executed = gesture(^{ [element swipeUp]; });
                                if (!executed) reason = @"target_stale_or_not_hittable";
                            } else if ([act isEqualToString:@"SCROLL_TOP_DOWN"]) {
                                executed = gesture(^{ [element swipeDown]; });
                                if (!executed) reason = @"target_stale_or_not_hittable";
                            } else if ([act isEqualToString:@"SCROLL_RIGHT_LEFT"]) {
                                executed = gesture(^{ [element swipeLeft]; });
                                if (!executed) reason = @"target_stale_or_not_hittable";
                            } else if ([act isEqualToString:@"SCROLL_LEFT_RIGHT"]) {
                                executed = gesture(^{ [element swipeRight]; });
                                if (!executed) reason = @"target_stale_or_not_hittable";
                            }
                        }
                    }
                }
                [business recordAction:action target:selectedTarget allowed:businessClickAllowed executed:executed atTime:CACurrentMediaTime()];
                if (!dismissingCard) regionExitConfirmationUntil = executed && regionExit ? CACurrentMediaTime()+8 : 0;
                longestActionSeconds = MAX(longestActionSeconds, CACurrentMediaTime()-started);
                if(executed) {
                    finalSnapshotAvailable=NO;
                    if([excludedModules containsObject:selectedTarget[@"label"] ?: @""])[executedExcluded addObject:selectedTarget[@"label"]];
                }
                NSMutableDictionary *record = [@{
                    @"kind" : @"action",
                    @"state" : state,
                    @"pageKey" : page[@"pageKey"],
                    @"activityKey":page[@"activityKey"] ?: @"",
                    @"act" : act ?: @"",
                    @"executed" : @(executed),
                    @"reason" : executed ? @"executed" : reason,
                    @"candidateCount" : @(candidates.count),
                    @"nodeCount" : page[@"nodeCount"] ?: @0,
                    @"elapsedMs" : @((CACurrentMediaTime() - started) * 1000)
                } mutableCopy];
                NSString *exitPostcondition = nil;
                BOOL drawerBack = [act isEqual:@"BACK"] && [navigationMethod hasPrefix:@"drawer_swipe_"];
                BOOL parentBack = [act isEqual:@"BACK"] || ([act isEqual:@"CLICK"] &&
                    ([selectedTarget[@"recognition"] isEqual:@"inferred_header_back"] ||
                     [selectedTarget[@"navigationHeaderDismiss"] boolValue]));
                if (parentBack) exitPostcondition = drawerBack ? @"drawer" : @"parent";
                if (layeredNavigation) {
                    record[@"structureToken"] = page[@"structureToken"];
                    record[@"instanceToken"] = page[@"instanceToken"];
                    if (graphDecisionReason) record[@"graphDecisionReason"] = graphDecisionReason;
                    if (planMask) record[@"plannedStep"] = graph.recommendation[@"step"];
                    if (exitPostcondition) [graph invalidate];
                    else [graph record:action executed:executed reason:reason time:started planned:planMask != nil];
                }
                record[@"selectionSource"]=toolbarExit ? @"toolbar" : regionExit ? @"region" :
                    exitExclusions ? @"layer_exit" : navigationExclusions ? @"navigation" :
                    planMask ? @"graph" : @"reuse";
                record[@"selectionInputCount"]=@(candidates.count);
                record[@"selectionExclusionCount"]=@(exclusions.count);
                if (layeredNavigation && !toolbarExit && !regionExit && !exitExclusions && !navigationExclusions && !planMask)
                    record[@"deferredRetryCount"] = @(guard.deferredRetryCount);
                if (regionEligible && regionEnabled && (layeredNavigation || regionExit)) record[@"regionScene"] = guard.regionScene;
                if (regionExit) record[@"regionExit"] = guard.regionDecision;
                else if (exitExclusions) record[@"confirmedExhaustionExit"] = @YES;
                else if (navigationExclusions) record[@"navigationPriority"] = @YES;
                if (targetDiagnostic.count) record[@"targetResolution"]=targetDiagnostic;
                if (selectedTarget) {
                    record[@"targetLabel"] = selectedTarget[@"label"] ?: @"";
                    record[@"recognition"] = selectedTarget[@"recognition"] ?: @"native_role";
                    record[@"liveMatchCount"] = selectedTarget[@"liveMatchCount"] ?: @1;
                }
                record[@"inferredCandidateCount"] = @([[candidates filteredArrayUsingPredicate:
                    [NSPredicate predicateWithFormat:@"recognition IN %@", @[@"inferred_label",@"reviewed_inferred_label"]]] count]);
                if (action[@"pos"])
                    record[@"bounds"] = action[@"pos"];
                if ([act isEqualToString:@"BACK"])
                    record[@"navigationMethod"] = navigationMethod ?: @"unavailable";
                record[@"beforeFingerprint"] = guard.fingerprint;
                if (![act isEqualToString:@"NOP"]) {
                    pendingExitFeedback = executed && exitPostcondition != nil;
                    if (verifyForward && executed && !pendingExitFeedback &&
                        ([act isEqual:@"CLICK"] || [act hasPrefix:@"SCROLL_"])) {
                        pendingForward=@{@"act":act,@"fingerprint":guard.fingerprint,
                            @"openedPreview":@([act isEqual:@"CLICK"] && [@[@"查看大图",@"图片预览",@"View Image",@"View Full Size"] containsObject:selectedTarget[@"label"] ?: @""]),
                            @"structure":page[@"structureToken"] ?: @"",@"activity":page[@"activityKey"] ?: @"",
                            @"path":selectedTarget[@"nativePath"] ?: @[],
                            @"tab":selectedTarget[@"navigationTabID"] ?: @"",
                            @"entry":selectedTarget[@"entryToken"] ?: @"",
                            @"selected":selectedTarget[@"selected"] ?: @NO,
                            @"viewport":[act hasPrefix:@"SCROLL_"] ? FBViewport(page,selectedTarget[@"nativePath"]) : @[],
                            @"keyboard":@(inputVisible),@"editable":selectedTarget[@"editable"] ?: @NO};
                    }
                    if (!pendingExitFeedback && !pendingForward) [engine recordExecutionResult:executed];
                    record[@"modelExecutionFeedback"] = pendingExitFeedback ? @"awaiting_exit_confirmation" :
                        pendingForward ? @"awaiting_forward_confirmation" :
                        executed ? @"executed" : @"rejected_chain_discarded";
                }
                NSMutableDictionary *guardAction = [action mutableCopy];
                if (!executed && [record[@"targetResolution"][@"outcome"] isEqual:@"not_hittable"] && selectedTarget[@"recognition"])
                    guardAction[@"coveredRole"]=selectedTarget[@"recognition"];
                guardAction[@"elapsedSeconds"] = @([record[@"elapsedMs"] doubleValue] / 1000.0);
                if (exitPostcondition) {
                    guardAction[@"exitPostcondition"] = exitPostcondition;
                    record[@"exitPostcondition"] = exitPostcondition;
                }
                [guard recordAction:guardAction executed:executed reason:reason];
                record[@"stalledRejectionCount"] = @(guard.stalledRejectionCount);
                record[@"blockedActionCount"] = @(guard.blockedCount);
                FBAudit(audit, record);
                if (executed) {
                    ++steps;
                    failures = 0;
                    NSLog(@"state %@ action %@ throttle %.2f source=xctest", state, act, throttle);
                } else {
                    ++rejected;
                    if (guard.stalledRejectionCount >= 15) {
                        stopReason = @"consecutive_rejections";
                        runError = FBError(
                            @"15 rejected selections without eliminating or retrying a fresh candidate");
                        break;
                    }
                }
                [NSThread sleepForTimeInterval:MAX(throttle, 0.1)];
            }
            } @finally {
                if (accountForRelaunch) {
                    NSTimeInterval end=CACurrentMediaTime();
                    double overlap=relaunchSeconds-priorRecovery;
                    if (relaunchStarted) overlap+=end-MAX(cycleStart,relaunchStarted);
                    double lost=FBStalledSeconds(end-cycleStart,overlap,blockedGestures);
                    if (lost>0) {
                        stalledSeconds+=lost;
                        deadline+=lost;
                        business=[[FBBusinessDepth alloc] initWithEnvironment:env startTime:runStarted deadline:deadline];
                        FBAudit(audit,@{@"kind":@"interaction_stall",@"excludedSeconds":@(lost),@"blockedGestureSeconds":@(blockedGestures)});
                    }
                }
            }
        }
        if (obstructedSince >= 0 && [stopReason isEqual:@"time_budget"]) stopReason = @"modal_obstruction";
        success =
            [stopReason isEqualToString:@"time_budget"] && CACurrentMediaTime() >= deadline-(accountForRelaunch?4:0) && steps > 0;
        if(business.configured && ![[business qualityAtTime:CACurrentMediaTime() finalSnapshotAvailable:finalSnapshotAvailable][@"passed"] boolValue]) {
            success=NO;if(!runError)runError=FBError(@"Business depth or 180-second exploration gate failed");
            if([stopReason isEqual:@"time_budget"])stopReason=@"business_depth_failed";
        }
        if (!success && !runError)
            runError = FBError(@"Source exploration ended without completing its budget");
    } @catch (NSException *exception) {
        stopReason = @"exception";
        runError = FBError([NSString stringWithFormat:@"Source explorer stopped: %@", exception.name]);
    } @finally {
        NSTimeInterval ended=CACurrentMediaTime();
        if (relaunchStarted) relaunchSeconds+=ended-relaunchStarted;
        NSTimeInterval effectiveSeconds=FBActiveSeconds(ended-runStarted,startupSeconds,relaunchSeconds,stalledSeconds,observationTail);
        if (accountForRelaunch && success && (!finalSnapshotAvailable || pendingForward || pendingExitFeedback)) {
            success=NO;stopReason=@"final_observation_missing";
            runError=FBError(@"Missing final observation after interaction");
        }
        if (accountForRelaunch && success && effectiveSeconds<duration) {
            success=NO;
            stopReason=@"effective_duration_shortfall";
            runError=FBError(@"Active workload duration not reached");
        }
        if (pendingForward) {
            [engine recordExecutionResult:NO];
            FBAudit(audit,@{@"kind":@"forward_feedback",@"result":@"unobserved"});
        }
        if (pendingExitFeedback) {
            [engine recordExecutionResult:NO];
            FBAudit(audit, @{@"kind":@"exit_postcondition", @"exitType":@"navigation", @"result":@"unobserved"});
        }
        if (pendingAccountCancelPage)
            FBAudit(audit, @{@"kind":@"exit_postcondition", @"exitType":@"account_cancel", @"result":@"unobserved",
                @"sourcePage":pendingAccountCancelPage});
        if (graph) {
            [graph invalidate];
            [graph settleRegionAt:CACurrentMediaTime() loop:NO];
            FBAudit(audit, @{@"kind":@"graph_summary", @"graph":graph.summary, @"memory":graph.memory});
        }
        NSUInteger states = engine.stateCount;
        [engine close];
        NSMutableDictionary *quality=[[business qualityAtTime:CACurrentMediaTime() finalSnapshotAvailable:finalSnapshotAvailable] mutableCopy];
        quality[@"excluded_modules"]=excludedModules ?: @[];
        NSNumber *exclusionVerified = policy.readOnly && policy.valid ? @YES : @NO;
        BOOL outcomePending = !finalSnapshotAvailable || business.finalOutcomePending ||
            steps > guard.observedActionCount;
        quality[@"exclusion_runtime_verified"] = exclusionVerified;
        quality[@"executed_excluded_modules"]=[executedExcluded.allObjects sortedArrayUsingSelector:@selector(compare:)];
        FBAudit(audit, @{
            @"kind" : @"summary",
            @"executed" : @(steps),
            @"rejected" : @(rejected),
            @"states" : @(states),
            @"completed" : @(success),
            @"elapsedSeconds":@(ended-runStarted),
            @"effectiveSeconds":@(effectiveSeconds),
            @"relaunchSeconds":@(relaunchSeconds),
            @"startupSeconds":@(startupSeconds),@"interactionStallSeconds":@(stalledSeconds),
            @"observationTailSeconds":@(observationTail),@"scopedInteractionOptions":@(bounded),
            @"finalSnapshotAvailable":@(finalSnapshotAvailable),
            @"stopReason" : stopReason,
            @"readOnly" : @(policy.readOnly),
            @"measurement" : business.configured ? @"business_profile" :
                (policy.readOnly ? @"accessibility_context_novelty" : @"accessibility_exploration"),
            @"businessCoverageClaimed" : @(business.configured),
            @"business_profile_configured":@(business.configured),
            @"noveltyContextOnly" : @(!business.configured),
            @"exploration_quality":quality,
            @"excluded_modules":excludedModules ?: @[],
            @"exclusion_runtime_verified":exclusionVerified,
            @"executed_excluded_modules":[executedExcluded.allObjects sortedArrayUsingSelector:@selector(compare:)],
            @"noEffectCount" : @(guard.noEffectCount),
            @"progressCount" : @(guard.progressCount),
            @"blockedActionCount" : @(guard.blockedCount),
            @"recoveries" : @(recoveries),
            @"finalOutcomePending" : (outcomePending ? @YES : @NO)
        });
        [audit closeFile];
        NSData *data = [NSData dataWithContentsOfFile:auditPath];
        if (data) {
            XCTAttachment *a = [XCTAttachment attachmentWithData:data uniformTypeIdentifier:@"public.json"];
            a.name = @"source-exploration.jsonl";
            a.lifetime = XCTAttachmentLifetimeKeepAlways;
            [testCase addAttachment:a];
        }
        if (lastXML) {
            XCTAttachment *a = [XCTAttachment attachmentWithString:lastXML];
            a.name = @"source-last-tree.xml";
            a.lifetime = XCTAttachmentLifetimeKeepAlways;
            [testCase addAttachment:a];
        }
        NSLog(@"SOURCE_SUMMARY completed=%d executed=%lu rejected=%lu", success, (unsigned long)steps,
              (unsigned long)rejected);
    }
    if (error)
        *error = runError;
    return success;
}
@end

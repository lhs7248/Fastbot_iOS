#import <Foundation/Foundation.h>
#import "FBExplorationGuard.h"

static NSDictionary *button(NSString *label, int y) {
    return @{@"label":label, @"clickable":@YES, @"bounds":@[@0,@(y),@60,@(y+10)]};
}
static NSDictionary *click(NSDictionary *button) {
    return @{@"act":@"CLICK", @"pos":button[@"bounds"]};
}
static void observe(FBExplorationGuard *guard, NSString *page, NSArray *items) {
    [guard observePage:@{@"activityKey":page, @"pageKey":page, @"candidates":items} inputVisible:NO];
}
int main(void) {
    @autoreleasepool {
        FBExplorationGuard *visits=[FBExplorationGuard new];
        visits.adaptiveEnabled=YES;
        NSDictionary *origin=button(@"Open",80), *edge=@{@"act":@"BACK"};
        for(int visit=0;visit<2;visit++) {
            observe(visits,@"origin",@[origin]);
            [visits recordAction:click(origin) executed:YES reason:@"executed"];
            observe(visits,@"empty",@[]);
            NSCAssert(![[visits exclusionsForCandidates:@[]] containsObject:edge],@"fresh forward visit");
            for(int j=0;j<2;j++) {
                [visits recordAction:edge executed:YES reason:@"executed"];
                observe(visits,@"empty",@[]);
            }
            NSCAssert([[visits exclusionsForCandidates:@[]] containsObject:edge],@"bounded back attempts");
            [visits clearPending];
        }
        FBExplorationGuard *probeGuard=[FBExplorationGuard new];
        probeGuard.adaptiveEnabled=YES;
        NSMutableArray *bar=[NSMutableArray array];
        for(int i=0;i<3;i++){
            NSMutableDictionary *item=[button([@(i) stringValue],i*20) mutableCopy];
            [item addEntriesFromDictionary:@{@"navigationGroup":@"main",@"navigationNativeBottomBar":@YES,
                @"navigationTabID":item[@"label"],@"navigationSelected":@(i==0)}];
            [bar addObject:item];
        }
        observe(probeGuard,@"root",bar);
        bar[0][@"navigationSelected"]=@NO;
        observe(probeGuard,@"child",bar);
        NSArray *probe=[probeGuard exhaustedExitExclusionsForCandidates:bar];
        NSCAssert([probe containsObject:click(bar[0])] && ![probe containsObject:click(bar[1])] &&
                  [probe containsObject:@{@"act":@"BACK"}],@"known bar probe excludes previous selection");
        NSCAssert([[probeGuard valueForKey:@"visitedNavigationTabs"] count]==1,@"probe is not arrival");
        FBExplorationGuard *recovery = [FBExplorationGuard new];
        [recovery observeRecoveryProgress:@"seen" atTime:0];
        [recovery recordRecoveryAtTime:10];
        [recovery observeRecoveryProgress:@"seen" atTime:41];
        NSCAssert([recovery recoveryFailuresAtTime:41] == 1, @"replayed route cannot replenish recovery");
        [recovery observeRecoveryProgress:@"new-1" atTime:42];
        [recovery observeRecoveryProgress:@"new-2" atTime:43];
        NSCAssert([recovery recoveryFailuresAtTime:43] == 0, @"sustained novel arrivals replenish recovery");
        [recovery recordRecoveryAtTime:44];
        [recovery recordRecoveryAtTime:45];
        NSCAssert([recovery recoveryFailuresAtTime:90] == 2, @"time and relaunch alone do not replenish recovery");
        for (int variant=0; variant<8; variant++) {
            FBExplorationGuard *g=[FBExplorationGuard new];
            for(int j=0;j<16;j++) [g observeRecoveryProgress:@(j).stringValue atTime:j*0.5];
            [g recordRecoveryAtTime:10];
            for(int j=0;j<16;j++){
                NSString *scene=@(variant==1 ? j%4 : (variant>=5 ? j%(variant+1) : j)).stringValue;
                double time=11+j*(variant==2 ? 2 : 8)+(variant==3 && j>=4 ? 90 : 0);
                [g observeConfirmedRoute:scene scene:variant==4 ? @"same" : scene atTime:time];
            }
            NSCAssert([g recoveryFailuresAtTime:300]==(variant==0 ? 0 : 1),@"known routes require sustained diverse arrivals: %d",variant);
        }

        FBExplorationGuard *guard = [FBExplorationGuard new];
        NSDictionary *list = button(@"Collection", 10), *first = button(@"First", 20), *second = button(@"Second", 40);
        NSDictionary *back = @{@"act":@"BACK"};
        NSDictionary *verifiedBack = @{@"act":@"BACK", @"exitPostcondition":@"parent"};
        FBExplorationGuard *unknown = [FBExplorationGuard new];
        observe(unknown, @"child", @[]);
        [unknown recordAction:verifiedBack executed:YES reason:@""];
        NSDictionary *stayed = [unknown observePage:@{@"pageKey":@"child", @"activityKey":@"child",
            @"candidates":@[]} inputVisible:NO];
        NSCAssert([stayed[@"exitOutcome"] isEqual:@"no_arrival"], @"unchanged return is rejected without a parent");
        [unknown recordAction:verifiedBack executed:YES reason:@""];
        NSDictionary *unknownArrival = [unknown observePage:@{@"pageKey":@"untracked", @"activityKey":@"untracked",
            @"candidates":@[]} inputVisible:NO];
        NSCAssert([unknownArrival[@"exitOutcome"] isEqual:@"parent_unverified"] && unknown.progressCount == 0,
            @"navigation without parent evidence cannot become an effective transition");
        FBExplorationGuard *verified = [FBExplorationGuard new];
        observe(verified, @"parent", @[list]);
        [verified recordAction:click(list) executed:YES reason:@""];
        observe(verified, @"child", @[]);
        [verified recordAction:verifiedBack executed:YES reason:@""];
        NSDictionary *unexpected = [verified observePage:@{@"pageKey":@"unexpected", @"activityKey":@"unexpected",
            @"candidates":@[]} inputVisible:NO];
        NSCAssert([unexpected[@"exitOutcome"] isEqual:@"unexpected_or_unconfirmed"] &&
            [unexpected[@"observedChange"] boolValue] && [unexpected[@"effect"] isEqual:@"no_observable_change"],
            @"a change to the wrong page cannot become an effective exit");
        NSCAssert(verified.hasObservedParent, @"an unexpected destination preserves the known parent");
        [verified recordAction:verifiedBack executed:YES reason:@""];
        NSDictionary *arrival = [verified observePage:@{@"pageKey":@"parent", @"activityKey":@"parent",
            @"candidates":@[list]} inputVisible:NO];
        NSCAssert([arrival[@"exitOutcome"] isEqual:@"confirmed"], @"known parent is verified");
        FBExplorationGuard *previewGuard = [FBExplorationGuard new];
        observe(previewGuard, @"parent", @[list]);
        [previewGuard recordAction:click(list) executed:YES reason:@""];
        NSDictionary *preview=@{@"pageKey":@"preview",@"activityKey":@"preview",
            @"escapeGesture":@"preview_tap",@"candidates":@[]};
        [previewGuard observePage:preview inputVisible:NO];
        [previewGuard regionExclusionsForPage:preview atTime:0];
        [previewGuard recordAction:verifiedBack executed:YES reason:@""];
        NSDictionary *middle=@{@"pageKey":@"middle",@"activityKey":@"middle",
            @"escapeGesture":@"edge_back",@"candidates":@[]};
        NSDictionary *partial=[previewGuard observePage:middle inputVisible:NO];
        NSCAssert([partial[@"exitOutcome"] isEqual:@"intermediate_layer"], @"closing a preview is partial progress");
        NSCAssert(previewGuard.observedActionCount == 2 && previewGuard.progressCount == 1,
            @"intermediate exits settle evidence without becoming confirmed progress");
        NSCAssert([previewGuard regionExclusionsForPage:middle atTime:4] &&
            [previewGuard.regionDecision isEqual:@"intermediate_ascend"], @"intermediate layer continues exit immediately");
        FBExplorationGuard *slowGuard = [FBExplorationGuard new];
        NSDictionary *slowRoot=@{@"pageKey":@"slow-root",@"activityKey":@"slow-root",@"candidates":@[list]};
        [slowGuard observePage:slowRoot inputVisible:NO];
        [slowGuard regionExclusionsForPage:slowRoot atTime:0];
        for (NSString *level in @[@"level-one", @"level-two"]) {
            NSMutableDictionary *slowClick=[click(list) mutableCopy];
            slowClick[@"elapsedSeconds"]=@12;
            [slowGuard recordAction:slowClick executed:YES reason:@""];
            observe(slowGuard,level,@[list]);
        }
        NSCAssert(![slowGuard regionNeedsExitAtTime:44] && [slowGuard regionNeedsExitAtTime:46],
            @"deep and slow route keeps a larger bounded budget for exiting");
        NSMutableDictionary *one = [button(@"A", 60) mutableCopy], *two = [button(@"B", 80) mutableCopy];
        [one addEntriesFromDictionary:@{@"navigationSelected":@YES, @"navigationGroup":@"group", @"navigationTabID":@"a"}];
        [two addEntriesFromDictionary:@{@"navigationGroup":@"group", @"navigationTabID":@"b"}];
        NSArray *root = @[list, one, two], *rows = @[first, second];
        FBExplorationGuard *drawerGuard = [FBExplorationGuard new];
        observe(drawerGuard, @"root", root);
        NSDictionary *drawerPage = @{@"pageKey":@"drawer", @"activityKey":@"drawer",
            @"escapeGesture":@"drawer_swipe_left", @"candidates":@[]};
        [drawerGuard observePage:drawerPage inputVisible:NO];
        NSDictionary *drawerBack = @{@"act":@"BACK", @"exitPostcondition":@"drawer"};
        [drawerGuard recordAction:drawerBack executed:YES reason:@""];
        NSCAssert([[[drawerGuard observePage:drawerPage inputVisible:NO] objectForKey:@"exitOutcome"] isEqual:@"no_arrival"],
            @"a drawer still on screen cannot confirm exit");
        [drawerGuard recordAction:drawerBack executed:YES reason:@""];
        NSDictionary *closed = [drawerGuard observePage:@{@"pageKey":@"root", @"activityKey":@"root",
            @"candidates":root} inputVisible:NO];
        NSCAssert([closed[@"exitOutcome"] isEqual:@"confirmed"], @"drawer disappearance restores the original selected tab");
        observe(guard, @"root", root);
        [guard recordAction:click(list) executed:YES reason:@""];
        observe(guard, @"list", rows);
        for (NSDictionary *row in rows) {
            NSCAssert([guard hasForwardActionForCandidates:rows], @"fresh sibling available");
            NSCAssert(![[guard forwardSelectionExclusionsForCandidates:rows] containsObject:click(row)], @"sibling selectable");
            [guard recordAction:click(row) executed:YES reason:@""];
            observe(guard, @"detail", @[]);
            NSCAssert(![guard hasForwardActionForCandidates:@[]], @"empty detail");
            NSCAssert(![guard confirmExhaustion:YES atTime:0], @"first observation");
            NSCAssert(![guard confirmExhaustion:YES atTime:1], @"still settling");
            NSCAssert([guard confirmExhaustion:YES atTime:2], @"confirmed");
            NSArray *exit = [guard exhaustedExitExclusionsForCandidates:@[]];
            NSCAssert(exit && ![exit containsObject:back], @"one back");
            [guard recordAction:back executed:YES reason:@""];
            observe(guard, @"detail", @[]);
            NSCAssert(guard.hasObservedParent, @"unchanged snapshot cannot confirm return");
            observe(guard, @"list", rows);
            NSCAssert([[guard exclusionsForCandidates:rows] containsObject:click(row)], @"returned entry deferred");
            [guard confirmExhaustion:NO atTime:3];
        }
        NSCAssert(![guard hasForwardActionForCandidates:rows], @"list exhausted");
        NSArray *exit = [guard exhaustedExitExclusionsForCandidates:rows];
        NSCAssert(exit && ![exit containsObject:back], @"ascend again");
        [guard recordAction:back executed:YES reason:@""];
        observe(guard, @"root", root);
        NSCAssert(![guard hasForwardActionForCandidates:root], @"root exhausted");
        NSArray *tabs = [guard exhaustedExitExclusionsForCandidates:root];
        NSCAssert([tabs containsObject:back] && [tabs containsObject:click(list)] &&
                  ![tabs containsObject:click(two)], @"rotate at root");
        FBExplorationGuard *region = [FBExplorationGuard new];
        NSDictionary *home = @{@"pageKey":@"home", @"activityKey":@"home", @"candidates":root};
        [region observePage:home inputVisible:NO];
        [region regionExclusionsForPage:home atTime:0];
        [region recordAction:click(two) executed:YES reason:@""];
        [region observePage:home inputVisible:NO];
        [region regionExclusionsForPage:home atTime:1];
        NSCAssert([region.navigationOutcome isEqual:@"unconfirmed"], @"tap alone is not arrival");
        [region recordAction:click(two) executed:YES reason:@""];
        one[@"navigationSelected"] = @NO;
        two[@"navigationSelected"] = @YES;
        [region observePage:home inputVisible:NO];
        [region regionExclusionsForPage:home atTime:2];
        NSCAssert([region.navigationOutcome isEqual:@"arrived"] &&
            [[region forwardSelectionExclusionsForCandidates:root] containsObject:click(one)], @"stay after rotation");
        NSDictionary *deep = @{@"pageKey":@"deep",@"activityKey":@"deep",@"candidates":@[first]};
        [region observePage:deep inputVisible:NO];
        [region regionExclusionsForPage:deep atTime:80];
        [region regionExclusionsForPage:deep atTime:101];
        NSCAssert([region regionalExitBackoffAtTime:102],@"failed exit must not resume arbitrary forward actions during backoff");
        NSCAssert(![region regionalRecoveryRequiredAtTime:102],@"one failure cannot request relaunch");
        NSCAssert(![region regionalExitBackoffAtTime:104],@"retry the exit after a short bounded settle");
        [region observePage:deep inputVisible:NO];
        NSCAssert([region regionExclusionsForPage:deep atTime:116], @"failed regional exit must retry within 15 seconds instead of restarting full budget");
        [region observePage:deep inputVisible:NO];
        [region regionExclusionsForPage:deep atTime:137];
        NSCAssert([region regionalRecoveryRequiredAtTime:137],@"two verified failed exit windows beyond budget request bounded recovery");
        FBExplorationGuard *nativeExit = [FBExplorationGuard new];
        NSMutableDictionary *arrow = [button(@"Back",140) mutableCopy];
        arrow[@"recognition"] = @"inferred_header_back";
        NSDictionary *nativeDeep = @{@"pageKey":@"native-deep",@"activityKey":@"native-deep",@"candidates":@[arrow,first]};
        [nativeExit observePage:home inputVisible:NO];
        [nativeExit regionExclusionsForPage:home atTime:0];
        [nativeExit observePage:nativeDeep inputVisible:NO];
        NSArray *nativeMask = [nativeExit regionExclusionsForPage:nativeDeep atTime:76];
        NSCAssert(nativeMask && [nativeMask containsObject:back] && ![nativeMask containsObject:click(arrow)], @"verified native return precedes edge gesture");
        [nativeExit recordAction:click(arrow) executed:YES reason:@""];
        [nativeExit observePage:nativeDeep inputVisible:NO];
        NSArray *alternateMask = [nativeExit regionExclusionsForPage:nativeDeep atTime:77];
        NSCAssert(alternateMask && ![alternateMask containsObject:back] && [alternateMask containsObject:click(arrow)], @"failed native return may attempt edge gesture once");
        NSMutableDictionary *qualified=[button(@"Close editor",87) mutableCopy];
        qualified[@"recognition"]=@"native_role";
        qualified[@"navigationHeaderDismiss"]=@YES;
        NSDictionary *editor=@{@"pageKey":@"editor",@"activityKey":@"editor",@"candidates":@[qualified,first]};
        FBExplorationGuard *editorExit=[FBExplorationGuard new];
        [editorExit observePage:home inputVisible:NO];
        [editorExit regionExclusionsForPage:home atTime:0];
        [editorExit observePage:editor inputVisible:NO];
        NSArray *editorMask=[editorExit regionExclusionsForPage:editor atTime:76];
        NSCAssert(editorMask && [editorMask containsObject:back] && ![editorMask containsObject:click(qualified)] && [editorMask containsObject:click(first)], @"prefer title-qualified native header over ineffective edge gesture");
        NSMutableDictionary *sheetDismiss=[button(@"Close selection",102) mutableCopy];
        sheetDismiss[@"recognition"]=@"native_role"; sheetDismiss[@"navigationSheetDismiss"]=@YES;
        NSDictionary *sheetPage=@{@"pageKey":@"sheet",@"activityKey":@"sheet",@"candidates":@[sheetDismiss,arrow,first,one,two]};
        FBExplorationGuard *sheetExit=[FBExplorationGuard new];
        [sheetExit observePage:home inputVisible:NO]; [sheetExit regionExclusionsForPage:home atTime:0];
        [sheetExit observePage:sheetPage inputVisible:NO];
        NSArray *sheetMask=[sheetExit regionExclusionsForPage:sheetPage atTime:76];
        NSCAssert(sheetMask && [sheetMask containsObject:back] && ![sheetMask containsObject:click(sheetDismiss)] &&
            [sheetMask containsObject:click(arrow)] && [sheetMask containsObject:click(one)], @"verified sheet close must precede obscured parent navigation");
        FBExplorationGuard *stall=[FBExplorationGuard new];
        [stall observePage:home inputVisible:NO]; [stall regionExclusionsForPage:home atTime:0];
        NSArray *staleRows=@[button(@"A",120),button(@"B",140),button(@"C",160),button(@"D",180)];
        NSDictionary *stalePage=@{@"pageKey":@"stalled",@"activityKey":@"stalled",@"candidates":staleRows};
        [stall observePage:stalePage inputVisible:NO]; [stall regionExclusionsForPage:stalePage atTime:1];
        for(NSUInteger i=0;i<staleRows.count;i++) {
            [stall recordAction:click(staleRows[i]) executed:YES reason:@""];
            [stall observePage:stalePage inputVisible:NO];
            NSArray *mask=[stall regionExclusionsForPage:stalePage atTime:3+2*i];
            if(i<3) NSCAssert(!mask,@"a few unchanged actions must not terminate a fresh region");
            else NSCAssert(mask && [stall.regionDecision isEqual:@"cycle"],@"four confirmed no-change actions trigger early regional exit");
        }
        FBExplorationGuard *nativeFirst=[FBExplorationGuard new];
        NSMutableDictionary *native=[button(@"Native entry",220) mutableCopy], *inferred=[button(@"Uncertain entry",250) mutableCopy];
        native[@"recognition"]=@"native_role"; native[@"role"]=@"button";
        inferred[@"recognition"]=@"inferred_label"; inferred[@"role"]=@"staticText";
        NSArray *mixed=@[native,inferred];
        observe(nativeFirst,@"mixed",mixed);
        NSCAssert(![[nativeFirst forwardSelectionExclusionsForCandidates:mixed] containsObject:click(inferred)],@"baseline selection remains unchanged");
        nativeFirst.nativePriorityEnabled=YES;
        NSArray *nativeFirstMask=[nativeFirst forwardSelectionExclusionsForCandidates:mixed];
        NSCAssert(![nativeFirstMask containsObject:click(native)] && [nativeFirstMask containsObject:click(inferred)],@"untried native control gets priority over uncertain label");
        [nativeFirst recordAction:click(native) executed:YES reason:@""]; observe(nativeFirst,@"mixed",mixed);
        NSCAssert(![[nativeFirst forwardSelectionExclusionsForCandidates:mixed] containsObject:click(inferred)],@"inferred entry is released after native trial, never permanently blocked");
        FBExplorationGuard *interruptedStall=[FBExplorationGuard new];
        [interruptedStall observePage:home inputVisible:NO]; [interruptedStall regionExclusionsForPage:home atTime:0];
        [interruptedStall observePage:stalePage inputVisible:NO]; [interruptedStall regionExclusionsForPage:stalePage atTime:1];
        for(NSUInteger i=0;i<staleRows.count;i++) {
            if(i==2) [interruptedStall recordAction:click(staleRows[i]) executed:NO reason:@"no_hittable_target"];
            [interruptedStall recordAction:click(staleRows[i]) executed:YES reason:@""];
            [interruptedStall observePage:stalePage inputVisible:NO];
            NSCAssert(![interruptedStall regionExclusionsForPage:stalePage atTime:3+2*i],@"rejected action splits verified no-change streak");
        }
        FBExplorationGuard *keyboardExit = [FBExplorationGuard new];
        [keyboardExit observePage:home inputVisible:NO];
        [keyboardExit regionExclusionsForPage:home atTime:0];
        [keyboardExit observePage:nativeDeep inputVisible:YES];
        NSCAssert(![keyboardExit keyboardExitExclusionsForPage:nativeDeep atTime:20], @"keyboard must not interrupt fresh exploration");
        [keyboardExit observePage:deep inputVisible:NO];
        [keyboardExit regionExclusionsForPage:deep atTime:40];
        [keyboardExit observePage:nativeDeep inputVisible:YES];
        // An open keyboard can make a single stale-target lookup take several seconds.
        // Reserve an earlier exit window before the 90-second regional deadline.
        NSArray *keyboardMask=[keyboardExit keyboardExitExclusionsForPage:nativeDeep atTime:45];
        NSCAssert(keyboardMask && [keyboardMask containsObject:back] && ![keyboardMask containsObject:click(arrow)] && [keyboardMask containsObject:click(first)], @"expired region can use verified return with keyboard visible");
        NSCAssert(![keyboardExit keyboardExitExclusionsForPage:nativeDeep atTime:46], @"same keyboard page must not be repeatedly forced");
        FBExplorationGuard *fork = [FBExplorationGuard new];
        NSMutableDictionary *same = [first mutableCopy];
        same[@"bounds"] = second[@"bounds"];
        same[@"nativePath"] = @[@2];
        NSDictionary *branch = @{@"pageKey":@"fork", @"activityKey":@"fork", @"candidates":@[first,same]};
        [fork observePage:branch inputVisible:NO];
        [fork regionExclusionsForPage:branch atTime:0];
        [fork recordAction:click(first) executed:YES reason:@""];
        observe(fork, @"middle", @[list]);
        [fork recordAction:click(list) executed:YES reason:@""];
        NSDictionary *leaf = @{@"pageKey":@"leaf", @"activityKey":@"leaf", @"candidates":@[]};
        [fork observePage:leaf inputVisible:NO];
        NSCAssert([fork regionExclusionsForPage:leaf atTime:76], @"leave non-tab branch");
        [fork recordAction:back executed:YES reason:@""];
        [fork observePage:branch inputVisible:NO];
        [fork regionExclusionsForPage:branch atTime:77];
        NSArray *blocked = [fork exclusionsForCandidates:branch[@"candidates"]];
        NSCAssert(!fork.hasObservedParent && [blocked containsObject:click(first)] &&
                  ![blocked containsObject:click(same)], @"cross-level cooldown distinguishes siblings");
        NSLog(@"layered backtracking tests passed");
    }
    return 0;
}

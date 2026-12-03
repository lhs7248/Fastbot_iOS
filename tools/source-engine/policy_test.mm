#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
#import "FBExplorationGraph.h"
#import "FBExplorationGuard.h"
#import "FBReadOnlyPolicy.h"
#import "FBBusinessDepth.h"
#include "PortableEngine.h"
#include <iostream>
#include <cassert>
#include "ReuseModel_generated.h"
#include "json.hpp"
static NSDictionary *screen(NSString *name, double x=10) {
    return @{@"kind":@"other",@"type":@2,@"frame":@[@0,@0,@390,@844],@"children":@[
        @{@"kind":@"button",@"type":@9,@"identifier":name,@"label":name,@"frame":@[@(x),@20,@100,@40],@"enabled":@YES}]};
}
static NSDictionary *choose(fastbot_ios::PortableEngine &engine, FBExplorationGuard *guard, NSDictionary *page, BOOL back=YES) {
    NSMutableArray *excluded=[[guard exclusionsForCandidates:page[@"candidates"]] mutableCopy];
    if (!back) [excluded addObject:@{@"act":@"BACK"}];
    auto action=engine.next([page[@"xml"] UTF8String],[page[@"pageKey"] UTF8String],
        [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:excluded options:0 error:nil] encoding:NSUTF8StringEncoding].UTF8String);
    NSDictionary *result=[NSJSONSerialization JSONObjectWithData:[[NSString stringWithUTF8String:action.c_str()] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    for (NSDictionary *blocked in excluded) {
        if ([blocked[@"act"] isEqual:result[@"act"]])
            assert(![result[@"act"] isEqual:@"BACK"] && ![blocked[@"pos"] isEqual:result[@"pos"]]);
    }
    return result;
}
static void testNavigationTabs(const char *directory) {
    NSDictionary *(^pageFor)(NSString *, int) = ^NSDictionary *(NSString *selected, int rowY) {
        NSArray *labels = @[@"Inbox", @"Library", @"Profile"];
        NSMutableArray *tabs = [NSMutableArray array];
        for (NSUInteger i = 0; i < labels.count; ++i) {
            [tabs addObject:@{@"kind":@"button", @"label":labels[i], @"selected":@([labels[i] isEqual:selected]),
                              @"frame":@[@(i * 130), @762, @125, @48]}];
        }
        NSDictionary *bar = @{@"kind":@"other", @"label":@"Navigation", @"frame":@[@0,@761,@390,@83], @"children":tabs};
        NSDictionary *row = @{@"kind":@"button", @"label":@"Open row", @"frame":@[@10,@(rowY),@200,@48]};
        return [FBTreeAdapter pageFromSnapshot:@{@"kind":@"application", @"frame":@[@0,@0,@390,@844],
                                                 @"children":@[row,bar]} bundleID:@"test.navigation"];
    };
    NSDictionary *page = pageFor(@"Inbox", 100);
    NSArray *candidates = page[@"candidates"];
    NSPredicate *bar = [NSPredicate predicateWithFormat:@"label == %@", @"Navigation"];
    assert([candidates filteredArrayUsingPredicate:bar].count == 0);
    NSArray *tabs = [candidates filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"navigationTabID != nil"]];
    assert(tabs.count == 3);
    assert([[NSSet setWithArray:[tabs valueForKey:@"navigationTabID"]] count] == 3);

    FBExplorationGuard *guard = [FBExplorationGuard new];
    [guard observePage:page inputVisible:NO];
    assert(![guard navigationExclusionsForCandidates:candidates]);
    for (int i = 0; i < 12; ++i) {
        [guard recordAction:@{@"act":@"BACK"} executed:YES reason:@""];
        page = pageFor(@"Inbox", 100 + i * 2);
        [guard observePage:page inputVisible:NO];
    }
    candidates = page[@"candidates"];
    NSArray *exclusions = [guard navigationExclusionsForCandidates:candidates];
    assert([exclusions containsObject:@{@"act":@"BACK"}]);
    fastbot_ios::PortableEngine engine(directory, "test.navigation", 42);
    NSString *json = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:exclusions options:0 error:nil]
                                         encoding:NSUTF8StringEncoding];
    auto action = nlohmann::json::parse(engine.next([page[@"xml"] UTF8String], [page[@"activityKey"] UTF8String], json.UTF8String));
    assert(action.at("act") == "CLICK");
    int left = action.at("pos").at(0);
    assert(left == 130 || left == 260);
    // Returning to the same region should favor its remaining unvisited tab.
    [guard observePage:pageFor(@"Library", 100) inputVisible:NO];
    [guard observePage:pageFor(@"Inbox", 100) inputVisible:NO];
    for (int i = 0; i < 12; ++i) [guard recordAction:@{@"act":@"BACK"} executed:YES reason:@""];
    exclusions = [guard navigationExclusionsForCandidates:candidates];
    assert(([exclusions containsObject:@{@"act":@"CLICK", @"pos":@[@130,@762,@255,@810]}]));
    assert((![exclusions containsObject:@{@"act":@"CLICK", @"pos":@[@260,@762,@385,@810]}]));
}
static NSArray *sequence(NSString *directory, BOOL shadow) {
    [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    fastbot_ios::PortableEngine engine(directory.UTF8String, "test.passive", 42);
    FBExplorationGuard *guard = [FBExplorationGuard new];
    FBExplorationGraph *graph = shadow ? [[FBExplorationGraph alloc] initWithPolicy:@"shadow" history:nil] : nil;
    NSMutableArray *actions = [NSMutableArray array];
    for (int i = 0; i < 12; ++i) {
        NSDictionary *page = [FBTreeAdapter pageFromSnapshot:screen(i%2 ? @"Next" : @"Start") bundleID:@"test.passive"];
        [guard observePage:page inputVisible:NO];
        NSArray *blocks = [guard exclusionsForCandidates:page[@"candidates"]];
        [graph observe:page blocked:blocks time:i];
        assert(![graph maskForPlanWithAllowedExclusions:blocks]);
        NSDictionary *action = choose(engine,guard,page);
        [actions addObject:@[action[@"act"],action[@"pos"] ?: @[]]];
        [graph record:action executed:YES reason:@"" time:i planned:NO];
        [guard recordAction:action executed:YES reason:@""];
        engine.recordExecutionResult(true);
    }
    return actions;
}
int main(int argc,char **argv) { @autoreleasepool {
    assert(argc==2 || argc==3);
    NSString *dir = [NSString stringWithUTF8String:argv[1]];
    NSArray *baseline = sequence([dir stringByAppendingPathComponent:@"base"],NO);
    assert([baseline isEqual:sequence([dir stringByAppendingPathComponent:@"shadow"],YES)]);
    fastbot_ios::PortableEngine engine(argv[1],"test.policy",42);
    // The unchanged native model receives only policy-reviewed semantic actions.
    FBReadOnlyPolicy *readonly=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"Browse\"]"}];
    NSDictionary *reviewed=screen(@"Browse");
    NSMutableDictionary *mixed=[reviewed mutableCopy];
    NSMutableArray *mixedChildren=[reviewed[@"children"] mutableCopy];
    for (NSString *kind in @[@"switch",@"textField",@"secureTextField",@"other"]) {
        NSMutableDictionary *unsafe=[reviewed[@"children"][0] mutableCopy];unsafe[@"kind"]=kind;[mixedChildren addObject:unsafe];
    }
    NSMutableDictionary *submit=[reviewed[@"children"][0] mutableCopy];submit[@"label"]=@"Submit";[mixedChildren addObject:submit];
    mixed[@"children"]=mixedChildren;
    NSDictionary *readonlyPage=[FBTreeAdapter pageFromSnapshot:[readonly projectSnapshot:mixed] bundleID:@"test.policy"];
    assert([readonlyPage[@"candidates"] count]==1);
    FBExplorationGuard *readonlyGuard=[FBExplorationGuard new];[readonlyGuard observeSnapshot:mixed];
    NSDictionary *readonlyAction=choose(engine,readonlyGuard,readonlyPage,NO);
    assert([readonlyAction[@"act"] isEqual:@"CLICK"]);
    NSDictionary *readonlyTarget=[FBTreeAdapter targetForAction:readonlyAction candidates:readonlyPage[@"candidates"]];
    assert([readonly allowsAction:readonlyAction target:readonlyTarget inSnapshot:mixed]);
    NSMutableDictionary *changedReviewed=[mixed mutableCopy];changedReviewed[@"label"]=@"Submit order";
    assert(![readonly allowsAction:readonlyAction target:readonlyTarget inSnapshot:changedReviewed]);
    FBReadOnlyPolicy *deny=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{}];
    NSDictionary *denyPage=[FBTreeAdapter pageFromSnapshot:[deny projectSnapshot:reviewed] bundleID:@"test.policy"];
    NSDictionary *denyAction=choose(engine,[FBExplorationGuard new],denyPage,NO);
    assert([denyAction[@"act"] isEqual:@"NOP"]);
    engine.reset();
    // The business observer consumes only a genuinely model-selected, policy-allowed click.
    NSDictionary *businessProfile=@{@"version":@1,@"min_business_pages":@1,@"min_distinct_details":@1,@"require_catalogue":@NO,@"pages":@[
        @{@"id":@"catalogue",@"kind":@"business",@"header":@"Catalogue",@"scope_identifier":@"scene",@"required_labels":@[@"Reviewed"]},
        @{@"id":@"detail",@"kind":@"detail",@"header":@"Detail",@"scope_identifier":@"scene",@"required_labels":@[@"Reviewed"],@"record":@{@"label_prefix":@"SKU:",@"identifier":@"code"}}
    ]};
    NSDictionary *(^businessTree)(NSString *,BOOL)=^NSDictionary *(NSString *header,BOOL clickable){
        return @{@"kind":@"other",@"identifier":@"scene",@"visible":@YES,@"frame":@[@0,@0,@390,@844],@"children":@[
            @{@"kind":@"staticText",@"label":header,@"visible":@YES,@"frame":@[@100,@10,@100,@30]},
            @{@"kind":@"staticText",@"label":@"Reviewed",@"visible":@YES,@"frame":@[@100,@50,@100,@30]},
            @{@"kind":clickable?@"button":@"staticText",@"type":clickable?@9:@48,@"label":@"SKU:A",@"identifier":@"code",@"nativePath":@[@2],@"enabled":@YES,@"visible":@YES,@"frame":@[@100,@100,@100,@40]}
        ]};
    };
    FBReadOnlyPolicy *businessPolicy=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"SKU:A\"]"}];
    FBBusinessDepth *business=[[FBBusinessDepth alloc] initWithProfile:businessProfile startTime:0 deadline:60];assert(business.valid);
    NSDictionary *businessRaw=businessTree(@"Catalogue",YES);[business observeSnapshot:businessRaw foreground:YES atTime:1];
    NSDictionary *businessPage=[FBTreeAdapter pageFromSnapshot:[businessPolicy projectSnapshot:businessRaw] bundleID:@"test.policy"];
    FBExplorationGuard *businessGuard=[FBExplorationGuard new];[businessGuard observeSnapshot:businessRaw];
    NSDictionary *businessAction=choose(engine,businessGuard,businessPage,NO);assert([businessAction[@"act"] isEqual:@"CLICK"]);
    NSDictionary *businessTarget=[FBTreeAdapter targetForAction:businessAction candidates:businessPage[@"candidates"]];
    BOOL businessAllowed=[businessPolicy allowsAction:businessAction target:businessTarget inSnapshot:businessRaw];assert(businessAllowed);
    [business recordAction:businessAction target:businessTarget allowed:businessAllowed executed:YES atTime:2];
    [business observeSnapshot:businessTree(@"Detail",NO) foreground:YES atTime:3];
    assert([[business qualityAtTime:3 finalSnapshotAvailable:YES][@"passed"] boolValue]);
    assert([[business qualityAtTime:3 finalSnapshotAvailable:YES][@"verified_detail_arrivals"] integerValue]==1);
    NSDictionary *unreviewed=[FBTreeAdapter pageFromSnapshot:[deny projectSnapshot:businessRaw] bundleID:@"test.policy"];
    assert([unreviewed[@"candidates"] count]==0); // observational prefix never authorizes SKU clicks
    engine.reset();
    // Adapter -> guard axis exclusions -> real C++ selection -> adapter target validation.
    NSDictionary *tabs=@{@"kind":@"other",@"type":@2,@"frame":@[@0,@0,@390,@844],@"children":@[
        @{@"kind":@"scrollView",@"type":@46,@"frame":@[@0,@98,@390,@40],@"enabled":@YES}]};
    FBExplorationGuard *axes=[FBExplorationGuard new];[axes observeSnapshot:tabs];
    NSDictionary *tabPage=[FBTreeAdapter pageFromSnapshot:tabs bundleID:@"test.policy"];
    NSUInteger gestures=0;BOOL exhausted=NO;
    for(int i=0;i<10;i++) {
        NSDictionary *action=choose(engine,axes,tabPage,NO);
        if ([action[@"act"] isEqual:@"NOP"]) { assert([action[@"reason"] isEqual:@"no_available_action"]); exhausted=YES;break; }
        assert(([@[@"SCROLL_LEFT_RIGHT",@"SCROLL_RIGHT_LEFT"] containsObject:action[@"act"]]));
        assert([FBTreeAdapter targetForAction:action candidates:tabPage[@"candidates"]]);
        [axes recordAction:action executed:YES reason:@""];[axes observeSnapshot:tabs];gestures++;
    }
    assert(exhausted && gestures==4); // two no-effects per allowed direction; no endless scrolling
    engine.reset();
    // Finite A/B cycle, including BACK: one reopening after discovery, then exhaust.
    FBExplorationGuard *cycles=[FBExplorationGuard new];
    NSUInteger sent=0,passes=0;BOOL atA=YES;exhausted=NO;
    for(int i=0;i<50;i++) {
        NSDictionary *tree=screen(atA?@"A":@"B");[cycles observeSnapshot:tree];
        NSDictionary *page=[FBTreeAdapter pageFromSnapshot:tree bundleID:@"test.policy"];
        NSDictionary *action=choose(engine,cycles,page);
        if ([action[@"act"] isEqual:@"NOP"]) {
            assert([action[@"reason"] isEqual:@"no_available_action"]);
            if ([cycles beginNextPassForCandidates:page[@"candidates"] canGoBack:YES]) {passes++;continue;}
            exhausted=YES;break;
        }
        assert([action[@"act"] isEqual:@"BACK"] || [FBTreeAdapter targetForAction:action candidates:page[@"candidates"]]);
        [cycles recordAction:action executed:YES reason:@""];atA=!atA;
        [cycles observeSnapshot:screen(atA?@"A":@"B")];sent++;
    }
    assert(exhausted && passes==1 && sent<=16);
    engine.reset();
    // Same coarse tree fingerprint; a fresh rounded target must invalidate old exhaustion.
    FBExplorationGuard *fresh=[FBExplorationGuard new];
    NSDictionary *oldTree=screen(@"stable",.1);[fresh observeSnapshot:oldTree];
    NSString *fp=fresh.fingerprint;
    NSDictionary *oldPage=[FBTreeAdapter pageFromSnapshot:oldTree bundleID:@"test.policy"];
    NSDictionary *oldAction=choose(engine,fresh,oldPage,NO);
    [fresh recordAction:oldAction executed:NO reason:@"structural_rejection"];
    assert([choose(engine,fresh,oldPage,NO)[@"act"] isEqual:@"NOP"]);
    NSString *oldContext=[fresh exhaustionContextForCandidates:oldPage[@"candidates"] canGoBack:NO];
    NSDictionary *newTree=screen(@"stable",.9);[fresh observeSnapshot:newTree];assert([fp isEqual:fresh.fingerprint]);
    NSDictionary *newPage=[FBTreeAdapter pageFromSnapshot:newTree bundleID:@"test.policy"];
    assert(![oldContext isEqual:[fresh exhaustionContextForCandidates:newPage[@"candidates"] canGoBack:NO]]);
    NSDictionary *newAction=choose(engine,fresh,newPage,NO);
    assert([newAction[@"act"] isEqual:@"CLICK"] && [newAction[@"pos"][0] intValue]==1);
    assert([FBTreeAdapter targetForAction:newAction candidates:newPage[@"candidates"]]);
    engine.reset();
    // Native numeric labels change meaning even though the core abstracts digits.
    FBExplorationGuard *numbers=[FBExplorationGuard new];
    NSMutableDictionary *n1=[screen(@"number") mutableCopy];
    NSMutableDictionary *b1=[n1[@"children"][0] mutableCopy];b1[@"label"]=@"1001";n1[@"children"]=@[b1];
    [numbers observeSnapshot:n1];NSString *numberFP=numbers.fingerprint;
    NSDictionary *np1=[FBTreeAdapter pageFromSnapshot:n1 bundleID:@"test.policy"];
    NSDictionary *numberAction=choose(engine,numbers,np1,NO);
    [numbers recordAction:numberAction executed:NO reason:@"invalid_target"];
    assert([choose(engine,numbers,np1,NO)[@"act"] isEqual:@"NOP"]);
    NSMutableDictionary *n2=[n1 mutableCopy];NSMutableDictionary *b2=[b1 mutableCopy];b2[@"label"]=@"1002";n2[@"children"]=@[b2];
    [numbers observeSnapshot:n2];assert(![numberFP isEqual:numbers.fingerprint]);
    NSDictionary *np2=[FBTreeAdapter pageFromSnapshot:n2 bundleID:@"test.policy"];
    assert([choose(engine,numbers,np2,NO)[@"act"] isEqual:@"CLICK"]);
    engine.reset();
    // Coincident controls keep their identities; a hidden first peer must not hide an exit.
    NSMutableDictionary *overlap=[screen(@"background") mutableCopy];
    NSDictionary *front=screen(@"foreground")[@"children"][0];
    overlap[@"children"]=@[overlap[@"children"][0],front];
    FBExplorationGuard *overlay=[FBExplorationGuard new];[overlay observeSnapshot:overlap];
    NSDictionary *op=[FBTreeAdapter pageFromSnapshot:overlap bundleID:@"test.policy"];
    for(int i=0;i<2;i++) {
        NSDictionary *oa=choose(engine,overlay,op,NO);
        assert([oa[@"act"] isEqual:@"CLICK"]);
        NSDictionary *group=[FBTreeAdapter targetForAction:oa candidates:op[@"candidates"]];
        assert([group[@"alternatives"] count]==2);
        NSDictionary *resolved=[FBTreeAdapter uniqueLiveTargetForCandidates:group[@"alternatives"] lookup:^NSDictionary *(NSDictionary *candidate){
            return [candidate[@"identifier"] isEqual:@"foreground"] ? @{@"complete":@YES,@"element":@"front"} : @{@"complete":@YES};
        }];
        assert([resolved[@"candidate"][@"identifier"] isEqual:@"foreground"]);
        [overlay recordAction:oa executed:YES reason:@""];[overlay observeSnapshot:overlap];
    }
    assert([choose(engine,overlay,op,NO)[@"act"] isEqual:@"NOP"]); // one physical operation budget, not one budget per peer
    engine.reset();
    // Adjacent rounded regions must both remain selectable, then exhaust finitely.
    NSMutableDictionary *nearby=[screen(@"left",10.1) mutableCopy];
    nearby[@"children"]=@[nearby[@"children"][0],screen(@"right",11.1)[@"children"][0]];
    NSDictionary *nearPage=[FBTreeAdapter pageFromSnapshot:nearby bundleID:@"test.policy"];
    FBExplorationGuard *nearGuard=[FBExplorationGuard new];[nearGuard observeSnapshot:nearby];
    NSMutableSet *visited=[NSMutableSet set];NSUInteger nearSent=0;BOOL nearExhausted=NO;
    for(int i=0;i<8;i++) {
        NSDictionary *na=choose(engine,nearGuard,nearPage,NO);
        if ([na[@"act"] isEqual:@"NOP"]) {nearExhausted=YES;break;}
        assert([na[@"act"] isEqual:@"CLICK"]);
        NSDictionary *nt=[FBTreeAdapter targetForAction:na candidates:nearPage[@"candidates"]];
        assert(nt && !nt[@"alternatives"]);
        assert([na[@"pos"][0] intValue]==([nt[@"identifier"] isEqual:@"left"]?10:11));
        [visited addObject:nt[@"identifier"]];
        [nearGuard recordAction:na executed:YES reason:@""];[nearGuard observeSnapshot:nearby];nearSent++;
    }
    assert(visited.count==2 && nearSent==4 && nearExhausted);
    assert(![nearGuard hasAvailableActionForCandidates:nearPage[@"candidates"] canGoBack:NO]);
    assert([nearGuard beginNextPassForCandidates:nearPage[@"candidates"] canGoBack:NO]==0);
    engine.reset();
    // Replay a dense inaccessible page; filtering more than 15 candidates must
    // reach BACK, rather than ending before the remaining exit is considered.
    NSMutableArray *denseChildren=[NSMutableArray array];
    for(int i=0;i<40;i++) [denseChildren addObject:screen([NSString stringWithFormat:@"row-%d",i],i%10*30)[@"children"][0]];
    NSDictionary *denseTree=@{@"kind":@"other",@"type":@2,@"frame":@[@0,@0,@390,@844],@"children":denseChildren};
    if (argc==3) {
        NSDictionary *checkpoint=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]] options:0 error:nil];
        denseTree=checkpoint[@"snapshot"];assert(denseTree);
    }
    FBExplorationGuard *denseGuard=[FBExplorationGuard new];[denseGuard observeSnapshot:denseTree];
    NSDictionary *densePage=[FBTreeAdapter pageFromSnapshot:denseTree bundleID:@"test.policy"];
    NSUInteger attempts=0;BOOL filtered=NO;
    for(int i=0;i<2000;i++) {
        NSDictionary *da=choose(engine,denseGuard,densePage,NO);
        if ([da[@"act"] isEqual:@"NOP"]) {filtered=YES;break;}
        assert([FBTreeAdapter targetForAction:da candidates:densePage[@"candidates"]]);
        [denseGuard recordAction:da executed:NO reason:@"target_stale_or_not_hittable"];
        assert(denseGuard.stalledRejectionCount<15);attempts++;
    }
    assert(filtered && attempts>15);
    assert([denseGuard hasAvailableActionForCandidates:densePage[@"candidates"] canGoBack:YES]);
    NSDictionary *exit=choose(engine,denseGuard,densePage,YES);assert([exit[@"act"] isEqual:@"BACK"]);
    [denseGuard recordAction:exit executed:YES reason:@""];
    assert(denseGuard.stalledRejectionCount==0);
    std::cout << "dense page candidates=" << [densePage[@"candidates"] count] << " rejected attempts=" << attempts << " remaining exit=BACK\n";
    engine.reset();
    NSDictionary *feedbackPage = [FBTreeAdapter pageFromSnapshot:screen(@"Feedback") bundleID:@"test.policy"];
    auto select = [&](fastbot_ios::PortableEngine &reuse, const char *page, const char *excluded) {
        return nlohmann::json::parse(reuse.next([feedbackPage[@"xml"] UTF8String], page, excluded)).at("act");
    };
    const char *clickOnly = R"([{"act":"BACK"}])";
    const char *none = R"([{"act":"BACK"},{"act":"CLICK","pos":[10,20,110,60]}])";
    assert(select(engine, "A", clickOnly) == "CLICK");
    engine.recordExecutionResult(false);
    assert(select(engine, "B", clickOnly) == "CLICK");
    engine.close();
    NSString *modelPath = [@(argv[1]) stringByAppendingPathComponent:@"reuse.fbm"];
    NSData *saved = [NSData dataWithContentsOfFile:modelPath];
    assert(saved.length && fastbotx::GetReuseModel(saved.bytes)->model()->size() == 0);

    fastbot_ios::PortableEngine confirmed(argv[1], "test.feedback", 42);
    assert(select(confirmed, "A", clickOnly) == "CLICK");
    confirmed.recordExecutionResult(true);
    confirmed.recordExecutionResult(false); // Duplicate feedback has no pending selection.
    assert(select(confirmed, "A", none) == "NOP");
    confirmed.recordExecutionResult(false); // NOP must preserve the previously executed action.
    assert(select(confirmed, "B", clickOnly) == "CLICK");
    confirmed.recordExecutionResult(false);
    assert(select(confirmed, "C", clickOnly) == "CLICK");
    confirmed.close();
    NSData *retained = [NSData dataWithContentsOfFile:modelPath];
    assert(retained.length);
    auto entries = fastbotx::GetReuseModel(retained.bytes)->model();
    assert(entries->size() == 1);
    auto targets = entries->Get(0)->targets();
    assert(targets->size() == 1 && targets->Get(0)->activity()->str() == "B");
    testNavigationTabs(argv[1]);
    std::cout << "adapter/guard/portable-engine policy integration tests passed\n";
}return 0;}

#import <Foundation/Foundation.h>
#import "FBBusinessDepth.h"
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
static int checks=0;
static void check(BOOL value, NSString *why) { checks++; if (!value) { NSLog(@"FAIL: %@",why); exit(1); } }
static NSDictionary *node(NSString *label, NSString *identifier, NSArray *children) { return @{@"label":label,@"identifier":identifier,@"kind":@"staticText",@"enabled":@YES,@"visible":@YES,@"frame":@[@0,@0,@300,@40],@"children":children}; }
static NSDictionary *snapshot(NSString *header, NSString *record) { return node(@"",@"root",@[node(@"",@"scene",@[node(header,@"",@[]),node(@"Reviewed",@"",@[]),node(record,@"code",@[])])]); }
static NSDictionary *profile(void) { return @{@"version":@1,@"min_business_pages":@3,@"min_distinct_details":@2,@"require_catalogue":@YES,@"pages":@[
 @{@"id":@"home",@"kind":@"business",@"scope_identifier":@"scene",@"header":@"Home",@"required_labels":@[@"Reviewed"]},
 @{@"id":@"inventory",@"kind":@"business",@"scope_identifier":@"scene",@"header":@"Inventory",@"required_labels":@[@"Reviewed"]},
 @{@"id":@"supplier",@"kind":@"business",@"scope_identifier":@"scene",@"header":@"Supplier",@"required_labels":@[@"Reviewed"]},
 @{@"id":@"catalogue",@"kind":@"catalogue",@"scope_identifier":@"scene",@"header":@"Catalogue",@"required_labels":@[@"Reviewed"],@"entry_labels":@[@"Catalogue"]},
 @{@"id":@"detail",@"kind":@"detail",@"scope_identifier":@"scene",@"header":@"Detail",@"required_labels":@[@"Reviewed"],@"record":@{@"label_prefix":@"SKU:",@"identifier":@"code"}}
 ]}; }
static FBBusinessDepth *depth(void) { return [[FBBusinessDepth alloc] initWithProfile:profile() startTime:0 deadline:1000]; }
static void click(FBBusinessDepth *d, NSString *label, double time, BOOL allowed, BOOL executed) { [d recordAction:@{@"act":@"CLICK"} target:@{@"label":label} allowed:allowed executed:executed atTime:time]; }
static NSDictionary *q(FBBusinessDepth *d,double time,BOOL final) { return [d qualityAtTime:time finalSnapshotAvailable:final]; }
int main(void) { @autoreleasepool {
 FBBusinessDepth *d=depth(); check(d.valid && d.configured,@"valid profile opt in");
 [d observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];click(d,@"Inventory",2,YES,YES);
 [d observeSnapshot:snapshot(@"Inventory",@"") foreground:YES atTime:3];click(d,@"Supplier",4,YES,YES);
 [d observeSnapshot:snapshot(@"Supplier",@"") foreground:YES atTime:5];click(d,@"Catalogue",6,YES,YES);
 [d observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:7];click(d,@"SKU:A",8,YES,YES);
 [d observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:9];
 check([q(d,9,YES)[@"verified_detail_arrivals"] integerValue]==1,@"good native click paired");
 [d observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:10];click(d,@"SKU:B",11,YES,YES);
 [d observeSnapshot:snapshot(@"Detail",@"SKU:B") foreground:YES atTime:12];
 NSDictionary *good=q(d,12,YES);check([good[@"passed"] boolValue],@"three business pages two distinct details catalogue verified");
 check([good[@"business_pages"] integerValue]==3,@"only reviewed business kinds count toward business pages");
 check([good[@"distinct_detail_states"] integerValue]==2,@"record identity distinct");
 [d observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:13];click(d,@"SKU:A",14,YES,YES);[d observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:15];
 check([q(d,15,YES)[@"distinct_detail_states"] integerValue]==2,@"revisit not discovery");
 check([q(d,15,YES)[@"novelty_discoveries"] integerValue]==7,@"page and detail novelty identities only");
 for (NSString *scenario in @[@"wrong",@"stale",@"failed",@"unallowed",@"no_click",@"background",@"hidden",@"offscreen",@"duplicate",@"outside_scope"]) {
  FBBusinessDepth *bad=depth();[bad observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:1];
  if (![scenario isEqual:@"no_click"])click(bad,@"SKU:A",2,![scenario isEqual:@"unallowed"],![scenario isEqual:@"failed"]);
  NSMutableDictionary *raw=[snapshot(@"Detail",[scenario isEqual:@"wrong"]?@"SKU:B":@"SKU:A") mutableCopy];
  NSMutableDictionary *scope=[raw[@"children"][0] mutableCopy];NSMutableArray *children=[scope[@"children"] mutableCopy];
  if ([scenario isEqual:@"hidden"] || [scenario isEqual:@"offscreen"]) { NSMutableDictionary *code=[children[2] mutableCopy]; if ([scenario isEqual:@"hidden"]) code[@"visible"]=@NO;else code[@"frame"]=@[@0,@1000,@300,@40];children[2]=code; }
  if ([scenario isEqual:@"duplicate"]) [children addObject:node(@"Detail",@"",@[])];
  if ([scenario isEqual:@"outside_scope"]) { children[2]=node(@"",@"",@[]);raw[@"children"]=@[scope,node(@"SKU:A",@"code",@[])]; }
  scope[@"children"]=children;if (![scenario isEqual:@"outside_scope"])raw[@"children"]=@[scope];
  [bad observeSnapshot:raw foreground:![scenario isEqual:@"background"] atTime:[scenario isEqual:@"stale"]?62.01:3];
  check([q(bad,63,YES)[@"verified_detail_arrivals"] integerValue]==0,scenario);
 }
 FBBusinessDepth *clock=depth();[clock observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];
 check(![clock expiredAtTime:179],@"business clock remains below 180");
 [clock observeSnapshot:snapshot(@"Home",@"layout churn") foreground:YES atTime:179];check([clock expiredAtTime:180],@"recovery pass and text churn do not reset clock");
 [clock observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:180];check(![q(clock,180,YES)[@"passed"] boolValue],@"late novelty never revives expired gate");
 FBBusinessDepth *unknown=depth();check([unknown expiredAtTime:180],@"clock starts run before recognized page");
 FBBusinessDepth *boundary=[[FBBusinessDepth alloc] initWithProfile:profile() startTime:0 deadline:10];[boundary observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:1];click(boundary,@"SKU:A",2,YES,YES);[boundary observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:10];check([q(boundary,10,YES)[@"verified_detail_arrivals"] integerValue]==0,@"deadline arrival not counted");
 check(![q(d,16,NO)[@"passed"] boolValue],@"missing final snapshot fails closed");
 NSMutableArray *malformed=[NSMutableArray arrayWithArray:@[@{},@[],@{@"version":@1,@"pages":@[]},@{@"unknown":@1}]];
 for (NSString *key in @[@"min_business_pages",@"min_distinct_details",@"require_catalogue",@"version",@"pages"]) {NSMutableDictionary *bad=[profile() mutableCopy];bad[key]=@"bad";[malformed addObject:bad];}
 NSMutableDictionary *unknownKey=[profile() mutableCopy];unknownKey[@"regex"]=@".*";[malformed addObject:unknownKey];
 for (id bad in malformed)check(![[[FBBusinessDepth alloc] initWithProfile:bad startTime:0 deadline:1000] valid],@"malformed profile rejected");
 FBBusinessDepth *generic=[[FBBusinessDepth alloc] initWithProfile:nil startTime:0 deadline:1000];check(!generic.configured && [q(generic,1,YES)[@"status"] isEqual:@"not_configured"],@"generic never claims business coverage");
 FBReadOnlyPolicy *p=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"Catalogue\"]"}];
 check([[[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:snapshot(@"Catalogue",@"SKU:A")] bundleID:@"app"][@"candidates"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"label == %@",@"SKU:A"]] count]==0,@"profile observational record never expands whitelist");
 NSString *json=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:profile() options:0 error:nil] encoding:NSUTF8StringEncoding];
 for(NSString *bad in @[@"{}",@"[]",@"null",@"broken",[@" " stringByPaddingToLength:32769 withString:@" " startingAtIndex:0]])check(![[[FBBusinessDepth alloc] initWithEnvironment:@{@"FASTBOT_BUSINESS_PROFILE":bad} startTime:0 deadline:1000] valid],@"native environment invalid or oversized profile");
 for(NSDictionary *extra in @[@{@"FASTBOT_READ_ONLY":@"0"},@{@"FASTBOT_NOVELTY_SECONDS":@"181"}]) {NSMutableDictionary *env=[extra mutableCopy];env[@"FASTBOT_BUSINESS_PROFILE"]=json;check(![[[FBBusinessDepth alloc] initWithEnvironment:env startTime:0 deadline:1000] valid],@"native business mode fixed readonly and 180");}
 check([[[FBBusinessDepth alloc] initWithEnvironment:@{@"FASTBOT_BUSINESS_PROFILE":json} startTime:0 deadline:1000] valid],@"native profile environment accepted");
 __block NSUInteger resolved=0;
 NSDictionary *visible=[d snapshotByResolvingVisibility:snapshot(@"Home",@"arbitrary text") resolver:^BOOL(NSDictionary *n){resolved++;return ![n[@"label"] isEqual:@"Home"];}];
 FBBusinessDepth *invisible=depth();[invisible observeSnapshot:visible foreground:YES atTime:1];check([q(invisible,1,YES)[@"business_pages"] integerValue]==0,@"native visibility resolver excludes hidden header");
 check(resolved==3,@"only reviewed observational selectors resolved");
 FBBusinessDepth *settling=depth();[settling observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:1];click(settling,@"SKU:A",2,YES,YES);[settling observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:3];[settling observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:62];check([q(settling,62,YES)[@"verified_detail_arrivals"] integerValue]==1,@"same page settling retains one pending click through inclusive 60 seconds");
 FBBusinessDepth *unpaired=depth();[unpaired observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];[unpaired observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:2];check([q(unpaired,2,YES)[@"business_pages"] integerValue]==1,@"unpaired page switches cannot discover business context");
 NSMutableDictionary *floating=[profile() mutableCopy];floating[@"version"]=@1.0;check(![[[FBBusinessDepth alloc] initWithProfile:floating startTime:0 deadline:1000] valid],@"native integer schema rejects floats like host");
 NSMutableDictionary *differentPage=[profile() mutableCopy];NSMutableArray *pageList=[differentPage[@"pages"] mutableCopy];NSMutableDictionary *extraDetail=[pageList.lastObject mutableCopy];extraDetail[@"id"]=@"detail2";extraDetail[@"header"]=@"Detail2";[pageList addObject:extraDetail];differentPage[@"pages"]=pageList;
 FBBusinessDepth *pageIdentity=[[FBBusinessDepth alloc] initWithProfile:differentPage startTime:0 deadline:1000];
 [pageIdentity observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:1];click(pageIdentity,@"SKU:A",2,YES,YES);[pageIdentity observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:3];
 [pageIdentity observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:4];click(pageIdentity,@"SKU:A",5,YES,YES);[pageIdentity observeSnapshot:snapshot(@"Detail2",@"SKU:A") foreground:YES atTime:6];check([q(pageIdentity,6,YES)[@"distinct_detail_states"] integerValue]==2,@"detail page is part of distinct record identity");
 NSMutableDictionary *impossible=[profile() mutableCopy];impossible[@"pages"]=@[profile()[@"pages"][0],profile()[@"pages"][3],profile()[@"pages"][4]];check(![[[FBBusinessDepth alloc] initWithProfile:impossible startTime:0 deadline:1000] valid],@"detail catalogue cannot satisfy business page minimum");
 for(NSString *kind in @[@"page",@"record",@"required"]) {
  NSMutableDictionary *bad=[profile() mutableCopy];NSMutableArray *pages=[bad[@"pages"] mutableCopy];NSMutableDictionary *page=[pages.lastObject mutableCopy];
  if([kind isEqual:@"page"])page[@"unknown"]=@1;
  if([kind isEqual:@"required"])page[@"required_labels"]=@[];
  if([kind isEqual:@"record"]){NSMutableDictionary *record=[page[@"record"] mutableCopy];record[@"regex"]=@".*";page[@"record"]=record;}
  pages[pages.count-1]=page;bad[@"pages"]=pages;check(![[[FBBusinessDepth alloc] initWithProfile:bad startTime:0 deadline:1000] valid],@"native nested unknown or malformed keys rejected");
 }
 FBBusinessDepth *recovery=depth();[recovery observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];[recovery invalidatePending];
 NSMutableDictionary *moved=[snapshot(@"Home",@"viewport and layout churn") mutableCopy];moved[@"frame"]=@[@0,@0,@400,@800];[recovery observeSnapshot:moved foreground:YES atTime:100];check([recovery expiredAtTime:180],@"recovery pass viewport geometry and arbitrary text do not reset either run clock");
 NSMutableArray *tooManyNodes=[NSMutableArray array];for(int i=0;i<129;i++)[tooManyNodes addObject:node(@"Home",@"",@[])];
 check(![d snapshotByResolvingVisibility:node(@"",@"root",tooManyNodes) resolver:^BOOL(NSDictionary *n){return YES;}],@"native visibility selector lookup cap fails closed");
 NSMutableDictionary *small=[profile() mutableCopy];small[@"min_business_pages"]=@1;small[@"min_distinct_details"]=@1;small[@"require_catalogue"]=@NO;
 FBBusinessDepth *late=[[FBBusinessDepth alloc] initWithProfile:small startTime:0 deadline:20];[late observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];click(late,@"SKU:A",2,YES,YES);[late observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:3];check([q(late,3,YES)[@"passed"] boolValue],@"pre-deadline coverage established");
 click(late,@"Inventory",4,YES,YES);[late observeSnapshot:snapshot(@"Inventory",@"") foreground:YES atTime:20];check([q(late,20,YES)[@"reasons"] containsObject:@"final_snapshot_pending"],@"late final outcome remains pending even with earlier sufficient coverage");
 FBBusinessDepth *retained=[[FBBusinessDepth alloc] initWithProfile:small startTime:0 deadline:20];
 [retained observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];click(retained,@"SKU:A",2,YES,YES);[retained observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:3];
 click(retained,@"Catalogue",4,YES,YES);[retained observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:5];click(retained,@"SKU:B",17,YES,YES);[retained observeSnapshot:snapshot(@"Catalogue",@"") foreground:YES atTime:18];
 check(![q(retained,20,YES)[@"passed"] boolValue],@"sufficient prior coverage cannot pass while same-source arrival is retained");
 check([q(retained,20,YES)[@"reasons"] containsObject:@"final_snapshot_pending"],@"retained arrival reports final pending reason");
 check(retained.finalOutcomePending,@"native summary receives retained pending outcome state");
 FBBusinessDepth *resolvedArrival=[[FBBusinessDepth alloc] initWithProfile:small startTime:0 deadline:30];[resolvedArrival observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];click(resolvedArrival,@"SKU:A",2,YES,YES);[resolvedArrival observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:3];check(resolvedArrival.finalOutcomePending,@"settling remains pending before delayed matching arrival");[resolvedArrival observeSnapshot:snapshot(@"Detail",@"SKU:A") foreground:YES atTime:4];check(!resolvedArrival.finalOutcomePending,@"matching delayed arrival resolves pending state");
 FBBusinessDepth *observationGate=depth();[observationGate observeSnapshot:snapshot(@"Home",@"") foreground:YES atTime:1];check([observationGate canDispatchAtTime:179.9],@"iteration may begin just below idle limit");[observationGate observeSnapshot:snapshot(@"Home",@"slow snapshot") foreground:YES atTime:180];NSUInteger dispatched=0;if([observationGate canDispatchAtTime:180])dispatched++;check(dispatched==0,@"slow observation crossing 180 prevents native dispatch");
 FBBusinessDepth *resolutionGate=depth();check([resolutionGate canDispatchAtTime:179.9],@"pre-resolution budget remains open");if([resolutionGate canDispatchAtTime:180])dispatched++;check(dispatched==0,@"slow fresh target resolution crossing 180 prevents native dispatch");
 FBBusinessDepth *deadlineGate=[[FBBusinessDepth alloc] initWithProfile:small startTime:0 deadline:20];check([deadlineGate canDispatchAtTime:19.9] && ![deadlineGate canDispatchAtTime:20],@"dispatch denied at exact run deadline independently of idle clocks");
 NSLog(@"business depth fixtures passed (%d checks)",checks);
}return 0;}

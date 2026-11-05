#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
#import "FBReadOnlyPolicy.h"
static void check(BOOL v, NSString *why) { if (!v) { NSLog(@"FAIL: %@",why); exit(1); } }
int main(void) { @autoreleasepool {
 NSDictionary *raw=@{@"kind":@"button",@"label":@"Send",@"enabled":@YES,@"frame":@[@0,@0,@100,@40],@"readOnlyClick":@NO,@"readOnlyScroll":@NO};
 NSDictionary *page=[FBTreeAdapter pageFromSnapshot:raw bundleID:@"app"];
 check([page[@"candidates"] count]==0,@"readonly policy veto must remove dangerous model actions");
 check(![page[@"xml"] containsString:@"clickable=\"true\""],@"model XML honors veto");

 FBReadOnlyPolicy *policy=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"Browse\",\"Back\"]",@"FASTBOT_BLOCKED_MODULES":@"[\"Admin\"]",@"FASTBOT_NOVELTY_SECONDS":@"30"}];
 NSDictionary *(^button)(NSString *, NSArray *)=^NSDictionary *(NSString *label, NSArray *children) { return @{@"kind":@"button",@"type":@9,@"nativePath":@[@0],@"identifier":@"browse",@"label":label,@"enabled":@YES,@"frame":@[@0,@0,@100,@40],@"children":children}; };
 NSDictionary *safe=button(@"Browse",@[]);
 NSDictionary *safePage=[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:safe] bundleID:@"app"];
 check([safePage[@"candidates"] count]==1,@"exact reviewed semantic click accepted");
 NSDictionary *target=safePage[@"candidates"][0];
 NSDictionary *action=@{@"act":@"CLICK",@"pos":target[@"bounds"]};
 check([policy allowsAction:action target:target inSnapshot:safe],@"fresh exact identity accepted");
 check(![policy allowsAction:action target:target inSnapshot:button(@"Submit",@[])],@"fresh dangerous relabel rejected");
 for (NSString *label in @[@"browse",@"Browse now",@"Send",@"Delete",@"Admin"]) check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:button(label,@[])] bundleID:@"app"][@"candidates"] count]==0,@"whitelist exact and danger labels rejected");
 NSDictionary *dangerChild=button(@"Send",@[]);
 check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:button(@"Browse",@[dangerChild])] bundleID:@"app"][@"candidates"] count]==0,@"dangerous descendant veto");
 NSDictionary *dangerParent=button(@"Delete",@[safe]);
 check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:dangerParent] bundleID:@"app"][@"candidates"] count]==0,@"dangerous ancestor veto");
 for (NSString *kind in @[@"textField",@"secureTextField",@"textView",@"switch",@"unknownRole"]) {
   NSMutableDictionary *node=[safe mutableCopy]; node[@"kind"]=kind;
   check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:node] bundleID:@"app"][@"candidates"] count]==0,@"editable switch inferred and unknown roles rejected");
 }
 NSMutableDictionary *input=[safe mutableCopy]; input[@"kind"]=@"textField";
 check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:button(@"Browse",@[input])] bundleID:@"app"][@"candidates"] count]==0,@"editable descendant veto");
 NSMutableDictionary *moved=[safe mutableCopy]; moved[@"frame"]=@[@1,@0,@100,@40];
 check(![policy allowsAction:action target:target inSnapshot:moved],@"original exact bounds required");
 check(![policy allowsAction:@{@"act":@"LONG_CLICK",@"pos":target[@"bounds"]} target:target inSnapshot:safe],@"longclick veto");
 check(![policy allowsAction:@{@"act":@"CLICK",@"text":@"write",@"pos":target[@"bounds"]} target:target inSnapshot:safe],@"text veto");
 FBReadOnlyPolicy *empty=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{}];
 check([[FBTreeAdapter pageFromSnapshot:[empty projectSnapshot:safe] bundleID:@"app"][@"candidates"] count]==0,@"empty default readonly whitelist fails closed");
 for (NSString *bad in @[@"{}",@"[1]",@"invalid"]) { FBReadOnlyPolicy *invalid=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":bad}]; check(!invalid.valid,@"malformed config invalid"); }
 check(![policy knownContextExpired:safePage atTime:100],@"initial context starts clock");
 check(![policy knownContextExpired:safePage atTime:129],@"known context within limit");
 check([policy knownContextExpired:safePage atTime:130],@"known context stops at bound");
 NSDictionary *newPage=@{@"pageKey":@"new",@"candidates":@[]};
 check(![policy knownContextExpired:newPage atTime:131],@"new context resets timer");
 check([policy knownContextExpired:safePage atTime:161],@"revisiting old context never resets timer");
 for (NSString *seconds in @[@"1",@"29",@"3601",@"999999999999999999999999",@" 180",@"180.0"]) {
 check(![[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_NOVELTY_SECONDS":seconds}] valid],@"native timeout config bounds and syntax"); }
 for (NSString *label in @[@"新增",@"同意",@"允许",@"Allow",@"OK",@" Browse",@"Browse ",@"Browse\n",@"\x7f"]) {
 NSString *json=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:@[label] options:0 error:nil] encoding:NSUTF8StringEncoding];
 check(![[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":json}] valid],@"native allowed labels reject unsafe or malformed values"); }
 NSMutableArray *tooMany=[NSMutableArray array];for(int i=0;i<101;i++) [tooMany addObject:@"Browse"];
 for (NSArray *labels in @[tooMany,@[[[@"a" stringByPaddingToLength:101 withString:@"a" startingAtIndex:0] copy]]]) {
 NSString *json=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:labels options:0 error:nil] encoding:NSUTF8StringEncoding];
 check(![[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":json}] valid],@"native label list and length limits"); }
 FBReadOnlyPolicy *jitter=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"Browse\"]"}];
 check(![jitter knownContextExpired:safePage atTime:100],@"jitter clock start");
 NSMutableDictionary *shifted=[target mutableCopy];shifted[@"originalBounds"]=@[@0.01,@200,@100.01,@240];shifted[@"nativePath"]=@[@9];
 NSDictionary *jitterPage=@{@"pageKey":@"different raw structure",@"candidates":@[shifted]};
 check([jitter knownContextExpired:jitterPage atTime:280],@"jitter scrolling and layout paths cannot reset semantic novelty");
 for (NSString *kind in @[@"other",@"staticText"]) {
 NSMutableDictionary *rn=[safe mutableCopy];rn[@"kind"]=kind;
 NSDictionary *rnPage=[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:rn] bundleID:@"app"];
 check([rnPage[@"candidates"] count]==1,@"exact reviewed bounded RN labels accepted");
 check([rnPage[@"candidates"][0][@"recognition"] isEqual:@"reviewed_inferred_label"],@"reviewed RN recognition explicit");
 rn[@"frame"]=@[@0,@0,@100,@200];
 check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:rn] bundleID:@"app"][@"candidates"] count]==0,@"giant RN container rejected");
 }
 NSMutableDictionary *rnParent=[safe mutableCopy];rnParent[@"kind"]=@"other";rnParent[@"children"]=@[safe];
 NSDictionary *rnNested=[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:rnParent] bundleID:@"app"];
 check([rnNested[@"candidates"] count]==1 && [rnNested[@"candidates"][0][@"recognition"] isEqual:@"native_role"],@"RN ancestor cannot steal an actionable descendant");
 NSMutableDictionary *inputChanged=[safePage mutableCopy];inputChanged[@"inputVisible"]=@YES;
 check([jitter knownContextExpired:inputChanged atTime:281],@"input visibility cannot count as novelty");
 for (NSString *label in @[@"新增",@"同意",@"允许",@"Allow",@"OK"]) {
 check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:button(@"Browse",@[button(label,@[])])] bundleID:@"app"][@"candidates"] count]==0,@"mutation or generic confirmation descendants veto reviewed ancestor"); }
 NSDictionary *modal=@{@"kind":@"other",@"frame":@[@0,@0,@320,@640],@"children":@[safe,@{@"kind":@"alert",@"label":@"Message",@"frame":@[@20,@100,@200,@200]}]};
 check([[FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:modal] bundleID:@"app"][@"candidates"] count]==0,@"modal overlay vetoes background reviewed targets");
 FBReadOnlyPolicy *scrollClock=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_NOVELTY_SECONDS":@"30"}];
 for (NSUInteger i=0;i<10;i++) {
 NSDictionary *scroll=@{@"kind":@"scrollView",@"type":@46,@"identifier":@"stable-scroll",@"label":[NSString stringWithFormat:@"Time %lu",(unsigned long)i],@"frame":@[@0,@0,@320,@640],@"enabled":@YES};
 NSDictionary *scrollPage=[FBTreeAdapter pageFromSnapshot:[scrollClock projectSnapshot:scroll] bundleID:@"app"];
 check([scrollPage[@"candidates"] count]==1,@"unwhitelisted scroll remains a valid scroll candidate");
 check([scrollClock knownContextExpired:scrollPage atTime:100+i*29] == (i>=2),@"volatile unreviewed scroll labels cannot extend thirty-second budget");
 }
 FBReadOnlyPolicy *identifierClock=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_NOVELTY_SECONDS":@"30",@"FASTBOT_ALLOWED_LABELS":@"[\"Browse\"]"}];
 check(![identifierClock knownContextExpired:safePage atTime:100],@"reviewed semantic clock starts");
 NSMutableDictionary *volatileID=[target mutableCopy];volatileID[@"identifier"]=@"generated-uuid-2";
 check([identifierClock knownContextExpired:@{@"candidates":@[volatileID]} atTime:130],@"volatile identifiers cannot extend reviewed semantic budget");
 FBReadOnlyPolicy *modules=[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"经营货盘分析\",\"经营货盘分析（新）\"]",@"FASTBOT_BLOCKED_MODULES":@"[\"经营货盘分析\"]"}];
 check([[FBTreeAdapter pageFromSnapshot:[modules projectSnapshot:button(@"经营货盘分析",@[])] bundleID:@"app"][@"candidates"] count]==0,@"exact old module excluded");
 check([[FBTreeAdapter pageFromSnapshot:[modules projectSnapshot:button(@"经营货盘分析（新）",@[])] bundleID:@"app"][@"candidates"] count]==1,@"new module with old label prefix remains allowed");
 NSMutableDictionary *moduleID=[button(@"经营货盘分析（新）",@[]) mutableCopy];moduleID[@"identifier"]=@"经营货盘分析";
 check([[FBTreeAdapter pageFromSnapshot:[modules projectSnapshot:moduleID] bundleID:@"app"][@"candidates"] count]==1,@"module exclusions apply exact labels only, not identifiers");
 for (NSString *key in @[@"duration",@"throttle"]) for (NSString *value in @[@"true",@"2oops",@"-1",@" 2",@"2.0",@"999999999"]) {
   check(![[[FBReadOnlyPolicy alloc] initWithEnvironment:@{key:value}] valid],@"direct runner numeric config cannot bypass host validation");
 }
 for (NSString *label in @[@"取消订单",@"撤回",@"拨打",@"绑定"]) {
   NSData *data=[NSJSONSerialization dataWithJSONObject:@[label] options:0 error:nil];
   NSString *json=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
   check(![[[FBReadOnlyPolicy alloc] initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":json}] valid],@"known mutation labels rejected before projection");
 }
 NSLog(@"readonly projection tests passed");
} return 0; }

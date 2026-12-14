#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
static void check(BOOL condition, NSString *message) { if (!condition) { NSLog(@"FAIL: %@",message); exit(1); } }
static NSDictionary *node(NSString *kind, NSArray *frame, NSDictionary *extra) { NSMutableDictionary *n=[@{@"kind":kind,@"type":@1,@"frame":frame,@"enabled":@YES} mutableCopy]; [n addEntriesFromDictionary:extra?:@{}]; return n; }
int main(void) { @autoreleasepool {
 NSDictionary *scopePage=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[
   node(@"scrollView",@[@0,@100,@300,@200],@{@"children":@[
     node(@"other",@[@0,@0,@300,@700],@{@"children":@[
       node(@"button",@[@20,@400,@80,@44],@{@"label":@"Outside"}),
       node(@"button",@[@20,@110,@80,@44],@{@"label":@"Inside"}),
       node(@"button",@[@20,@170,@80,@44],@{@"label":@"提交"})]})]})]}) bundleID:@"app"];
 NSArray *names=[scopePage[@"candidates"] valueForKey:@"label"];
 check([names containsObject:@"Inside"] && ![names containsObject:@"Outside"] && ![names containsObject:@"提交"],@"nested clips and unsafe controls");
 NSDictionary *cancellation=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[
     node(@"button",@[@20,@100,@120,@44],@{@"label":@"去注销"}),
     node(@"button",@[@20,@160,@120,@44],@{@"label":@"注销实名"}),
     node(@"button",@[@20,@220,@120,@44],@{@"label":@"Delete account"}),
     node(@"button",@[@20,@280,@120,@44],@{@"label":@"取消注销"})]}) bundleID:@"app"];
 NSArray *cancellationCandidates=cancellation[@"candidates"];
 check(cancellationCandidates.count==1 && [cancellationCandidates[0][@"label"] isEqual:@"取消注销"],
       @"account cancellation controls are excluded while the safe cancel remains selectable");
 for (NSString *label in @[@"Processing assets...", @"加载中…", @"Loading 45%", @"请稍候"]) {
     NSDictionary *status = node(@"staticText", @[@0,@100,@150,@44], @{@"label":label});
     check(![[FBTreeAdapter pageFromSnapshot:status bundleID:@"sample"][@"candidates"] count], @"progress excluded");
     NSDictionary *native = node(@"button", @[@0,@100,@150,@44], @{@"label":label});
     check([[FBTreeAdapter pageFromSnapshot:native bundleID:@"sample"][@"candidates"] count] == 1, @"native role preserved");
 }
 for (NSString *label in @[@"加载更多", @"重新加载", @"Processing orders", @"Loading settings"]) {
     NSDictionary *link = node(@"staticText", @[@0,@100,@150,@44], @{@"label":label});
     check([[FBTreeAdapter pageFromSnapshot:link bundleID:@"sample"][@"candidates"] count] == 1, @"normal action preserved");
 }
 check([FBTreeAdapter pageFromSnapshot:nil bundleID:nil][@"nodeCount"]!=nil,@"nil safe");
 NSDictionary *root=node(@"other",@[@0,@0,@320,@640],@{@"children":@[
 node(@"button",@[@10,@10,@100,@40],@{@"identifier":@"go",@"label":@"Go"}),
 node(@"secureTextField",@[@10,@60,@200,@40],@{@"label":@"secret",@"value":@"secret"}),
 node(@"scrollView",@[@0,@120,@320,@500],nil),
 node(@"other",@[@10,@10,@20,@20],@{@"hittable":@YES}),
 node(@"button",@[@400,@0,@10,@10],nil),
 node(@"button",@[@0,@0,@10,@10],@{@"enabled":@NO})]});
 NSDictionary *page=[FBTreeAdapter pageFromSnapshot:root bundleID:@"test.app"];
 check([page[@"candidates"] count]==3,@"actionable candidates only");
 check(![page[@"xml"] containsString:@"secret"],@"secure redacted");
 check([page[@"xml"] containsString:@"android.widget.EditText"],@"editable mapping");
 NSMutableDictionary *changed=[root mutableCopy]; NSMutableArray *children=[root[@"children"] mutableCopy]; NSMutableDictionary *button=[children[0] mutableCopy]; button[@"label"]=@"Different"; children[0]=button; changed[@"children"]=children;
 check([page[@"pageKey"] isEqual:[FBTreeAdapter pageFromSnapshot:changed bundleID:@"test.app"][@"pageKey"]],@"stable labels");
 NSArray *c=page[@"candidates"];
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@10,@10,@110,@50]} candidates:c]!=nil,@"click bounds");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@0,@120,@320,@620]} candidates:c]==nil,@"scroll not click");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK"} candidates:c]==nil,@"missing bounds");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@10,@10,@110,@50]} candidates:@[c[0],c[0]]]==nil,@"ambiguous");
 check([FBTreeAdapter pageFromSnapshot:(id)@[] bundleID:nil][@"candidates"]!=nil,@"invalid root safe");
 check([FBTreeAdapter targetForAction:@{@"act":@"LONG_CLICK",@"pos":@[@10,@10,@110,@50]} candidates:c]==nil,@"unsupported action");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@"10",@10,@110,@50]} candidates:c]==nil,@"string number rejected");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@(-1),@10,@110,@50]} candidates:c]==nil,@"negative rejected");
 check([FBTreeAdapter targetForAction:@{@"act":@"SCROLL_TOP_DOWN",@"pos":@[@0,@120,@320,@620]} candidates:c]!=nil,@"scroll bounds");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@10.2,@10.2,@110.2,@50.2]} candidates:c]!=nil,@"float rounding");
 check([[FBTreeAdapter pageFromSnapshot:node(@"button",@[@0,@0,@0,@0],nil) bundleID:nil][@"candidates"] count]==0,@"zero sized root excluded");
 NSDictionary *clipped=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@320,@640],@{@"children":@[node(@"scrollView",@[@0,@100,@320,@800],nil)]}) bundleID:@"app"][@"candidates"][0];
 check([FBTreeAdapter target:clipped matchesLiveBounds:@[@0,@100,@320,@900]],@"full live frame matches clipped candidate");
 check(![FBTreeAdapter target:clipped matchesLiveBounds:@[@100,@100,@420,@900]],@"moved live frame rejected");
 NSDictionary *rn=node(@"other",@[@0,@0,@390,@844],@{@"children":@[
 node(@"other",@[@12,@95,@49,@28],@{@"label":@"全部"}),
 node(@"other",@[@331,@100,@47,@18],@{@"label":@"筛选"}),
 node(@"staticText",@[@320,@57,@21,@20],@{@"label":@"\ue740",@"children":@[node(@"staticText",@[@320,@57,@21,@20],@{@"label":@"\ue740"})]}),
 node(@"other",@[@0,@131,@390,@679],@{@"label":@"Content"}),
 node(@"other",@[@357,@131,@30,@666],@{@"label":@"垂直滚动条, 1页"}),
 node(@"other",@[@0,@0,@30,@20],@{@"label":@"Disabled",@"enabled":@NO}),
 node(@"staticText",@[@10,@150,@200,@160],@{@"label":@"Long body"}),
 node(@"other",@[@10,@800,@200,@200],@{@"label":@"Clipped large body"})]});
 NSDictionary *rp=[FBTreeAdapter pageFromSnapshot:rn bundleID:@"app"];
 check([rp[@"candidates"] count]==3,@"RN labeled compact containers and duplicate glyph produce three candidates");
 NSDictionary *icon=[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@320,@57,@341,@77]} candidates:rp[@"candidates"]];
 check([icon[@"recognition"] isEqual:@"inferred_label"] && [icon[@"liveMatchCount"] integerValue]==2,@"duplicate icon counted for live validation");
 check([rp[@"xml"] componentsSeparatedByString:@"clickable=\"true\""].count==4,@"duplicates are not independently clickable in engine XML");
 NSDictionary *keyboardPage=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[node(@"keyboard",@[@0,@500,@390,@344],@{@"children":@[node(@"other",@[@10,@520,@30,@30],@{@"label":@"delete"}),node(@"button",@[@50,@520,@30,@30],@{@"label":@"emoji"})]})]}) bundleID:@"app"];
 check([keyboardPage[@"candidates"] count]==0,@"keyboard descendants must not become app exploration targets");
 NSDictionary *offscreenCell=node(@"cell",@[@0,@900,@390,@48],@{@"label":@"record",@"children":@[
     node(@"staticText",@[@0,@204,@60,@18],@{@"label":@"record"}),
     node(@"button",@[@0,@204,@44,@44],@{@"label":@"expand"})]});
 NSDictionary *offscreenPage=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[
     node(@"table",@[@0,@200,@390,@600],@{@"children":@[offscreenCell,
         node(@"cell",@[@0,@810,@390,@30],@{@"label":@"under footer",@"children":@[
             node(@"button",@[@0,@204,@44,@44],@{@"label":@"expand"})]})]})]}) bundleID:@"app"];
 check([offscreenPage[@"candidates"] count]==1,@"offscreen native cell descendants must not produce phantom visible targets; table scroll remains");
 NSString *denseReplay=NSProcessInfo.processInfo.environment[@"FASTBOT_DENSE_REPLAY"];
 if (denseReplay.length) {
     NSData *data=[NSData dataWithContentsOfFile:denseReplay];
     NSDictionary *archived=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
     NSDictionary *replayed=[FBTreeAdapter pageFromSnapshot:archived[@"snapshot"] bundleID:@"replay"];
     NSUInteger count=[replayed[@"candidates"] count];
     check([archived[@"nodeCount"] unsignedIntegerValue]>500 && count>10 && count<100,@"dense archived list exposes only real viewport targets");
     NSUInteger dismissals=0; for(NSDictionary *c in replayed[@"candidates"]) if([c[@"navigationSheetDismiss"] boolValue]) ++dismissals;
     check(dismissals==1,@"archived dense sheet has exactly one verified dismissal");
     NSLog(@"dense archived replay: %lu candidates from %@ nodes",(unsigned long)count,archived[@"nodeCount"]);
 }
 NSDictionary *systemHost=node(@"other",@[@0,@476,@390,@368],@{@"children":@[
 node(@"other",@[@0,@476,@390,@368],@{@"identifier":@"inputView",@"children":@[node(@"cell",@[@10,@600,@40,@40],@{@"label":@"⌚️"})]}),
 node(@"other",@[@0,@476,@390,@77],@{@"identifier":@"SystemInputAssistantView",@"children":@[node(@"cell",@[@10,@508,@40,@45],@{@"label":@"是, 还是的是"})]})]});
 NSDictionary *hostPage=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[systemHost]}) bundleID:@"app"];
 check([hostPage[@"candidates"] count]==0,@"system input host includes suggestion and emoji siblings, not just Keyboard role");
 NSDictionary *wideRow=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[node(@"other",@[@0,@149,@390,@49],@{@"label":@"昵称"})]}) bundleID:@"app"];
 check([wideRow[@"candidates"] count]==1,@"full-width compact RN settings row is a candidate");
 NSDictionary *counterPage=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[node(@"staticText",@[@185,@38,@19,@19],@{@"label":@"1/1"})]}) bundleID:@"app"];
 check([counterPage[@"candidates"] count]==0,@"page counter is not a clickable control");
 check([counterPage[@"escapeGesture"] isEqual:@"preview_tap"],@"counter-only preview has bounded native dismissal");
 check([wideRow[@"escapeGesture"] isEqual:@"edge_back"],@"normal page uses standard iOS back gesture");
 NSDictionary *header=node(@"other",@[@0,@47,@390,@40],@{@"children":@[
 node(@"other",@[@0,@47,@40,@40],@{@"nativePath":@[@0,@0]}),
 node(@"staticText",@[@162,@55,@66,@23],@{@"label":@"个人信息"})]});
 NSDictionary *hp=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[header]}) bundleID:@"app"];
 NSDictionary *back=[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@0,@47,@40,@87]} candidates:hp[@"candidates"]];
 check([back[@"recognition"] isEqual:@"inferred_header_back"],@"unlabeled header back area is recognized from native sibling title");
 NSDictionary *wrappedHeader=node(@"other",@[@0,@47,@390,@40],@{@"children":@[
     node(@"other",@[@0,@47,@44,@40],@{@"children":@[node(@"other",@[@0,@47,@40,@40],nil)]}),
     node(@"other",@[@160,@50,@70,@30],@{@"children":@[node(@"staticText",@[@162,@55,@66,@23],@{@"label":@"Title"})]})]});
 NSDictionary *wrappedPage=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[wrappedHeader]}) bundleID:@"app"];
 check([[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@0,@47,@40,@87]} candidates:wrappedPage[@"candidates"]][@"recognition"] isEqual:@"inferred_header_back"],@"return and title can be in separate header wrappers");
 NSDictionary *segments=node(@"other",@[@0,@0,@440,@956],@{@"children":@[
     node(@"other",@[@0,@62,@44,@44],nil),
     node(@"other",@[@135,@69,@71,@30],@{@"label":@"Pending"}),
     node(@"other",@[@251,@69,@54,@30],@{@"label":@"Done"})]});
 NSDictionary *segmentedPage=[FBTreeAdapter pageFromSnapshot:segments bundleID:@"app"];
 check([[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@0,@62,@44,@106]} candidates:segmentedPage[@"candidates"]][@"recognition"] isEqual:@"inferred_header_back"],@"segmented header exposes return target");
 NSDictionary *drawer=node(@"other",@[@0,@0,@440,@956],@{@"children":@[
     node(@"other",@[@0,@0,@440,@956],nil),
     node(@"other",@[@0,@0,@382,@956],@{@"children":@[
         node(@"button",@[@20,@80,@80,@44],@{@"label":@"Profile"}),
         node(@"button",@[@20,@790,@80,@44],@{@"label":@"Settings"})]})]});
 check([[FBTreeAdapter pageFromSnapshot:drawer bundleID:@"app"][@"escapeGesture"] isEqual:@"drawer_swipe_left"],@"drawer uses outward panel swipe");
 check([[FBTreeAdapter pageFromSnapshot:segments bundleID:@"app"][@"escapeGesture"] isEqual:@"edge_back"],@"ordinary segmented page is not a drawer");
 NSString *exitReplay=NSProcessInfo.processInfo.environment[@"FASTBOT_EXIT_REPLAY_DIR"];
 if (exitReplay.length) {
     NSArray *files=@[@"observed-exit-failure-ios-source-42b4a1f0f27e433a.json",
                      @"observed-exit-failure-ios-source-cb68e5178bfea64c.json"];
     NSMutableArray *pages=[NSMutableArray array];
     for (NSString *file in files) {
         NSData *data=[NSData dataWithContentsOfFile:[exitReplay stringByAppendingPathComponent:file]];
         NSDictionary *saved=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
         check(saved[@"snapshot"]!=nil,@"archived exit snapshot is available");
         [pages addObject:[FBTreeAdapter pageFromSnapshot:saved[@"snapshot"] bundleID:@"app"]];
     }
     check([[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@0,@62,@44,@106]} candidates:pages[0][@"candidates"]][@"recognition"] isEqual:@"inferred_header_back"],@"archived approval page recovers its back control");
     check([pages[1][@"escapeGesture"] isEqual:@"drawer_swipe_left"],@"archived drawer selects the outward swipe");
 }
 NSDictionary *editor=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[
     node(@"button",@[@17,@87,@51,@19],@{@"label":@"关闭页面编辑"}),
     node(@"staticText",@[@155,@87,@80,@19],@{@"label":@"编辑页面"}),
     node(@"button",@[@10,@300,@120,@40],@{@"label":@"关闭页面编辑"}),
     node(@"button",@[@10,@55,@70,@20],@{@"label":@"关闭账户"})]}) bundleID:@"app"];
 NSUInteger nativeDismiss=0;
 for(NSDictionary *candidate in editor[@"candidates"]) if([candidate[@"navigationHeaderDismiss"] boolValue]) {
     ++nativeDismiss;
     check([candidate[@"recognition"] isEqual:@"native_role"] && [candidate[@"bounds"][1] intValue]==87,@"native header dismissal retains live native resolution");
 }
 check(nativeDismiss==1,@"only title-matching native header dismissal is recognized, not body or unrelated action");
 NSDictionary *sheet=node(@"other",@[@0,@97,@390,@747],@{@"children":@[
     node(@"staticText",@[@155,@102,@80,@44],@{@"label":@"选择项目"}),
     node(@"button",@[@336,@102,@44,@44],@{@"label":@"关闭选择项目"}),
     node(@"button",@[@336,@170,@44,@44],@{@"label":@"关闭选择项目"}),
     node(@"button",@[@10,@102,@44,@44],@{@"label":@"关闭账户"})]});
 NSDictionary *modal=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[header,sheet]}) bundleID:@"app"];
 NSUInteger sheetExits=0;
 for(NSDictionary *c in modal[@"candidates"]) if([c[@"navigationSheetDismiss"] boolValue]) {
     ++sheetExits; check([c[@"bounds"][1] intValue]==102 && [c[@"bounds"][0] intValue]==336,@"sheet dismissal must align with own title");
 }
 check(sheetExits==1,@"right-hand sheet dismissal is recognized without business names");
 NSDictionary *unlabelled=node(@"other",@[@0,@190,@390,@654],@{@"children":@[
     node(@"staticText",@[@155,@211,@80,@27],@{@"label":@"选择项目"}),
     node(@"other",@[@360,@216,@17,@17],@{@"nativePath":@[@1,@1]}),
     node(@"other",@[@360,@300,@17,@17],nil)]});
 NSDictionary *visualSheet=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[header,unlabelled]}) bundleID:@"app"];
 NSArray *hints=visualSheet[@"sheetDismissHints"];
 check(hints.count==1 && [hints[0][@"bounds"] isEqual:@[@360,@216,@377,@233]],@"unlabelled sheet header has one structural visual hint");
 for(NSDictionary *c in visualSheet[@"candidates"])check(![c[@"bounds"] isEqual:hints[0][@"bounds"]],@"unconfirmed close glyph is never a model target");
 check([back[@"nativePath"] isEqual:@[@0,@0]],@"live ordinal path preserved for unlabeled target");
 NSDictionary *nestedWeb=node(@"webView",@[@0,@87,@390,@723],@{@"type":@58,@"children":@[node(@"webView",@[@0,@87,@390,@723],@{@"type":@58,@"children":@[node(@"staticText",@[@16,@181,@77,@19],@{@"label":@"生效日期："})]})]});
 NSDictionary *wp=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[nestedWeb]}) bundleID:@"app"];
 check([wp[@"candidates"] count]==1,@"nested same-bounds web views yield one scroll candidate, not body text clicks");
 NSDictionary *wt=[FBTreeAdapter targetForAction:@{@"act":@"SCROLL_BOTTOM_UP",@"pos":@[@0,@87,@390,@810]} candidates:wp[@"candidates"]];
 check(wt!=nil && [wt[@"liveMatchCount"] integerValue]==2,@"nested web scroll target has known live equivalence count");
 NSDictionary *tabs=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[node(@"scrollView",@[@0,@98,@390,@40],nil)]}) bundleID:@"app"];
 check([tabs[@"xml"] containsString:@"android.widget.HorizontalScrollView"],@"horizontal axis reaches the C++ action generator through XML class");
 check([tabs[@"candidates"][0][@"scrollDirections"] isEqual:@[@"SCROLL_LEFT_RIGHT",@"SCROLL_RIGHT_LEFT"]],@"short wide tab strip scrolls horizontally");
 check([FBTreeAdapter targetForAction:@{@"act":@"SCROLL_TOP_DOWN",@"pos":@[@0,@98,@390,@138]} candidates:tabs[@"candidates"]]==nil,@"wrong-axis swipe is rejected before dispatch");
 NSArray *viewport=@[@0,@0,@390,@844];
 check(![FBTreeAdapter inputVisibleForPrunedNode:node(@"statusBar",@[@0,@0,@390,@47],nil) viewport:viewport],@"status bar is not a visible keyboard");
 check([FBTreeAdapter inputVisibleForPrunedNode:node(@"keyboard",@[@0,@500,@390,@344],nil) viewport:viewport],@"visible keyboard recognized");
 check(![FBTreeAdapter inputVisibleForPrunedNode:node(@"keyboard",@[@0,@844,@390,@344],nil) viewport:viewport],@"offscreen keyboard is not visible");
 check(![FBTreeAdapter inputVisibleForPrunedNode:node(@"other",viewport,@{@"children":@[node(@"other",@[@0,@844,@390,@100],@{@"identifier":@"SystemInputAssistantView"})]}) viewport:viewport],@"input host presence alone does not prove assistant visible");
 NSDictionary *clippedTall=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[node(@"scrollView",@[@0,@800,@390,@600],nil)]}) bundleID:@"app"];
 check([clippedTall[@"candidates"][0][@"scrollDirections"] containsObject:@"SCROLL_TOP_DOWN"],@"clipped vertical scroller must not become a horizontal strip");
 NSDictionary *nativeChild=node(@"button",@[@10,@20,@100,@40],@{@"type":@9,@"label":@"Open"});
 NSDictionary *wrapper=node(@"other",@[@10,@20,@100,@40],@{@"type":@1,@"label":@"Open",@"children":@[nativeChild]});
 NSDictionary *preferred=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[wrapper]}) bundleID:@"app"];
 check([preferred[@"candidates"] count]==1 && [preferred[@"candidates"][0][@"type"] intValue]==9,@"native child button wins over inferred wrapper at the same bounds");
 NSUInteger budget=100;
 check([FBTreeAdapter consumeSnapshotNodeAtDepth:60 remaining:&budget] && budget==99,@"depth boundary remains valid");
 check(![FBTreeAdapter consumeSnapshotNodeAtDepth:61 remaining:&budget] && budget==0,@"truncated depth invalidates entire snapshot instead of accepting an incomplete candidate pool");
 check(![FBTreeAdapter consumeSnapshotNodeAtDepth:0 remaining:&budget],@"exhausted budget cannot underflow");
 NSDictionary *overlay=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[
 node(@"button",@[@10,@20,@100,@40],@{@"type":@9,@"identifier":@"background",@"label":@"Old"}),
 node(@"button",@[@10,@20,@100,@40],@{@"type":@9,@"identifier":@"foreground",@"label":@"New"})]}) bundleID:@"app"];
 check([overlay[@"candidates"] count]==2,@"same bounds do not discard distinct foreground/background identities");
 NSDictionary *overlapTarget=[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@10,@20,@110,@60]} candidates:overlay[@"candidates"]];
 check([overlapTarget[@"alternatives"] count]==2,@"overlap is retained for unique live hit testing instead of selecting a hidden first node");
 NSArray *overlapChoices=overlapTarget[@"alternatives"];
 NSDictionary *resolved=[FBTreeAdapter uniqueLiveTargetForCandidates:overlapChoices lookup:^NSDictionary *(NSDictionary *candidate){
   return [candidate[@"identifier"] isEqual:@"foreground"] ? @{@"complete":@YES,@"element":@"live-foreground"} : @{@"complete":@YES};
 }];
 check([resolved[@"candidate"][@"identifier"] isEqual:@"foreground"],@"unique foreground hit is selected with actual metadata");
 check([FBTreeAdapter uniqueLiveTargetForCandidates:overlapChoices lookup:^NSDictionary *(NSDictionary *candidate){return @{@"complete":@YES,@"element":@"hittable"};}]==nil,@"two distinct hittable targets remain ambiguous");
 check([FBTreeAdapter uniqueLiveTargetForCandidates:overlapChoices lookup:^NSDictionary *(NSDictionary *candidate){
   return [candidate[@"identifier"] isEqual:@"background"] ? @{@"complete":@NO} : @{@"complete":@YES,@"element":@"hittable"};
 }]==nil,@"an unfinished timed-out lookup cannot prove another target uniquely hittable");
 NSPredicate *identity=[FBTreeAdapter livePredicateForTarget:@{@"identifier":@"shared",@"label":@"New"}];
 check([identity evaluateWithObject:@{@"identifier":@"shared",@"label":@"New"}],@"same identity matches live query");
 check(![identity evaluateWithObject:@{@"identifier":@"shared",@"label":@"Old"}],@"shared identifier with another label must not inflate live match count");
 NSPredicate *secureIdentity=[FBTreeAdapter livePredicateForTarget:@{@"identifier":@"password",@"label":@"",@"secure":@YES}];
 check([secureIdentity evaluateWithObject:@{@"identifier":@"password",@"label":@"Password"}],@"redacted secure label is not compared with live text");
 NSPredicate *anonymousSecure=[FBTreeAdapter livePredicateForTarget:@{@"identifier":@"",@"label":@"",@"secure":@YES}];
 check([anonymousSecure evaluateWithObject:@{@"identifier":@"",@"label":@"Password"}],@"anonymous secure target uses bounded type and geometry lookup");
 NSDictionary *nearby=[FBTreeAdapter pageFromSnapshot:node(@"other",@[@0,@0,@390,@844],@{@"children":@[
 node(@"button",@[@10.1,@20,@100,@40],@{@"identifier":@"left"}),
 node(@"button",@[@11.1,@20,@100,@40],@{@"identifier":@"right"})]}) bundleID:@"app"];
 NSDictionary *rightTarget=[FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@11,@20,@111,@60]} candidates:nearby[@"candidates"]];
 check([rightTarget[@"identifier"] isEqual:@"right"] && !rightTarget[@"alternatives"],@"distinct rounded core bounds must not be rejected as nearby ambiguity");
 check([FBTreeAdapter targetForAction:@{@"act":@"CLICK",@"pos":@[@11,@20,@111,@60]} candidates:@[nearby[@"candidates"][0]]]==nil,@"neighboring event cannot be rebound to the wrong candidate");
 NSMutableDictionary *diagnostic=[NSMutableDictionary dictionary];
 check([FBTreeAdapter uniqueLiveTargetForCandidates:overlapChoices lookup:^NSDictionary *(NSDictionary *candidate){
  return @{@"complete":@NO,@"reason":@"query_timeout",@"inspected":@32};
 } diagnostics:diagnostic]==nil,@"unfinished query rejected with diagnostic");
 check([diagnostic[@"reason"] isEqual:@"query_timeout"] && [diagnostic[@"lookups"] count]==1,@"incomplete query retains concrete reason and scan data");
 [diagnostic removeAllObjects];
 check([FBTreeAdapter uniqueLiveTargetForCandidates:overlapChoices lookup:^NSDictionary *(NSDictionary *candidate){
  return @{@"complete":@YES,@"element":@"hit",@"reason":@"matched"};
 } diagnostics:diagnostic]==nil,@"ambiguous query rejected with diagnostic");
 check([diagnostic[@"reason"] isEqual:@"ambiguous_hittable_targets"] && [NSJSONSerialization isValidJSONObject:diagnostic],@"ambiguity is serializable without live element objects");
 [diagnostic removeAllObjects];
 check([FBTreeAdapter uniqueLiveTargetForCandidates:overlapChoices lookup:^NSDictionary *(NSDictionary *candidate){
  return @{@"complete":@YES,@"reason":@"not_hittable",@"matches":@1};
 } diagnostics:diagnostic]==nil,@"no hittable target remains rejected");
 check([diagnostic[@"lookups"][0][@"reason"] isEqual:@"not_hittable"],@"no-hit lookup preserves detailed reason");
 NSLog(@"source tree tests passed");
 } return 0; }

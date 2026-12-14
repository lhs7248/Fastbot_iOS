#import "FBExplorationGraph.h"
#import "FBTreeAdapter.h"

static NSDictionary *page(NSString *title, NSString *row, NSString *exitID) {
    NSArray *children = @[
        @{@"kind":@"staticText",@"frame":@[@90,@44,@140,@35],@"label":title},
        @{@"kind":@"cell",@"frame":@[@10,@120,@260,@34],@"label":row},
        @{@"kind":@"button",@"frame":@[@10,@180,@55,@36],@"identifier":exitID,@"label":@"Next"}
    ];
    return [FBTreeAdapter pageFromSnapshot:@{@"kind":@"other",@"frame":@[@0,@0,@320,@640],@"children":children} bundleID:@"sample"];
}
static NSDictionary *tab(NSString *name, BOOL selected, int x) {
    return @{@"entryToken":name,@"navigationTabID":name,@"navigationSelected":@(selected),@"clickable":@YES,
             @"bounds":@[@(x),@500,@(x+40),@540],@"originalBounds":@[@(x),@500,@(x+40),@540]};
}
static NSDictionary *root(NSString *name, BOOL third) {
    NSMutableArray *items = [@[tab(@"a",[name isEqual:@"a"],0),tab(@"b",[name isEqual:@"b"],60)] mutableCopy];
    if (third) [items addObject:tab(@"c",NO,120)];
    return @{@"structureToken":name,@"instanceToken":@"one",@"candidates":items};
}
static NSDictionary *click(int x) {
    return @{@"act":@"CLICK",@"pos":@[@(x),@500,@(x+40),@540]};
}
int main(void) {
    @autoreleasepool {
        NSDictionary *one = page(@"Items 1",@"A",@"next"), *two = page(@"Items 2",@"B",@"next");
        NSCAssert([one[@"structureToken"] isEqual:two[@"structureToken"]], @"records must merge");
        NSCAssert(![one[@"instanceToken"] isEqual:two[@"instanceToken"]], @"instances must differ");
        NSCAssert(![one[@"structureToken"] isEqual:page(@"Items 1",@"A",@"edit")[@"structureToken"]], @"different exits");
        NSCAssert(![one[@"structureToken"] isEqual:page(@"Reports",@"A",@"next")[@"structureToken"]], @"different headers");
        FBExplorationGraph *ambiguousGraph=[[FBExplorationGraph alloc] initWithPolicy:@"adaptive" history:nil];
        NSMutableDictionary *both=[root(@"a",NO) mutableCopy];
        both[@"candidates"]=@[tab(@"a",YES,0),tab(@"b",YES,60)];
        [ambiguousGraph observe:both blocked:@[] time:0];
        NSCAssert([ambiguousGraph.summary[@"reachedTabs"] isEqual:@0],@"multiple selections cannot prove arrival");
        FBExplorationGraph *modules = [[FBExplorationGraph alloc] initWithPolicy:@"shadow" history:nil];
        NSMutableDictionary *moduleRoot = [root(@"a",NO) mutableCopy];
        NSDictionary *moduleEntry = @{@"entryToken":@"module",@"clickable":@YES,
            @"bounds":@[@120,@500,@160,@540],@"originalBounds":@[@120,@500,@160,@540]};
        moduleRoot[@"candidates"] = [moduleRoot[@"candidates"] arrayByAddingObject:moduleEntry];
        [modules observe:moduleRoot blocked:@[] time:0];
        [modules record:click(120) executed:NO reason:@"rejected" time:1 planned:NO];
        [modules observe:one blocked:@[] time:2];
        NSCAssert([modules.summary[@"moduleAnchors"] isEqual:@0], @"rejection cannot add a module");
        [modules observe:moduleRoot blocked:@[] time:3];
        [modules record:click(120) executed:YES reason:@"" time:4 planned:NO];
        [modules observe:one blocked:@[] time:5];
        NSCAssert([modules.summary[@"moduleAnchors"] isEqual:@1], @"confirmed root to distinct header");
        [modules observe:moduleRoot blocked:@[] time:6];
        [modules record:click(120) executed:YES reason:@"" time:7 planned:NO];
        [modules observe:two blocked:@[] time:8];
        NSCAssert([modules.summary[@"moduleAnchors"] isEqual:@1], @"different instances must not inflate module anchors");
        [modules observe:moduleRoot blocked:@[] time:9];
        [modules record:@{@"act":@"RESTART"} executed:YES reason:@"" time:10 planned:NO];
        NSDictionary *afterRestart = [modules observe:one blocked:@[] time:11];
        NSCAssert(![afterRestart[@"region"] isEqual:@"a"], @"restart cannot automatically inherit the previous region");
        NSCAssert(![afterRestart[@"confirmedEntry"] length], @"restart cannot form a business edge");
        FBExplorationGraph *familyGraph = [[FBExplorationGraph alloc] initWithPolicy:@"shadow" history:nil];
        NSMutableDictionary *rowA=[moduleEntry mutableCopy]; rowA[@"recordFamilyToken"]=@"family";
        NSMutableDictionary *rowB=[moduleEntry mutableCopy]; rowB[@"entryToken"]=@"record-b"; rowB[@"recordFamilyToken"]=@"family";
        rowB[@"bounds"]=rowB[@"originalBounds"]=@[@180,@500,@220,@540];
        NSDictionary *rowPage=@{@"structureToken":@"records",@"instanceToken":@"one",@"activityKey":@"sample/header/Records",@"candidates":@[rowA,rowB]};
        NSDictionary *rowFrame=[familyGraph observe:rowPage blocked:@[] time:0];
        NSCAssert([rowFrame[@"added"] isEqual:@2] && [rowFrame[@"addedFamilies"] isEqual:@1], @"two exact operations one family");
        [familyGraph record:click(120) executed:NO reason:@"rejected" time:1 planned:NO];
        [familyGraph observe:rowPage blocked:@[] time:2];
        NSCAssert([familyGraph.summary[@"reachedFamilies"] isEqual:@0], @"rejection cannot cover a family");
        [familyGraph record:click(180) executed:YES reason:@"" time:3 planned:NO];
        [familyGraph observe:one blocked:@[] time:4];
        NSCAssert([familyGraph.summary[@"reachedFamilies"] isEqual:@1] && [familyGraph.summary[@"edges"] isEqual:@1], @"confirmed exact action may cover a family once");
        FBExplorationGraph *scrollGraph = [[FBExplorationGraph alloc] initWithPolicy:@"shadow" history:nil];
        NSMutableDictionary *list = [root(@"a",NO) mutableCopy];
        NSDictionary *scroll = @{@"entryToken":@"list",@"scrollable":@YES,@"scrollDirections":@[@"SCROLL_TOP_DOWN"],
                                 @"bounds":@[@0,@100,@300,@450],@"originalBounds":@[@0,@100,@300,@450]};
        NSMutableDictionary *rowWithScroll=[rowPage mutableCopy];
        rowWithScroll[@"candidates"]=@[rowA,rowB,scroll];
        NSDictionary *familyPlan=[familyGraph observe:rowWithScroll blocked:@[] time:5][@"plan"];
        NSCAssert([familyPlan[@"reachableFamilies"] isEqual:@2] && [familyPlan[@"unreachedFamilies"] isEqual:@1], @"area score counts families, not repeated rows");
        NSCAssert(fabs([familyPlan[@"U"] doubleValue]-.5)<.00001, @"unreached ratio uses deduplicated families");
        NSCAssert([familyPlan[@"rank"] isEqual:familyPlan[@"score"]], @"regional score uses normalized UCB for passive and active policies");
        FBExplorationGraph *tabFamilyGraph = [[FBExplorationGraph alloc] initWithPolicy:@"shadow" history:nil];
        NSMutableDictionary *tabLayout = [root(@"a",NO) mutableCopy];
        [tabFamilyGraph observe:tabLayout blocked:@[] time:0];
        NSCAssert([tabFamilyGraph.recommendation[@"targetArea"] isEqual:@"b"], @"unvisited Tab score belongs to its destination region");
        NSCAssert([tabFamilyGraph.recommendation[@"tabNoveltyBonus"] doubleValue] > 0, @"verified undiscovered destination gets the breadth bonus");
        tabLayout[@"structureToken"]=@"a-other-layout";
        NSDictionary *tabLayoutEvent=[tabFamilyGraph observe:tabLayout blocked:@[] time:1];
        NSCAssert([tabLayoutEvent[@"added"] isEqual:@1] && [tabLayoutEvent[@"addedFamilies"] isEqual:@0], @"one tab family survives source layout changes");
        [tabFamilyGraph record:click(60) executed:NO reason:@"rejected" time:2 planned:YES];
        tabLayout[@"structureToken"]=@"a-third-layout";
        [tabFamilyGraph observe:tabLayout blocked:@[] time:3];
        [tabFamilyGraph record:click(60) executed:NO reason:@"rejected" time:4 planned:YES];
        tabLayout[@"structureToken"]=@"a-fourth-layout";
        [tabFamilyGraph observe:tabLayout blocked:@[] time:5];
        NSCAssert(!tabFamilyGraph.recommendation, @"two failed logical Tab attempts cool down across layouts");
        [tabFamilyGraph observe:tabLayout blocked:@[] time:50];
        NSCAssert(tabFamilyGraph.recommendation, @"logical Tab cooldown expires");
        list[@"candidates"] = [list[@"candidates"] arrayByAddingObject:scroll];
        [scrollGraph observe:list blocked:@[] time:0];
        [scrollGraph record:@{@"act":@"SCROLL_TOP_DOWN",@"pos":scroll[@"bounds"]} executed:YES reason:@"" time:1 planned:NO];
        list[@"candidates"] = [list[@"candidates"] arrayByAddingObject:tab(@"new-row",NO,120)];
        [scrollGraph observe:list blocked:@[] time:2];
        NSCAssert([scrollGraph.summary[@"reached"] integerValue] == 1 && ![scrollGraph.summary[@"edges"] integerValue], @"same-scene discovery is not a transition");
        FBExplorationGraph *localReuse = [[FBExplorationGraph alloc] initWithPolicy:@"frontier" history:nil];
        NSMutableDictionary *local = [@{@"structureToken":@"local",@"instanceToken":@"one",@"activityKey":@"sample/header/List", @"candidates":@[scroll,moduleEntry]} mutableCopy];
        [localReuse observe:local blocked:@[] time:0];
        NSCAssert(![localReuse maskForPlanWithAllowedExclusions:@[]], @"untested local click must retain native Reuse selection");
        NSCAssert([localReuse.selectionReason isEqual:@"reuse_untried_local"], @"deferred global decision is explainable");
        [localReuse record:click(120) executed:YES reason:@"" time:1 planned:NO];
        [localReuse observe:local blocked:@[] time:2];
        NSCAssert([localReuse maskForPlanWithAllowedExclusions:@[]], @"allow novel discovery scroll after local click tried");
        NSCAssert([localReuse.selectionReason isEqual:@"applied"], @"applied plan is logged");
        [localReuse record:@{@"act":@"SCROLL_TOP_DOWN",@"pos":scroll[@"bounds"]} executed:YES reason:@"" time:3 planned:YES];
        [localReuse observe:local blocked:@[] time:4];
        NSCAssert(![localReuse maskForPlanWithAllowedExclusions:@[]], @"failed discovery scroll cannot immediately force another attempt");
        NSCAssert([localReuse.selectionReason isEqual:@"repeat_scroll"], @"failed scroll deferral is explainable");
        FBExplorationGraph *adaptive = [[FBExplorationGraph alloc] initWithPolicy:@"adaptive" history:nil];
        NSDictionary *initial = [adaptive observe:root(@"a",NO) blocked:@[] time:0];
        NSCAssert([initial[@"stage"] isEqual:@"initial"] && [initial[@"allocation"] isEqual:@"breadth"], @"initial breadth");
        for (int window=1; window<=4; ++window) {
            [adaptive record:click(60) executed:YES reason:@"" time:window*300-1 planned:NO];
            NSDictionary *event = [adaptive observe:root(@"a",NO) blocked:@[] time:window*300];
            NSCAssert([event[@"phase"] isEqual:window==4 ? @"pressure" : @"explore"], @"three low-growth windows");
            NSCAssert([event[@"stage"] isEqual:window==4 ? @"saturated" : @"growth"], @"stage transition");
        }
        NSDictionary *fresh = [adaptive observe:root(@"a",YES) blocked:@[] time:1201];
        NSCAssert([fresh[@"phase"] isEqual:@"explore"], @"new frontier restores breadth");
        NSCAssert([fresh[@"stage"] isEqual:@"growth"], @"new frontier returns to growth");
        FBExplorationGraph *allocation = [[FBExplorationGraph alloc] initWithPolicy:@"adaptive" history:nil];
        [allocation observe:root(@"a",NO) blocked:@[] time:0];
        NSCAssert([[[allocation observe:root(@"a",NO) blocked:@[] time:211] objectForKey:@"allocation"] isEqual:@"depth"], @"initial depth interval");
        NSCAssert([[[allocation observe:root(@"a",NO) blocked:@[] time:286] objectForKey:@"allocation"] isEqual:@"pressure"], @"initial pressure interval");
        for (NSString *policy in @[@"shadow",@"frontier",@"adaptive"]) {
            FBExplorationGraph *g = [[FBExplorationGraph alloc] initWithPolicy:policy history:nil];
            [g observe:root(@"a",YES) blocked:@[] time:0];
            NSCAssert(([g maskForPlanWithAllowedExclusions:@[]] == nil) == [policy isEqual:@"shadow"], @"passive mode");
            [g record:click(60) executed:NO reason:@"rejected" time:1 planned:NO];
            [g observe:root(@"b",NO) blocked:@[] time:2];
            NSCAssert(![g.summary[@"edges"] integerValue], @"rejection cannot become an edge");
            [g record:click(0) executed:YES reason:@"" time:3 planned:NO];
            [g invalidate];
            [g observe:root(@"a",YES) blocked:@[] time:4];
            NSCAssert(![g.summary[@"edges"] integerValue], @"interrupted pending");
            [g record:click(60) executed:YES reason:@"" time:5 planned:NO];
            [g observe:root(@"b",NO) blocked:@[] time:6];
            [g record:click(0) executed:YES reason:@"" time:7 planned:NO];
            [g observe:root(@"a",YES) blocked:@[] time:8];
            [g observe:root(@"b",NO) blocked:@[] time:9];
            NSCAssert([g.summary[@"edges"] integerValue] == 2 && [g.summary[@"outcomes"][@"confirmed"] integerValue]==2, @"settle once");
            NSCAssert([g.recommendation[@"path"] count] == 1, @"plan through verified root to untried tab");
            NSCAssert(![g maskForPlanWithAllowedExclusions:@[click(0)]], @"honor restrictions");
            [g record:click(0) executed:YES reason:@"" time:10 planned:YES];
            [g observe:root(@"b",NO) blocked:@[] time:11];
            [g record:click(0) executed:NO reason:@"rejected" time:12 planned:YES];
            [g observe:root(@"b",NO) blocked:@[] time:13];
            NSCAssert(!g.recommendation, @"repeated failure cools route");
            [g observe:root(@"b",NO) blocked:@[] time:60];
            NSCAssert(g.recommendation, @"cooldown expires");
        }
    }
    return 0;
}

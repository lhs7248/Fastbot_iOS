#import <Foundation/Foundation.h>
#import "FBExplorationGuard.h"
@interface FBExplorationGuard (RevisitTest)
- (NSArray *)preferredExclusionsForCandidates:(NSArray *)candidates labels:(NSArray *)labels reviewedBack:(NSDictionary *)reviewedBack;
@end
#define C(...) do{if(!(__VA_ARGS__)){NSLog(@"FAIL %d",__LINE__);return 1;}}while(0)

static int checkReturnWithUntriedScroll(void) {
    FBExplorationGuard *guard = [FBExplorationGuard new];
    NSDictionary *arrow = @{@"recognition":@"inferred_header_back", @"clickable":@YES,
                            @"bounds":@[@8.3,@48.3,@28.3,@91]};
    NSDictionary *filter = @{@"label":@"筛选", @"clickable":@YES,
                             @"bounds":@[@328,@138,@374,@183]};
    NSDictionary *scroll = @{@"scrollable":@YES, @"bounds":@[@0,@229,@97,@752]};
    NSArray *candidates = @[arrow,filter,scroll];
    NSDictionary *page = @{@"activityKey":@"app/header/库存查询", @"pageKey":@"stock",
                           @"candidates":candidates};
    NSDictionary *back = @{@"act":@"BACK"};
    NSDictionary *arrowClick = @{@"act":@"CLICK", @"pos":@[@8,@48,@28,@91]};
    NSDictionary *filterClick = @{@"act":@"CLICK", @"pos":filter[@"bounds"]};
    NSDictionary *scrollDown = @{@"act":@"SCROLL_TOP_DOWN", @"pos":scroll[@"bounds"]};

    [guard observePage:page inputVisible:NO];
    NSArray *excluded = [guard selectionExclusionsForCandidates:candidates];
    C([excluded containsObject:back]);
    C([excluded containsObject:arrowClick]);

    [guard recordAction:filterClick executed:YES reason:@""];
    [guard observePage:@{@"activityKey":page[@"activityKey"], @"pageKey":@"filter",
                         @"candidates":@[]} inputVisible:NO];
    [guard observePage:@{@"activityKey":page[@"activityKey"], @"pageKey":@"stock-after-filter",
                         @"candidates":candidates} inputVisible:NO];
    excluded = [guard selectionExclusionsForCandidates:candidates];
    if ([excluded containsObject:back] || [excluded containsObject:arrowClick]) {
        NSLog(@"Untried scrolling still excludes the reviewed return action after the filter was explored");
        return 1;
    }
    C([excluded containsObject:filterClick]);
    C(![excluded containsObject:scrollDown]);
    return 0;
}


static int checkPreferredRouteRespectsPermanentBlocks(void) {
    FBExplorationGuard *guard = [FBExplorationGuard new];
    if (![guard respondsToSelector:@selector(preferredExclusionsForCandidates:labels:reviewedBack:)]) {
        NSLog(@"FAIL: learned routes cannot be preferred for a verified revisit");
        return 1;
    }
    NSDictionary *product = @{@"label":@"Product records",@"clickable":@YES,@"bounds":@[@25,@267,@93,@333]};
    NSDictionary *arrow = @{@"recognition":@"inferred_header_back",@"clickable":@YES,@"bounds":@[@8,@48,@28,@91]};
    NSDictionary *list = @{@"scrollable":@YES,@"bounds":@[@0,@92,@390,@844]};
    NSArray *candidates = @[product,arrow,list];
    NSDictionary *catalogue = @{@"activityKey":@"app/header/Catalogue",@"pageKey":@"catalogue",@"candidates":candidates};
    NSDictionary *detail = @{@"activityKey":@"app/header/Product records",@"pageKey":@"product",@"candidates":@[]};
    NSDictionary *entry = @{@"act":@"CLICK",@"pos":product[@"bounds"]};
    NSDictionary *back = @{@"act":@"BACK"};
    NSDictionary *scroll = @{@"act":@"SCROLL_BOTTOM_UP",@"pos":list[@"bounds"]};
    for (NSUInteger i=0;i<2;i++) {
        [guard observePage:catalogue inputVisible:NO];
        [guard recordAction:entry executed:YES reason:@""];
        [guard observePage:detail inputVisible:NO];
    }
    [guard observePage:catalogue inputVisible:NO];
    C([[guard exclusionsForCandidates:candidates] containsObject:entry]);
    NSArray *preferred = [guard preferredExclusionsForCandidates:candidates labels:@[@"Product records"] reviewedBack:nil];
    C(preferred && ![preferred containsObject:entry] && [preferred containsObject:back] && [preferred containsObject:scroll]);
    preferred = [guard preferredExclusionsForCandidates:candidates labels:@[] reviewedBack:arrow];
    C(preferred && ![preferred containsObject:back] && [preferred containsObject:entry] && [preferred containsObject:scroll]);
    [guard recordAction:entry executed:NO reason:@"readonly_fresh_snapshot_rejected"];
    C(![guard preferredExclusionsForCandidates:candidates labels:@[@"Product records"] reviewedBack:nil]);
    C([[guard exclusionsForCandidates:candidates] containsObject:entry]);
    [guard recordAction:back executed:NO reason:@"readonly_fresh_snapshot_rejected"];
    C(![guard preferredExclusionsForCandidates:candidates labels:@[] reviewedBack:arrow]);
    return 0;
}

static double denseCost(NSUInteger count) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSUInteger i=0; i<count; ++i) {
        [items addObject:@{@"label":[NSString stringWithFormat:@"Row %lu",(unsigned long)i],
                           @"clickable":@YES,@"bounds":@[@10,@(10+i*2),@80,@(12+i*2)]}];
    }
    FBExplorationGuard *guard = [FBExplorationGuard new];
    [guard observePage:@{@"activityKey":@"app/header/List",@"pageKey":@"dense",@"candidates":items} inputVisible:NO];
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    NSArray *excluded = [guard exclusionsForCandidates:items];
    NSCAssert(!excluded.count,@"fresh dense candidates are not blocked");
    return NSProcessInfo.processInfo.systemUptime-start;
}

int main(){@autoreleasepool{
 FBExplorationGuard *g=[FBExplorationGuard new];
 NSDictionary *(^candidate)(NSString*,int)=^NSDictionary*(NSString*n,int y){return @{@"label":n,@"clickable":@YES,@"bounds":@[@10,@(y),@110,@(y+40)]};};
 NSDictionary *(^page)(NSString*,int)=^NSDictionary*(NSString*k,int y){return @{@"activityKey":@"app/header/Catalogue",@"pageKey":k,@"candidates":@[candidate(@"Stock",y),candidate(@"Supplier",y+80)]};};
 for(int i=0;i<2;i++){
 NSDictionary*p=page(@"layout1",100);[g observePage:p inputVisible:NO];
 [g recordAction:@{@"act":@"CLICK",@"pos":p[@"candidates"][0][@"bounds"]} executed:YES reason:@""];
 [g observePage:@{@"activityKey":@"app/header/Stock",@"pageKey":@"stock",@"candidates":@[]} inputVisible:NO];
 }
 NSDictionary*p=page(@"layout2",120);[g observePage:p inputVisible:NO];
 NSArray*ex=[g selectionExclusionsForCandidates:p[@"candidates"]];
 C([ex containsObject:@{@"act":@"CLICK",@"pos":p[@"candidates"][0][@"bounds"]}]);
 C(![ex containsObject:@{@"act":@"CLICK",@"pos":p[@"candidates"][1][@"bounds"]}]);
 C([ex containsObject:@{@"act":@"BACK"}]);
 if (checkReturnWithUntriedScroll() || checkPreferredRouteRespectsPermanentBlocks()) return 1;
 double small=MIN(denseCost(150),denseCost(150));
 double large=MIN(denseCost(750),denseCost(750));
 NSLog(@"dense semantic lookup: 150=%.3fms 750=%.3fms",small*1000,large*1000);
 C(large < MAX(.10,small*12));
 NSLog(@"semantic tests passed");
}return 0;}

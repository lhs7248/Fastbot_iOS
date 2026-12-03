#import <Foundation/Foundation.h>
#import "FBExplorationGuard.h"
#define CHECK(...) do {if(!(__VA_ARGS__)){NSLog(@"FAIL scroll line %d",__LINE__);return 1;}}while(0)
int main(){@autoreleasepool{
 FBExplorationGuard *g=[FBExplorationGuard new];
 NSArray *bounds=@[@0,@100,@390,@800];
 NSDictionary *c=@{@"bounds":bounds,@"scrollable":@YES,@"scrollDirections":@[@"SCROLL_TOP_DOWN",@"SCROLL_BOTTOM_UP"]};
 NSDictionary *(^page)(NSString *)=^NSDictionary *(NSString *key){return @{@"activityKey":@"app/header/Catalogue",@"pageKey":key,@"candidates":@[c]};};
 [g observePage:page(@"top") inputVisible:NO];
 [g recordAction:@{@"act":@"SCROLL_BOTTOM_UP",@"pos":bounds} executed:YES reason:@""];
 [g observePage:page(@"middle") inputVisible:NO];
 NSArray *ex=[g selectionExclusionsForCandidates:@[c]];
 CHECK([ex filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"act == %@",@"SCROLL_TOP_DOWN"]].count==1);
 CHECK([ex filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"act == %@",@"SCROLL_BOTTOM_UP"]].count==0);
 [g recordAction:@{@"act":@"SCROLL_BOTTOM_UP",@"pos":bounds} executed:YES reason:@""];
 [g observePage:page(@"middle") inputVisible:NO];
 CHECK(![[g selectionExclusionsForCandidates:@[c]] containsObject:@{@"act":@"SCROLL_TOP_DOWN",@"pos":bounds}]); // only undeclared horizontal axes; reverse available after no effect
 NSLog(@"scroll continuation tests passed");
}return 0;}

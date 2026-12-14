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
 // A failed forward action is deferred, never made permanently unavailable.
 NSDictionary *down=@{@"act":@"SCROLL_BOTTOM_UP",@"pos":bounds};
 NSDictionary *up=@{@"act":@"SCROLL_TOP_DOWN",@"pos":bounds};
 CHECK(![[g forwardSelectionExclusionsForCandidates:@[c]] containsObject:down]);
 g.nativePriorityEnabled=YES;
 NSArray *mask=[g forwardSelectionExclusionsForCandidates:@[c]];
 CHECK(g.deferredRetryCount==1 && [mask containsObject:down] && ![mask containsObject:up]);
 CHECK(![[g exclusionsForCandidates:@[c]] containsObject:down]);
 [g recordAction:up executed:NO reason:@"no_hittable_target"];
 mask=[g forwardSelectionExclusionsForCandidates:@[c]];
 CHECK(g.deferredRetryCount==0 && ![mask containsObject:down] && ![mask containsObject:up]);
 [g observePage:page(@"fresh") inputVisible:NO];
 mask=[g forwardSelectionExclusionsForCandidates:@[c]];
 CHECK(g.deferredRetryCount==0 && ![mask containsObject:down] && ![mask containsObject:up]);
 NSDictionary *button=@{@"bounds":@[@10,@20,@90,@60],@"clickable":@YES};
 NSDictionary *tap=@{@"act":@"CLICK",@"pos":button[@"bounds"]};
 NSArray *mixed=@[button,c];
 [g observePage:@{@"pageKey":@"buttons",@"activityKey":@"app/buttons",@"candidates":mixed} inputVisible:NO];
 [g recordAction:tap executed:NO reason:@"no_hittable_target"];
 mask=[g forwardSelectionExclusionsForCandidates:mixed];
 CHECK([mask containsObject:tap] && ![mask containsObject:down]);
 CHECK(![[g forwardSelectionExclusionsForCandidates:@[button]] containsObject:tap]);
 FBExplorationGuard *adaptive=[FBExplorationGuard new];
 adaptive.adaptiveEnabled=YES;
 adaptive.nativePriorityEnabled=YES;
 NSDictionary *native=@{@"recognition":@"native_role",@"clickable":@YES,@"bounds":button[@"bounds"]};
 NSArray *choices=@[native,c];
 [adaptive observePage:@{@"pageKey":@"p",@"activityKey":@"example",@"candidates":choices} inputVisible:NO];
 mask=[adaptive forwardSelectionExclusionsForCandidates:choices];
 CHECK([mask containsObject:down] && [mask containsObject:up] && ![mask containsObject:tap]);
 [adaptive recordAction:tap executed:NO reason:@"no_hittable_target"];
 mask=[adaptive forwardSelectionExclusionsForCandidates:choices];
 CHECK(![mask containsObject:down] && ![mask containsObject:up]);
 FBExplorationGuard *hints=[FBExplorationGuard new]; hints.adaptiveEnabled=YES;
 NSMutableDictionary *scroll=[c mutableCopy]; scroll[@"overflowDirections"]=@[@"SCROLL_BOTTOM_UP"];
 NSMutableDictionary *header=[button mutableCopy];header[@"staticHeader"]=@YES;
 [hints observePage:page(@"start") inputVisible:NO];
 mask=[hints forwardSelectionExclusionsForCandidates:@[header,scroll]];
 CHECK([mask containsObject:tap] && [mask containsObject:up] && ![mask containsObject:down]);
 CHECK(![[hints forwardSelectionExclusionsForCandidates:@[button,header]] containsObject:tap]);
 CHECK(![[hints forwardSelectionExclusionsForCandidates:@[header]] containsObject:tap]);
 NSMutableArray *labels=[NSMutableArray array];
 for(int i=0;i<5;i++) [labels addObject:@{@"bounds":@[@0,@(200+i*50),@100,@(245+i*50)],@"clickable":@YES,@"recognition":@"inferred_label"}];
 [labels addObject:native];
 [adaptive observePage:@{@"pageKey":@"q",@"activityKey":@"example",@"candidates":labels} inputVisible:NO];
 NSDictionary *later=@{@"act":@"CLICK",@"pos":labels[4][@"bounds"]};
 for(int i=0;i<3;i++) {
     CHECK(![[adaptive exclusionsForCandidates:labels] containsObject:later]);
     [adaptive recordAction:@{@"act":@"CLICK",@"pos":labels[i][@"bounds"],@"coveredRole":@"inferred_label"} executed:NO reason:@"no_hittable_target"];
 }
 mask=[adaptive exclusionsForCandidates:labels];
 CHECK([mask containsObject:later] && ![mask containsObject:tap]);
 [adaptive recordAction:tap executed:YES reason:@"executed"];
 CHECK(![[adaptive exclusionsForCandidates:labels] containsObject:later]);
 FBExplorationGuard *boundary=[FBExplorationGuard new];
 boundary.adaptiveEnabled=YES;
 [boundary observePage:page(@"still") inputVisible:NO];
 [boundary recordAction:down executed:YES reason:@""];
 [boundary observePage:page(@"still") inputVisible:NO];
 CHECK(![boundary hasForwardActionForCandidates:@[c]]);
 scroll[@"overflowDirections"]=@[@"SCROLL_TOP_DOWN"];
 mask=[boundary exclusionsForCandidates:@[scroll]];
 CHECK(![mask containsObject:up] && [mask containsObject:down]);
 [boundary observePage:page(@"changed") inputVisible:NO];
 CHECK([boundary hasForwardActionForCandidates:@[c]]);
 NSLog(@"scroll continuation tests passed");
}return 0;}

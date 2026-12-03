#import <Foundation/Foundation.h>
#import "FBExplorationGuard.h"
int main(){@autoreleasepool{
 FBExplorationGuard *g=[FBExplorationGuard new];
 NSDictionary *c=@{@"bounds":@[@0,@100,@390,@700],@"scrollable":@YES,@"nativePath":@[@0,@1],@"type":@46};
 NSDictionary *(^page)(NSString*)=^NSDictionary*(NSString*k){return @{@"activityKey":@"app/header/Stock",@"pageKey":k,@"candidates":@[c]};};
 NSDictionary *a=@{@"act":@"SCROLL_TOP_DOWN",@"pos":c[@"bounds"]};
 for(NSString*k in @[@"layout1",@"layout2"]){[g observePage:page(k) inputVisible:NO];[g recordAction:a executed:YES reason:@""];[g observePage:page(k) inputVisible:NO];}
 [g observePage:page(@"layout3") inputVisible:NO];
 if(![[g exclusionsForCandidates:@[c]] containsObject:a]){NSLog(@"FAIL no effect lost across layouts");return 1;}
 NSLog(@"cross-layout no-effect tests passed");
}return 0;}

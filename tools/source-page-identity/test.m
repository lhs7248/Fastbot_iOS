#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
static NSDictionary*page(NSString*t){return @{@"kind":@"other",@"frame":@[@0,@0,@390,@844],@"children":@[@{@"kind":@"staticText",@"label":t,@"frame":@[@140,@50,@110,@30]}]};}
int main(){@autoreleasepool{NSString*a=[FBTreeAdapter pageFromSnapshot:page(@"Inventory") bundleID:@"app"][@"pageKey"];NSString*b=[FBTreeAdapter pageFromSnapshot:page(@"Suppliers") bundleID:@"app"][@"pageKey"];if([a isEqual:b]){NSLog(@"FAIL distinct titles share model page identity");return 1;}NSLog(@"semantic page identity passed");}return 0;}

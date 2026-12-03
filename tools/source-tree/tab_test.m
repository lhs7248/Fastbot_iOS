#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
int main(){@autoreleasepool{
 NSString *identity=nil;NSMutableSet *layouts=[NSMutableSet set];
 for(int i=0;i<3;i++){
 NSDictionary *raw=@{@"kind":@"application",@"frame":@[@0,@0,@390,@844],@"children":@[
 @{@"kind":@"button",@"type":@9,@"label":@"工作台",@"selected":@YES,@"enabled":@YES,@"frame":@[@80,@762,@74,@48]},
 @{@"kind":@"scrollView",@"identifier":[NSString stringWithFormat:@"layout-%d",i],@"frame":@[@0,@(100+i*20),@390,@(500-i*20)]}]};
 NSDictionary *page=[FBTreeAdapter pageFromSnapshot:raw bundleID:@"app"];
 if(identity && ![identity isEqual:page[@"activityKey"]])return 1;
 identity=page[@"activityKey"];[layouts addObject:page[@"pageKey"]];
 }
 if(![identity isEqual:@"app/tab/工作台"] || layouts.count<2)return 2;
 NSLog(@"tab identity tests passed");
}return 0;}

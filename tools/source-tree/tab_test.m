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
 NSDictionary *wrapped = @{@"kind":@"application", @"frame":@[@0,@0,@440,@956], @"children":@[
     @{@"kind":@"button", @"label":@"First", @"frame":@[@0,@50,@88,@44]},
     @{@"kind":@"tabBar", @"frame":@[@0,@873,@440,@83], @"children":@[
         @{@"kind":@"other", @"frame":@[@0,@827,@440,@129], @"children":@[
             @{@"kind":@"button", @"label":@"First", @"frame":@[@0,@827,@88,@95]},
             @{@"kind":@"button", @"label":@"Second", @"selected":@YES, @"frame":@[@88,@827,@88,@95]}
         ]}
     ]}
 ]};
 NSUInteger tagged = 0, selectedTabs = 0;
 for (NSDictionary *candidate in [FBTreeAdapter pageFromSnapshot:wrapped bundleID:@"app"][@"candidates"]) {
     if (!candidate[@"navigationTabID"]) continue;
     if ([candidate[@"bounds"][1] intValue] != 827) return 5;
     if (![candidate[@"navigationNativeBottomBar"] boolValue]) return 7;
     tagged++;
     if ([candidate[@"navigationSelected"] boolValue]) selectedTabs++;
 }
 if (tagged != 2 || selectedTabs != 1) return 6;
 NSDictionary *localBar = @{@"kind":@"application", @"frame":@[@0,@0,@440,@956], @"children":@[
     @{@"kind":@"other", @"frame":@[@0,@866,@440,@90], @"children":@[
         @{@"kind":@"button", @"label":@"Weekdays", @"selected":@YES, @"frame":@[@0,@866,@220,@60]},
         @{@"kind":@"button", @"label":@"Weekends", @"frame":@[@220,@866,@220,@60]}
     ]}
 ]};
 for (NSDictionary *candidate in [FBTreeAdapter pageFromSnapshot:localBar bundleID:@"app"][@"candidates"])
     if ([candidate[@"navigationNativeBottomBar"] boolValue]) return 8;
 NSString *fixture = NSProcessInfo.processInfo.environment[@"FASTBOT_TAB_REPLAY"];
 if (fixture.length) {
     NSData *data = [NSData dataWithContentsOfFile:fixture];
     NSDictionary *snapshot = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
     if (!snapshot) return 3;
     NSDictionary *page = [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"app"];
     NSMutableSet *labels = [NSMutableSet set];
     NSMutableArray *selected = [NSMutableArray array];
     for (NSDictionary *candidate in page[@"candidates"]) {
         if (!candidate[@"navigationTabID"]) continue;
         [labels addObject:candidate[@"label"]];
         if ([candidate[@"navigationSelected"] boolValue]) [selected addObject:candidate[@"label"]];
     }
     NSLog(@"archived Tab replay: labels=%@ selected=%@", labels, selected);
     if (![labels isEqualToSet:[NSSet setWithArray:@[@"工作",@"消息",@"万联",@"数据",@"更多"]]] ||
         ![selected isEqualToArray:@[@"数据"]]) return 4;
 }
 NSLog(@"tab identity tests passed");
}return 0;}

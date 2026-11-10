#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
#import "FBReadOnlyPolicy.h"
static void check(BOOL b,NSString*s){if(!b){NSLog(@"FAIL %@",s);exit(1);}}
static NSDictionary*N(NSString*label,NSString*kind,NSArray*frame,NSArray*children){return @{@"label":label,@"kind":kind,@"type":@9,@"frame":frame,@"children":children,@"enabled":@YES,@"identifier":@"",@"nativePath":@[label]};}
int main(int argc,const char**argv){@autoreleasepool{
 FBReadOnlyPolicy*p=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{@"FASTBOT_ALLOWED_LABELS":@"[\"筛选\",\"库存查询\",\"返回\"]",@"BUNDLEID":@"org.reactjs.native.example.xlb.test"}];
 NSArray*marks=@[N(@"仓库",@"staticText",@[@10,@200,@40,@20],@[]),N(@"库存数",@"staticText",@[@10,@260,@60,@20],@[]),N(@"商品单位",@"staticText",@[@10,@320,@80,@20],@[]),N(@"商品查询",@"staticText",@[@10,@380,@80,@20],@[]),N(@"重置",@"button",@[@10,@605,@85,@45],@[]),N(@"确定",@"button",@[@109,@605,@268,@45],@[])];
 NSDictionary*modal=N(@"",@"other",@[@0,@190,@390,@475],marks);
 NSDictionary*raw=N(@"",@"other",@[@0,@0,@390,@844],@[N(@"库存查询",@"staticText",@[@140,@50,@100,@30],@[]),N(@"筛选",@"button",@[@320,@130,@50,@40],@[]),modal]);
 NSDictionary*page=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:raw] bundleID:@"app"];
 for (NSDictionary *target in page[@"candidates"])
  check(![@[@"确定",@"重置"] containsObject:target[@"label"]],@"Inventory layout must not grant confirm or reset");
 if (argc > 1) {
  NSData *data=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
  NSDictionary *saved=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  NSArray *targets=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:saved[@"snapshot"]] bundleID:@"app"][@"candidates"];
  for (NSDictionary *target in targets)
   check(![@[@"确定",@"重置"] containsObject:target[@"label"]],@"Captured form cannot bypass read-only admission");
 }
 NSLog(@"filter scope passed");}return 0;}

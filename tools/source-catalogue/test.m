#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
int main(int argc,char**argv){@autoreleasepool{
 NSDictionary*raw=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:nil][@"snapshot"];
 FBReadOnlyPolicy*p=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_ALLOWED_LABELS":@"[\"库存查询\",\"筛选\",\"商品档案\",\"供应商管理\"]"}];
 NSDictionary*page=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:raw] bundleID:@"app"];BOOL vertical=NO;
 for(NSDictionary*c in page[@"candidates"]){if([c[@"label"] isEqual:@"编辑"]&&[c[@"clickable"] boolValue])return 2;if([c[@"scrollable"] boolValue]&&[c[@"bounds"][3] doubleValue]-[c[@"bounds"][1] doubleValue]>500){vertical=YES;if(![p allowsAction:@{@"act":@"SCROLL_BOTTOM_UP",@"pos":c[@"bounds"]} target:c inSnapshot:raw])return 3;}}
 if(!vertical){NSLog(@"FAIL catalogue vertical scroll unavailable");return 1;}NSLog(@"catalogue readonly scroll passed");}return 0;}

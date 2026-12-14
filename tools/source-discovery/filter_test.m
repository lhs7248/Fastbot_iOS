#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
#define CHECK(v) do{if(!(v)){NSLog(@"FAIL filter line %d",__LINE__);return 1;}}while(0)
int main(int argc,const char **argv){@autoreleasepool{
 NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:nil];
 NSDictionary *profile=@{@"version":@1,@"modules":@[@{@"entry":@"组织商品查询",@"header":@"商品查询"}],@"catalogue_tabs":@[],@"filters":@[@{@"header":@"商品查询",@"entry_label":@"筛选",@"required_labels":@[@"商品属性, 停购, 新品, 停售, 必卖品, 前台折扣, 前台议价",@"排序, 建档时间, 商品名称"],@"apply_label":@"确定"}]};
 NSDictionary *env=@{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_ALLOWED_LABELS":@"[\"商品档案\",\"库存查询\",\"筛选\",\"组织商品查询\",\"商品查询\"]",@"FASTBOT_BUSINESS_ENDURANCE":@"1",@"FASTBOT_PRESERVE_PROCESS":@"1",@"FASTBOT_DISCOVERY_PROFILE":[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:profile options:0 error:nil] encoding:NSUTF8StringEncoding]};
 FBReadOnlyPolicy *p=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];CHECK(p.valid);
 NSDictionary *page=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:snapshot] bundleID:env[@"BUNDLEID"]];
 NSArray *c=page[@"candidates"];CHECK(c.count==1);CHECK([c[0][@"label"] isEqual:@"确定"]);CHECK([c[0][@"reviewedFilterApply"] boolValue]);
 [p knownContextExpired:page atTime:0];CHECK([[p revisitPreferenceForPage:page][@"labels"] isEqual:@[@"确定"]]);
 NSDictionary *click=@{@"act":@"CLICK",@"pos":c[0][@"bounds"]};CHECK([p allowsAction:click target:c[0] inSnapshot:snapshot]);
 [p recordExecutedAction:click target:c[0] page:page];
 [p knownContextExpired:page atTime:1];CHECK([[p progressEvidence][@"verifiedWorkloadActions"] isEqual:@0]);
 NSMutableDictionary *result=[page mutableCopy];result[@"candidates"]=@[];result[@"scrollRecords"]=@{@[@1]:[NSSet setWithObject:@"SKU1"]};
 [p knownContextExpired:result atTime:2];CHECK([[p progressEvidence][@"verifiedFilterResults"] isEqual:@1]);
 CHECK([[[p progressEvidence][@"observation"] objectForKey:@"interactionType"] isEqual:@"query_result"]);
 // No generic confirm authorization escapes this captured query scope.
 NSDictionary *other=@{@"kind":@"application",@"enabled":@YES,@"frame":@[@0,@0,@390,@844],@"children":@[@{@"kind":@"button",@"enabled":@YES,@"label":@"确定",@"frame":@[@109,@371,@268,@45]}]};
 CHECK(![p allowsAction:click target:c[0] inSnapshot:other]);
 NSLog(@"captured filter scope regression passed");return 0;
}}

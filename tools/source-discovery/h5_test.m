#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
#define CHECK(v) do{if(!(v)){NSLog(@"FAIL H5 line %d",__LINE__);return 1;}}while(0)
static FBReadOnlyPolicy *policy(BOOL reviewed){
 NSMutableDictionary *profile=[@{@"version":@1,@"modules":@[@{@"entry":@"日销数据分析",@"header":@"日销数据分析"}],@"catalogue_tabs":@[]} mutableCopy];
 if(reviewed)profile[@"native_header_back"]=@[@"日销数据分析"];
 return [[FBReadOnlyPolicy alloc]initWithEnvironment:@{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_ALLOWED_LABELS":@"[\"商品档案\",\"库存查询\",\"筛选\",\"日销数据分析\"]",@"FASTBOT_BUSINESS_ENDURANCE":@"1",@"FASTBOT_PRESERVE_PROCESS":@"1",@"FASTBOT_DISCOVERY_PROFILE":[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:profile options:0 error:nil] encoding:NSUTF8StringEncoding]}];
}
static NSArray *backs(FBReadOnlyPolicy *p,NSDictionary *snapshot){NSDictionary *page=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:snapshot] bundleID:@"org.reactjs.native.example.xlb.test"];return [page[@"candidates"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"recognition == %@",@"inferred_header_back"]];}
int main(int argc,const char **argv){@autoreleasepool{
 NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:NSJSONReadingMutableContainers error:nil];
 FBReadOnlyPolicy *p=policy(YES);CHECK(p.valid);NSArray *c=backs(p,snapshot);CHECK(c.count==1);CHECK([c[0][@"reviewedNavigationLeadingIcon"] boolValue]);
 CHECK(([p allowsAction:@{@"act":@"CLICK",@"pos":c[0][@"bounds"]} target:c[0] inSnapshot:snapshot]));
 CHECK(backs(policy(NO),snapshot).count==0);
 // A second anonymous header control is ambiguous and must fail closed.
 NSMutableArray *stack=[NSMutableArray arrayWithObject:snapshot];BOOL duplicated=NO;
 while(stack.count){NSMutableDictionary *n=stack.lastObject;[stack removeLastObject];NSMutableArray *children=n[@"children"];
  for(NSDictionary *child in [children copy]){NSArray *f=child[@"frame"];if([child[@"kind"] isEqual:@"button"]&&[child[@"label"] length]==0&&f.count==4&&[f[0] doubleValue]==12&&[f[1] doubleValue]==57){[children addObject:[child mutableCopy]];duplicated=YES;break;}}
  if(duplicated)break;[stack addObjectsFromArray:children ?: @[]];
 }
 CHECK(duplicated);CHECK(backs(p,snapshot).count==0);
 NSLog(@"captured H5 scoped navigation regression passed");return 0;
}}

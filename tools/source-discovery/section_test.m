#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
#define CHECK(v) do{if(!(v)){NSLog(@"FAIL section line %d",__LINE__);return 1;}}while(0)
int main(int argc,const char **argv){@autoreleasepool{
 NSMutableDictionary *raw=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:NSJSONReadingMutableContainers error:nil];
 NSMutableArray *stack=[NSMutableArray arrayWithObject:raw];NSUInteger tiles=0;
 while(stack.count){NSMutableDictionary *n=stack.lastObject;[stack removeLastObject];NSArray *f=n[@"frame"];
  if([n[@"kind"] isEqual:@"other"] && [n[@"label"] isEqual:@"库存查询"] && [f[2] doubleValue]>60){n[@"frame"]=@[@24,@(200+100*tiles),@68,@66];tiles++;}
  [stack addObjectsFromArray:n[@"children"] ?: @[]];
 }
 CHECK(tiles==3);
 NSDictionary *profile=@{@"version":@1,@"modules":@[@{@"entry":@"库存查询",@"header":@"库存查询",@"section":@"进销存"}],@"catalogue_tabs":@[@"进销存"]};
 FBReadOnlyPolicy *p=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_ALLOWED_LABELS":@"[\"商品档案\",\"库存查询\",\"筛选\",\"进销存\"]",@"FASTBOT_BUSINESS_ENDURANCE":@"1",@"FASTBOT_PRESERVE_PROCESS":@"1",@"FASTBOT_DISCOVERY_PROFILE":[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:profile options:0 error:nil] encoding:NSUTF8StringEncoding]}];
 CHECK(p.valid);
 NSDictionary *page=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:raw] bundleID:@"org.reactjs.native.example.xlb.test"];
 NSArray *c=[page[@"candidates"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"label == %@ AND clickable == YES",@"库存查询"]];
 CHECK(c.count==1);CHECK([c[0][@"catalogueSection"] isEqual:@"进销存"]);
 CHECK(([p allowsAction:@{@"act":@"CLICK",@"pos":c[0][@"bounds"]} target:c[0] inSnapshot:raw]));
 NSLog(@"duplicate catalogue label section regression passed");return 0;
}}

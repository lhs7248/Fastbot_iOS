#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
static void ck(BOOL x,NSString*s){if(!x){NSLog(@"FAIL %@",s);exit(1);}}
static NSDictionary*N(NSString*l,NSString*k,NSArray*f,NSArray*c){return @{@"label":l,@"identifier":@"",@"type":[k isEqual:@"staticText"]?@48:@1,@"kind":k,@"frame":f,@"enabled":@YES,@"children":c,@"nativePath":@[l]};}
int main(){@autoreleasepool{
FBReadOnlyPolicy*p=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_ALLOWED_LABELS":@"[\"库存查询\",\"筛选\",\"返回\",\"全部\"]"}];
NSDictionary*raw=N(@"",@"other",@[@0,@0,@390,@844],@[N(@"",@"other",@[@8,@48,@20,@43],@[]),N(@"库存查询",@"staticText",@[@146,@56,@77,@27],@[]),N(@"全部",@"staticText",@[@20,@200,@60,@30],@[])]);
NSDictionary*page=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:raw] bundleID:@"app"];BOOL back=NO,all=NO;
for(NSDictionary*c in page[@"candidates"]){ck(![c[@"label"] isEqual:@"库存查询"],@"centered page title is not a business action");if([c[@"recognition"] isEqual:@"inferred_header_back"]){back=YES;ck([p allowsAction:@{@"act":@"CLICK",@"pos":c[@"bounds"]} target:c inSnapshot:raw],@"reviewed narrow back is fresh validated");}if([c[@"label"] isEqual:@"全部"])all=YES;}
for(NSDictionary*c in page[@"candidates"])if([c[@"recognition"] isEqual:@"inferred_header_back"]){
 ck([p allowsEdgeBackForTarget:c inSnapshot:raw],@"edge back requires reviewed fresh header");
 NSMutableDictionary*keyboard=[raw mutableCopy];keyboard[@"inputVisible"]=@YES;ck(![p allowsEdgeBackForTarget:c inSnapshot:keyboard],@"keyboard blocks edge gesture");
 NSDictionary*alert=N(@"",@"alert",@[@0,@0,@390,@844],raw[@"children"]);ck(![p allowsEdgeBackForTarget:c inSnapshot:alert],@"modal alert blocks edge gesture");
 FBReadOnlyPolicy*empty=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{}];ck(![empty allowsEdgeBackForTarget:c inSnapshot:raw],@"empty policy never grants edge back");
 NSDictionary*gone=N(@"",@"other",@[@0,@0,@390,@844],@[]);ck(![p allowsEdgeBackForTarget:c inSnapshot:gone],@"stale header cannot authorize gesture");
}
ck(back,@"20pt navigation arrow is available");ck(all,@"reviewed catalogue remains available");NSLog(@"navigation projection passed");}return 0;}

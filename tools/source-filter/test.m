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
 NSArray*c=page[@"candidates"];check(c.count==1,@"only reviewed filter apply, no obscured background");check([c[0][@"label"] isEqual:@"确定"],@"filter apply is scoped");
 check([p allowsAction:@{@"act":@"CLICK",@"pos":c[0][@"bounds"]} target:c[0] inSnapshot:raw],@"fresh filter apply admitted");
 NSDictionary*outside=N(@"确定",@"button",@[@109,@605,@268,@45],@[]);check([[[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:outside] bundleID:@"app"] objectForKey:@"candidates"] count]==0,@"generic confirm never allowed");
 if(argc>1){NSData*d=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];NSDictionary*saved=[NSJSONSerialization JSONObjectWithData:d options:0 error:nil];NSDictionary*real=[FBTreeAdapter pageFromSnapshot:[p projectSnapshot:saved[@"snapshot"]] bundleID:@"app"];check([real[@"candidates"] count]>0,@"real captured filter has legal exit");for(NSDictionary*x in real[@"candidates"])check(![x[@"label"] isEqual:@"筛选"]&&! [x[@"label"] isEqual:@"重置"],@"real background/reset excluded");}
 NSLog(@"filter scope passed");}return 0;}

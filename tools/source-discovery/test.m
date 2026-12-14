#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#define CHECK(v) do { if(!(v)){NSLog(@"FAIL discovery line %d: %s",__LINE__,#v);return 1;} }while(0)
static NSDictionary *page(NSString *title, NSArray *candidates) {return @{@"activityKey":[@"org.reactjs.native.example.xlb.test/header/" stringByAppendingString:title], @"candidates":candidates};}
static NSDictionary *candidate(NSString *label, BOOL entry) {return @{@"label":label,@"clickable":@YES,@"catalogueEntry":@(entry),@"enabled":@YES};}
int main(){@autoreleasepool{
 NSDictionary *profile=@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"},@{@"entry":@"库存查询",@"header":@"库存查询"},@{@"entry":@"供应商管理",@"header":@"供应商管理"}],@"catalogue_tabs":@[@"主数据"],@"page_actions":@[@{@"header":@"商品详情",@"labels":@[@"基础信息",@"体积重量"]}]};
 NSMutableDictionary *env=[@{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_ALLOWED_LABELS":@"[\"库存查询\",\"筛选\",\"商品档案\",\"供应商管理\",\"基础信息\",\"体积重量\",\"主数据\"]",@"FASTBOT_BUSINESS_ENDURANCE":@"1",@"FASTBOT_PRESERVE_PROCESS":@"1"} mutableCopy];
 env[@"FASTBOT_DISCOVERY_PROFILE"]=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:profile options:0 error:nil] encoding:NSUTF8StringEncoding];
 FBReadOnlyPolicy *p=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];CHECK(p.valid);
 NSDictionary *catalogue=page(@"全部应用",@[(candidate(@"商品档案",YES)),(candidate(@"供应商管理",YES))]);
 [p knownContextExpired:catalogue atTime:0];
 NSArray *labels=[p revisitPreferenceForPage:catalogue][@"labels"];
 CHECK([labels containsObject:@"供应商管理"]); // Legacy fixed routes never admit it.
 NSDictionary *detail=page(@"商品详情",@[(candidate(@"体积重量",NO)),(candidate(@"基础信息",NO)),(candidate(@"返回",NO))]);
 [p knownContextExpired:detail atTime:1];
 CHECK(![[p revisitPreferenceForPage:detail][@"back"] boolValue]);
 CHECK([[p revisitPreferenceForPage:detail][@"labels"] containsObject:@"体积重量"]);
 // Returning to the same catalogue must not reset discovery and prefer old entries forever.
 NSDictionary *entry=candidate(@"商品档案",YES);
 NSDictionary *only=page(@"全部应用",@[entry,@{@"scrollable":@YES,@"scrollDirections":@[@"SCROLL_BOTTOM_UP"]}]);
 [p knownContextExpired:only atTime:2];
 [p recordExecutedAction:@{@"act":@"CLICK"} target:entry page:only];
 [p knownContextExpired:page(@"商品档案",@[]) atTime:3];
 [p knownContextExpired:only atTime:4];
 CHECK([p revisitPreferenceForPage:only][@"catalogueDirection"]!=nil);
 // A loading snapshot between a click and its result must not discard the proof.
 NSDictionary *product=page(@"商品档案",@[]);
 [p knownContextExpired:product atTime:5];
 [p recordExecutedAction:@{@"act":@"CLICK"} target:@{@"productRecord":@"SKU1"} page:product];
 [p knownContextExpired:product atTime:6];
 NSMutableDictionary *loaded=[detail mutableCopy];loaded[@"detailProductRecord"]=@"SKU1";
 [p knownContextExpired:loaded atTime:8];
 CHECK([[p progressEvidence][@"verifiedWorkloadActions"] isEqual:@1]);
 // Dispatch remains the only point that spends an attempt, and scrolling alone cannot keep it alive.
 CHECK([p knownContextExpired:detail atTime:188]);
 NSMutableDictionary *withErrors=[profile mutableCopy];withErrors[@"error_labels"]=@[@"服务器错误，请稍后重试"];
 env[@"FASTBOT_DISCOVERY_PROFILE"]=[[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:withErrors options:0 error:nil] encoding:NSUTF8StringEncoding];
 FBReadOnlyPolicy *errorPolicy=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];CHECK(errorPolicy.valid);
 [errorPolicy knownContextExpired:product atTime:0];
 [errorPolicy recordExecutedAction:@{@"act":@"CLICK"} target:@{@"productRecord":@"SKU1"} page:product];
 NSDictionary *errorSnapshot=@{@"kind":@"application",@"frame":@[@0,@0,@390,@844],@"children":@[@{@"kind":@"other",@"enabled":@YES,@"frame":@[@0,@0,@390,@844],@"label":@"服务器错误，请稍后重试"}]};
 [errorPolicy observeDiscoverySnapshot:errorSnapshot page:product];CHECK(errorPolicy.discoveryError!=nil);
 [errorPolicy knownContextExpired:loaded atTime:1];CHECK([[errorPolicy progressEvidence][@"verifiedWorkloadActions"] isEqual:@0]);
 CHECK([errorPolicy knownContextExpired:loaded atTime:180]);
 env[@"FASTBOT_DISCOVERY_PROFILE"]=@"{\"version\":1,\"modules\":[],\"unexpected\":true}";
 CHECK(![[[FBReadOnlyPolicy alloc]initWithEnvironment:env] valid]);
 NSLog(@"discovery policy regressions passed");return 0;
}}

#import <Foundation/Foundation.h>
#import "FBDiscoveryPlanner.h"
#define CHECK(v) do{if(!(v)){NSLog(@"FAIL planner line %d",__LINE__);return 1;}}while(0)
static NSDictionary *page(NSString *header,NSArray *c){return @{@"activityKey":[@"app/header/" stringByAppendingString:header],@"candidates":c};}
int main(){@autoreleasepool{
 FBDiscoveryPlanner *p=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"}],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"商品档案"]];
 CHECK(p.valid);
 NSDictionary *row=@{@"label":@"商品一",@"productRecord":@"SKU1",@"clickable":@YES};
 NSDictionary *list=page(@"商品档案",@[row]);
 [p observePage:list atTime:100];CHECK([[p preferenceForPage:list][@"labels"] containsObject:@"商品一"]);
 [p observePage:page(@"商品详情",@[]) atTime:110];
 [p observePage:list atTime:130];
 [p observePage:page(@"商品详情",@[]) atTime:140];
 [p observePage:list atTime:161];
 CHECK([[p preferenceForPage:list][@"back"] boolValue]);
 FBDiscoveryPlanner *errors=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"}],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"商品档案"]];
 NSDictionary *other=@{@"label":@"商品二",@"productRecord":@"SKU2",@"clickable":@YES};
 NSDictionary *two=page(@"商品档案",@[row,other]);[errors observePage:two atTime:1];
 [errors recordExecutedAction:@{@"act":@"CLICK"} target:row page:two];
 CHECK([errors recordBusinessError:@"服务器错误，请稍后重试"]!=nil);
 CHECK(![[errors preferenceForPage:two][@"labels"] containsObject:@"商品一"]);
 CHECK([[errors preferenceForPage:two][@"labels"] containsObject:@"商品二"]);
 CHECK([errors recordBusinessError:@"服务器错误，请稍后重试"]==nil);
 // Expanded inventory rows need a reviewed collapse before another real
 // expansion can be exercised. Collapse is eligible, but is not a work proof.
 FBDiscoveryPlanner *stock=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[@{@"entry":@"库存查询",@"header":@"库存查询"}],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"库存查询"]];
 NSDictionary *collapse=@{@"label":@"收起",@"reviewedInventoryToggle":@YES,@"clickable":@YES};
 NSDictionary *stockPage=page(@"库存查询",@[collapse]);[stock observePage:stockPage atTime:1];
 CHECK([[stock preferenceForPage:stockPage][@"labels"] containsObject:@"收起"]);
 [stock recordExecutedAction:@{@"act":@"CLICK"} target:collapse page:stockPage];
 CHECK([[stock evidence][@"verifiedWorkByModule"] count]==0);
 // A dispatched entry owns a bounded loading interval. Do not scroll a
 // partially loaded WebView and erase the pending arrival before its title exists.
 FBDiscoveryPlanner *loading=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"}],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"商品档案"]];
 NSDictionary *entry=@{@"label":@"商品档案",@"clickable":@YES,@"catalogueEntry":@YES};
 NSDictionary *catalogue=page(@"全部应用",@[entry]);[loading observePage:catalogue atTime:100];
 [loading recordExecutedAction:@{@"act":@"CLICK"} target:entry page:catalogue];
 NSDictionary *partial=page(@"未知加载页",@[@{@"scrollable":@YES,@"scrollDirections":@[@"SCROLL_TOP_DOWN"]}]);
 [loading observePage:partial atTime:101];CHECK([[loading preferenceForPage:partial][@"discoveryWait"] boolValue]);
 [loading observePage:page(@"商品档案",@[row]) atTime:103];CHECK([[[loading evidence][@"verifiedArrivals"] objectForKey:@"商品档案"] isEqual:@1]);
 // New viewports cannot give an unbounded scroll budget to the catalogue.
 NSDictionary *scroller=@{@"scrollable":@YES,@"scrollDirections":@[@"SCROLL_BOTTOM_UP",@"SCROLL_TOP_DOWN"]};
 catalogue=page(@"全部应用",@[entry,scroller]);[loading observePage:catalogue atTime:105];
 for(int i=0;i<3;i++)[loading recordExecutedAction:@{@"act":@"SCROLL_BOTTOM_UP"} target:scroller page:catalogue];
 CHECK([[loading preferenceForPage:catalogue][@"labels"] containsObject:@"商品档案"]);
 // A catalogue containing an offscreen reviewed tile gives direction evidence.
 // Scroll toward its actual position, rather than oscillating through new viewports.
 NSDictionary *stockEntry=@{@"entry":@"库存查询",@"header":@"库存查询"};
 FBDiscoveryPlanner *frontier=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[stockEntry],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"库存查询"]];
 NSDictionary *emptyCatalogue=page(@"全部应用",@[scroller]);
 [frontier observePage:emptyCatalogue atTime:100];
 NSDictionary *raw=@{@"frame":@[@0,@0,@390,@844],@"children":@[@{@"kind":@"other",@"label":@"库存查询",@"frame":@[@24,@1200,@68,@66]}]};
 [frontier observeCatalogueSnapshot:raw page:emptyCatalogue blocked:@[]];
 CHECK([[frontier preferenceForPage:emptyCatalogue][@"catalogueDirection"] isEqual:@"SCROLL_BOTTOM_UP"]);
 raw=@{@"frame":@[@0,@0,@390,@844],@"children":@[@{@"kind":@"other",@"label":@"库存查询",@"frame":@[@24,@-200,@68,@66]}]};
 [frontier observeCatalogueSnapshot:raw page:emptyCatalogue blocked:@[]];
 CHECK([[frontier preferenceForPage:emptyCatalogue][@"catalogueDirection"] isEqual:@"SCROLL_TOP_DOWN"]);
 // The list-scroll opportunity survives list/detail transitions. Without
 // this debt, page counters reset after every row and scrolling never wins.
 FBDiscoveryPlanner *depth=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"}],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"商品档案"]];
 NSDictionary *recordList=page(@"商品档案",@[row,scroller]);[depth observePage:recordList atTime:1];
 [depth recordExecutedAction:@{@"act":@"CLICK"} target:row page:recordList];[depth observePage:page(@"商品详情",@[]) atTime:2];
 [depth observePage:recordList atTime:3];[depth recordExecutedAction:@{@"act":@"CLICK"} target:row page:recordList];
 [depth observePage:page(@"商品详情",@[]) atTime:4];[depth observePage:recordList atTime:5];
 CHECK([[depth preferenceForPage:recordList][@"discoveryScrollDirection"] isEqual:@"SCROLL_BOTTOM_UP"]);
 [depth recordExecutedAction:@{@"act":@"SCROLL_BOTTOM_UP"} target:scroller page:recordList];
 CHECK([depth preferenceForPage:recordList][@"discoveryScrollDirection"]!=nil);
 NSMutableDictionary *recordViewport = [recordList mutableCopy];
 NSArray *recordPath = @[@1];
 recordViewport[@"scrollRecords"] = @{recordPath: [NSSet setWithObject:@"sku-1"]};
 [depth recordExecutedAction:@{@"act":@"SCROLL_BOTTOM_UP"} target:@{@"nativePath":recordPath} page:recordViewport];
 CHECK([depth preferenceForPage:recordList][@"discoveryScrollDirection"]==nil);
 FBDiscoveryPlanner *orphan=[[FBDiscoveryPlanner alloc]initWithProfile:@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"}],@"catalogue_tabs":@[]} allowedLabels:[NSSet setWithObject:@"商品档案"]];
 [orphan observePage:page(@"商品详情",@[]) atTime:1];[orphan observePage:page(@"未知布局",@[]) atTime:30];
 [orphan observePage:page(@"商品详情",@[]) atTime:62];
 CHECK([[orphan preferenceForPage:page(@"商品详情",@[])][@"back"] boolValue]);

 // Workbench breadth is bounded and remains independent from workload proof.
 NSDictionary *rootProfile=@{@"version":@1,@"modules":@[@{@"entry":@"商品档案",@"header":@"商品档案"}],@"catalogue_tabs":@[]};
 FBDiscoveryPlanner *breadth=[[FBDiscoveryPlanner alloc]initWithProfile:rootProfile
  allowedLabels:[NSSet setWithArray:@[@"全部",@"工作台",@"消息",@"商品档案"]]];
 NSDictionary *all=@{@"label":@"全部",@"clickable":@YES};
 NSDictionary *home=@{@"label":@"工作台",@"clickable":@YES};
 NSDictionary *messages=@{@"label":@"消息",@"clickable":@YES};
 NSDictionary *shortcut=@{@"label":@"商品档案",@"clickable":@YES};
 NSDictionary *unsafe=@{@"label":@"反馈",@"clickable":@YES};
 NSDictionary *workbench=@{@"activityKey":@"app/tab/工作台",@"candidates":@[all,home,messages,shortcut,unsafe]};
 NSDictionary *messagePage=@{@"activityKey":@"app/tab/消息",@"candidates":@[home]};
 [breadth observePage:workbench atTime:10];
 NSArray *options=[breadth preferenceForPage:workbench][@"labels"];
 CHECK([options containsObject:@"消息"] && [options containsObject:@"商品档案"]);
 CHECK(![options containsObject:@"工作台"] && ![options containsObject:@"反馈"]);
 [breadth recordExecutedAction:@{@"act":@"CLICK"} target:messages page:workbench];
 [breadth observePage:workbench atTime:11];
 CHECK([[breadth preferenceForPage:workbench][@"discoveryWait"] boolValue]);
 [breadth observePage:messagePage atTime:12];
 CHECK([[[breadth evidence][@"workbenchArrivals"] objectForKey:@"消息"] isEqual:@1]);
 CHECK([[breadth evidence][@"verifiedWorkByModule"] count]==0);
 CHECK([[breadth preferenceForPage:messagePage][@"labels"] isEqual:@[@"工作台"]]);
 [breadth recordExecutedAction:@{@"act":@"CLICK"} target:home page:messagePage];
 [breadth observePage:workbench atTime:13];
 CHECK(![[breadth preferenceForPage:workbench][@"labels"] containsObject:@"消息"]);
 [breadth recordExecutedAction:@{@"act":@"CLICK"} target:shortcut page:workbench];
 [breadth observePage:workbench atTime:20];
 CHECK([[breadth preferenceForPage:workbench][@"labels"] isEqual:@[@"全部"]]);
 CHECK([[breadth preferenceForPage:workbench][@"workbenchEligibleLabels"] isEqual:@[@"全部"]]);
 CHECK([[[breadth evidence][@"workbenchAttempts"] objectForKey:@"商品档案"] isEqual:@1]);
 CHECK([[[breadth evidence][@"workbenchArrivals"] objectForKey:@"商品档案"] unsignedIntegerValue]==0);
 NSDictionary *catalogueWithBack=page(@"全部应用",@[entry,@{@"label":@"返回",@"clickable":@YES}]);
 [breadth recordExecutedAction:@{@"act":@"CLICK"} target:all page:workbench];
 [breadth observePage:catalogueWithBack atTime:22];
 CHECK(![[breadth preferenceForPage:catalogueWithBack][@"back"] boolValue]);
 for(int i=0;i<4;i++)[breadth recordVerifiedWork:@{@"source":@"商品档案"}];
 CHECK([[breadth preferenceForPage:catalogueWithBack][@"plannerReason"] isEqual:@"revisit_workbench_frontier"]);
 [breadth recordExecutedAction:@{@"act":@"BACK"} target:@{} page:catalogueWithBack];
 [breadth observePage:workbench atTime:30];
 CHECK(![[breadth preferenceForPage:workbench][@"workbenchEligibleLabels"] containsObject:@"商品档案"]);
 NSLog(@"module visit budget survives list-detail-list regression passed");return 0;
}}

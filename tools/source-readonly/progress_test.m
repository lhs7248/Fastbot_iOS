#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
@interface FBReadOnlyPolicy (ProgressTest)
- (void)recordExecutedAction:(NSDictionary *)action target:(NSDictionary *)target page:(NSDictionary *)page;
- (NSDictionary *)progressEvidence;
- (NSDictionary *)revisitPreferenceForPage:(NSDictionary *)page;
@end
#define CHECK(v) do {if(!(v)){NSLog(@"FAIL progress line %d",__LINE__);return 1;}}while(0)
static NSDictionary *page(NSString *title) {return @{@"activityKey":[@"app/header/" stringByAppendingString:title],@"candidates":@[@{@"label":@"Browse",@"clickable":@YES,@"type":@9}]};}

static NSDictionary *reviewedPage(NSString *suffix) {
    return @{@"activityKey":[@"org.reactjs.native.example.xlb.test/" stringByAppendingString:suffix],
             @"candidates":@[]};
}

static int checkReviewedRevisitRound(void) {
    FBReadOnlyPolicy *policy = [[FBReadOnlyPolicy alloc] initWithEnvironment:@{
        @"BUNDLEID":@"org.reactjs.native.example.xlb.test",
        @"FASTBOT_ALLOWED_LABELS":@"[\"库存查询\",\"筛选\",\"商品档案\",\"供应商管理\",\"全部\"]"}];
    if (![policy respondsToSelector:@selector(revisitPreferenceForPage:)]) {
        NSLog(@"FAIL: no selection preference for confirmed business revisits");
        return 1;
    }
    NSDictionary *catalogue = reviewedPage(@"header/全部应用");
    NSDictionary *product = reviewedPage(@"header/商品档案");
    NSDictionary *supplier = reviewedPage(@"header/供应商管理");
    CHECK(![policy knownContextExpired:catalogue atTime:0]);
    [policy recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"商品档案"} page:catalogue];
    CHECK(![policy knownContextExpired:product atTime:10]);
    CHECK(![policy revisitPreferenceForPage:catalogue]);
    [policy recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"供应商管理"} page:catalogue];
    CHECK(![policy knownContextExpired:supplier atTime:20]);
    CHECK([[policy revisitPreferenceForPage:supplier][@"explore"] boolValue]);
    CHECK([[policy revisitPreferenceForPage:reviewedPage(@"header/库存查询")][@"back"] boolValue]);
    CHECK([[policy revisitPreferenceForPage:reviewedPage(@"tab/工作台")][@"labels"] isEqual:@[@"全部"]]);
    CHECK([[policy revisitPreferenceForPage:catalogue][@"labels"] containsObject:@"商品档案"]);
    CHECK([[policy revisitPreferenceForPage:catalogue][@"labels"] containsObject:@"供应商管理"]);
    [policy recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"供应商管理"} page:catalogue];
    CHECK(![policy knownContextExpired:supplier atTime:40]);
    CHECK(![[policy revisitPreferenceForPage:catalogue][@"labels"] containsObject:@"供应商管理"]);
    CHECK([[policy revisitPreferenceForPage:catalogue][@"labels"] containsObject:@"商品档案"]);
    CHECK([[policy progressEvidence][@"generation"] isEqual:@2]);
    [policy recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"商品档案"} page:catalogue];
    CHECK(![policy knownContextExpired:product atTime:60]);
    CHECK([[policy progressEvidence][@"generation"] isEqual:@2]);
    NSMutableDictionary *productContent=[product mutableCopy];
    productContent[@"scrollContent"]=@{@[@1]:[NSSet setWithObject:@"旧商品"]};
    CHECK(![policy knownContextExpired:productContent atTime:61]);
    NSDictionary *scroll=@{@"act":@"SCROLL_BOTTOM_UP"};
    [policy recordExecutedAction:scroll target:@{@"nativePath":@[@1]} page:productContent];
    CHECK(![policy knownContextExpired:productContent atTime:70]);
    CHECK([[policy progressEvidence][@"generation"] isEqual:@2]);
    CHECK([[policy revisitPreferenceForPage:productContent][@"explore"] boolValue]);
    [policy recordExecutedAction:scroll target:@{@"nativePath":@[@1]} page:productContent];
    productContent[@"scrollContent"]=@{@[@1]:[NSSet setWithObject:@"新商品"]};
    CHECK(![policy knownContextExpired:productContent atTime:80]);
    CHECK([[policy progressEvidence][@"reason"] isEqual:@"new_reviewed_list_content"]);
    CHECK([[policy revisitPreferenceForPage:productContent][@"back"] boolValue]);
    [policy recordExecutedAction:scroll target:@{@"nativePath":@[@1]} page:productContent];
    productContent[@"scrollContent"]=@{@[@1]:[NSSet setWithObject:@"旧商品"]};
    CHECK(![policy knownContextExpired:productContent atTime:90]);
    CHECK([[policy progressEvidence][@"generation"] isEqual:@3]);
    CHECK([[policy revisitPreferenceForPage:catalogue][@"labels"] containsObject:@"供应商管理"]);
    CHECK([policy knownContextExpired:product atTime:260]);
    return 0;
}

static int checkEndurance(void) {
    NSDictionary *env = @{@"BUNDLEID":@"org.reactjs.native.example.xlb.test",
        @"FASTBOT_ALLOWED_LABELS":@"[\"库存查询\",\"筛选\",\"商品档案\",\"供应商管理\"]",
        @"FASTBOT_BUSINESS_ENDURANCE":@"1", @"FASTBOT_PRESERVE_PROCESS":@"1"};
    FBReadOnlyPolicy *policy = [[FBReadOnlyPolicy alloc] initWithEnvironment:env];
    CHECK(policy.valid);
    NSDictionary *product = reviewedPage(@"header/商品档案");
    NSMutableDictionary *detail = [reviewedPage(@"header/商品详情") mutableCopy];
    NSDictionary *click = @{@"act":@"CLICK"};
    CHECK(![policy knownContextExpired:product atTime:0]);
    for (int i=1; i<=1220; i++) {
        NSString *record = i%2 ? @"1001" : @"1002";
        [policy recordExecutedAction:click target:@{@"productRecord":record} page:product];
        detail[@"detailProductRecord"]=record;
        CHECK(![policy knownContextExpired:detail atTime:i*30]);
        CHECK(![policy knownContextExpired:product atTime:i*30+1]);
    }
    CHECK([[policy progressEvidence][@"verifiedWorkloadActions"] isEqual:@1220]);
    CHECK([[policy progressEvidence][@"newProductDetails"] isEqual:@2]);
    CHECK([[policy progressEvidence][@"knownWorkloadActions"] isEqual:@1218]);
    [policy recordExecutedAction:click target:@{@"productRecord":@"1003"} page:product];
    CHECK(![policy knownContextExpired:detail atTime:36630]);
    CHECK([[policy progressEvidence][@"verifiedWorkloadActions"] isEqual:@1220]);
    [policy recordExecutedAction:click target:@{@"productRecord":@"1002"} page:product];
    CHECK([policy knownContextExpired:detail atTime:36780]);

    FBReadOnlyPolicy *scrollOnly = [[FBReadOnlyPolicy alloc] initWithEnvironment:env];
    NSMutableDictionary *list=[product mutableCopy];
    NSArray *path=@[@1];
    list[@"scrollRecords"]=@{path:[NSSet setWithObject:@"1001"]};
    CHECK(![scrollOnly knownContextExpired:list atTime:0]);
    [scrollOnly recordExecutedAction:@{@"act":@"SCROLL_BOTTOM_UP"} target:@{@"nativePath":path} page:list];
    list[@"scrollRecords"]=@{path:[NSSet setWithObject:@"1002"]};
    CHECK(![scrollOnly knownContextExpired:list atTime:20]);
    CHECK([[scrollOnly progressEvidence][@"verifiedListScrolls"] isEqual:@1]);
    CHECK([scrollOnly knownContextExpired:list atTime:180]);

    FBReadOnlyPolicy *mixed = [[FBReadOnlyPolicy alloc] initWithEnvironment:env];
    NSMutableDictionary *stock = [reviewedPage(@"header/库存查询") mutableCopy];
    stock[@"inventoryExpandedRecords"]=[NSSet set];
    CHECK(![mixed knownContextExpired:stock atTime:0]);
    [mixed recordExecutedAction:click target:@{@"productRecord":@"2001",@"label":@"展开"} page:stock];
    stock[@"inventoryExpandedRecords"]=[NSSet setWithObject:@"2002"];
    CHECK(![mixed knownContextExpired:stock atTime:10]);
    CHECK([[mixed progressEvidence][@"verifiedWorkloadActions"] isEqual:@0]);
    stock[@"inventoryExpandedRecords"]=[NSSet set];
    [mixed recordExecutedAction:click target:@{@"productRecord":@"2002",@"label":@"展开"} page:stock];
    stock[@"inventoryExpandedRecords"]=[NSSet setWithObject:@"2002"];
    CHECK(![mixed knownContextExpired:stock atTime:20]);
    CHECK([[mixed progressEvidence][@"verifiedInventoryExpansions"] isEqual:@1]);
    [mixed recordExecutedAction:click target:@{@"productRecord":@"2002",@"label":@"展开"} page:stock];
    CHECK(![mixed knownContextExpired:stock atTime:30]);
    CHECK([[mixed progressEvidence][@"verifiedInventoryExpansions"] isEqual:@1]);
    CHECK([mixed knownContextExpired:stock atTime:200]);

    NSMutableDictionary *expanded=[env mutableCopy];
    expanded[@"FASTBOT_ALLOWED_LABELS"]=@"[\"库存查询\",\"筛选\",\"商品档案\",\"供应商管理\",\"组织商品查询\",\"商品查询\"]";
    FBReadOnlyPolicy *organization=[[FBReadOnlyPolicy alloc] initWithEnvironment:expanded];
    NSDictionary *org=reviewedPage(@"header/商品查询");
    CHECK(![organization knownContextExpired:org atTime:0]);
    for(int i=1;i<=3;i++){
        [organization recordExecutedAction:click target:@{@"productRecord":@"1002"} page:org];
        CHECK(![organization knownContextExpired:detail atTime:i*20]);
    }
    CHECK([[organization progressEvidence][@"verifiedOrganizationClicks"] isEqual:@3]);
    CHECK([[organization revisitPreferenceForPage:org][@"back"] boolValue]);

    FBReadOnlyPolicy *navigation = [[FBReadOnlyPolicy alloc] initWithEnvironment:env];
    NSDictionary *catalogue = reviewedPage(@"header/全部应用");
    CHECK(![navigation knownContextExpired:catalogue atTime:0]);
    for (int i=1; i<=6; i++) {
        NSString *label = i%2?@"商品档案":@"供应商管理";
        [navigation recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":label} page:catalogue];
        CHECK([navigation knownContextExpired:reviewedPage([@"header/" stringByAppendingString:label])
                                       atTime:i*30] == (i==6));
    }
    return 0;
}

int main(){@autoreleasepool{
 NSDictionary *env=@{@"FASTBOT_ALLOWED_LABELS":@"[\"Browse\",\"Stock\",\"Supplier\"]"};
 FBReadOnlyPolicy *p=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
 CHECK([p respondsToSelector:@selector(recordExecutedAction:target:page:)]);
 CHECK(![p knownContextExpired:page(@"Home") atTime:0]);
 for(int i=1;i<650;i++){
 NSString *title=i%2?@"Stock":@"Supplier";
 [p recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":title} page:page(@"Home")];
 CHECK(![p knownContextExpired:page(title) atTime:i*30]);
 }
 CHECK([p knownContextExpired:page(@"Supplier") atTime:649*30+180]);
 FBReadOnlyPolicy *loop=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
 CHECK(![loop knownContextExpired:page(@"Home") atTime:0]);
 for(int i=1;i<=8;i++){
 [loop recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"Stock"} page:page(@"Home")];
 BOOL expired=[loop knownContextExpired:page(@"Stock") atTime:i*30];
 CHECK(expired==(i>=7));
 }
 FBReadOnlyPolicy *noise=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
 CHECK(![noise knownContextExpired:page(@"Home") atTime:0]);
 [noise recordExecutedAction:@{@"act":@"SCROLL_BOTTOM_UP"} target:@{} page:page(@"Home")];
 CHECK([noise knownContextExpired:page(@"Stock") atTime:180]);
 FBReadOnlyPolicy *late=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
 CHECK(![late knownContextExpired:page(@"Home") atTime:0]);
 [late recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"Stock"} page:page(@"Home")];
 CHECK([late knownContextExpired:page(@"Stock") atTime:180]);
 for (NSString *act in @[@"BACK",@"SCROLL_TOP_DOWN",@"NOP"]) {
   FBReadOnlyPolicy *invalid=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
   CHECK(![invalid knownContextExpired:page(@"Home") atTime:0]);
   [invalid recordExecutedAction:@{@"act":act} target:@{@"label":@"Stock"} page:page(@"Home")];
   CHECK(![invalid knownContextExpired:page(@"Stock") atTime:30]);
   CHECK([invalid knownContextExpired:page(@"Stock") atTime:180]);
 }
 FBReadOnlyPolicy *wrong=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
 CHECK(![wrong knownContextExpired:page(@"Home") atTime:0]);
 [wrong recordExecutedAction:@{@"act":@"CLICK"} target:@{@"label":@"Stock"} page:page(@"Home")];
 CHECK(![wrong knownContextExpired:page(@"Supplier") atTime:30]);
 CHECK([wrong knownContextExpired:page(@"Supplier") atTime:180]);
 if (checkReviewedRevisitRound() || checkEndurance()) return 1;
 NSLog(@"progress tests passed");
}return 0;}

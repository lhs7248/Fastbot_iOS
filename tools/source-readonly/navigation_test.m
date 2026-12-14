#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"

static NSDictionary *node(NSString *kind, NSString *label, NSString *identifier, NSArray *frame, NSArray *children) {
    return @{@"kind":kind, @"label":label, @"identifier":identifier, @"frame":frame,
             @"enabled":@YES, @"type":@1, @"children":children};
}

static NSArray *candidates(FBReadOnlyPolicy *policy, NSDictionary *snapshot) {
    return [FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:snapshot] bundleID:@"app"][@"candidates"];
}

#define CHECK(value, message) do { if (!(value)) { NSLog(@"FAIL: %@", message); return 1; } } while (0)

int main(void) {
    @autoreleasepool {
        FBReadOnlyPolicy *policy = [[FBReadOnlyPolicy alloc] initWithEnvironment:@{
            @"BUNDLEID":@"org.reactjs.native.example.xlb.test",
            @"FASTBOT_ALLOWED_LABELS":@"[\"库存查询\",\"筛选\",\"工作台\",\"全部\",\"商品档案\",\"供应商管理\"]"}];
        NSArray *screen = @[@0,@0,@390,@844];
        NSMutableDictionary *tab = [node(@"button",@"工作台",@"",@[@80,@762,@74,@48],@[]) mutableCopy];
        tab[@"selected"] = @YES;
        NSDictionary *carousel = node(@"scrollView",@"",@"",@[@12,@(-24),@366,@131],@[]);
        NSDictionary *list = node(@"scrollView",@"",@"",@[@0,@92,@390,@669],@[carousel]);
        NSDictionary *workbench = node(@"application",@"",@"",screen,@[list,tab]);
        NSArray *actions = candidates(policy,workbench);
        NSArray *scrolls = [actions filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"scrollable == YES"]];
        CHECK((scrolls.count == 1 && [scrolls[0][@"bounds"] isEqual:@[@0,@92,@390,@761]]), @"workbench must exclude the clipped carousel");

        NSDictionary *header = node(@"other",@"",@"",@[@0,@0,@390,@87],@[
            node(@"other",@"",@"headerContainer",@[@0,@47,@390,@40],@[]),
            node(@"other",@"",@"",@[@0,@47,@40,@40],@[]),
            node(@"other",@"",@"",@[@50,@57,@20,@20],@[]),
            node(@"staticText",@"新零帮 App 5.0 工作台",@"",@[@109,@55,@172,@23],@[])]);
        NSDictionary *feedback = node(@"webView",@"",@"",@[@0,@87,@390,@723],@[
            node(@"other",@"门店标准优化反馈建议",@"",@[@0,@87,@390,@723],@[
                node(@"staticText",@"您所在的区域？",@"",@[@55,@29,@125,@28],@[]),
                node(@"staticText",@"您的姓名？",@"",@[@55,@330,@125,@28],@[]),
                node(@"textView",@"",@"",@[@55,@370,@280,@50],@[])])]);
        NSDictionary *form = node(@"application",@"",@"",screen,@[header,feedback]);
        actions = candidates(policy,form);
        CHECK((![[actions valueForKey:@"recognition"] containsObject:@"inferred_header_back"]),
              @"A form layout must not grant an inferred close control");
        NSDictionary *unrelated = node(@"application",@"",@"",screen,@[header, node(@"webView",@"",@"",@[@0,@87,@390,@723],@[])]);
        CHECK((![[candidates(policy,unrelated) valueForKey:@"recognition"] containsObject:@"inferred_header_back"]), @"an unrelated web view must not enable the close heuristic");

        NSDictionary *category = node(@"other",@"主数据",@"",@[@292,@393,@66,@35],@[]);
        NSDictionary *chips = node(@"scrollView",@"",@"",@[@0,@393,@390,@35],@[
            node(@"other",@"企业办公",@"",@[@12,@393,@82,@35],@[]),
            node(@"other",@"进销存",@"",@[@111,@393,@66,@35],@[]),
            node(@"other",@"零售管理",@"",@[@194,@393,@82,@35],@[]),category]);
        NSDictionary *catalogue = node(@"application",@"",@"",screen,@[
            node(@"staticText",@"全部应用",@"",@[@158,@56,@74,@26],@[]),
            node(@"scrollView",@"",@"",@[@0,@92,@390,@752],@[
                chips,
                node(@"other",@"库存查询",@"",@[@93,@(-44),@68,@66],@[]),
                node(@"other",@"供应商管理",@"",@[@25,@1735,@68,@66],@[]),
                node(@"other",@"商品档案",@"",@[@25,@1809,@68,@66],@[])])]);
        actions = candidates(policy,catalogue);
        CHECK(([[actions valueForKey:@"label"] containsObject:@"主数据"]), @"catalogue must expose the reviewed category shortcut");
        CHECK((![[actions valueForKey:@"label"] containsObject:@"库存查询"]), @"catalogue must exclude the entry clipped beneath the header");
        CHECK((![[actions valueForKey:@"label"] containsObject:@"商品档案"]), @"offscreen business entries must remain unavailable");
        CHECK((![[candidates(policy,node(@"application",@"",@"",screen,@[chips])) valueForKey:@"label"] containsObject:@"主数据"]), @"unrelated category labels must remain unavailable");

        NSDictionary *visibleCatalogue = node(@"application",@"",@"",screen,@[
            node(@"staticText",@"全部应用",@"",@[@158,@56,@74,@26],@[]),
            node(@"other",@"库存查询",@"",@[@93,@200,@68,@66],@[]),
            node(@"other",@"供应商管理",@"",@[@25,@300,@68,@66],@[]),
            node(@"other",@"商品档案",@"",@[@25,@400,@68,@66],@[])]);
        NSDictionary *visiblePage = [FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:visibleCatalogue] bundleID:@"app"];
        NSString *xml = visiblePage[@"xml"];
        for (NSString *label in @[@"库存查询",@"供应商管理",@"商品档案"]) {
            NSString *identity = [NSString stringWithFormat:@"text=\"%@\" resource-id=\"fastbot:catalogue:%@\"",label,label];
            CHECK(([xml containsString:identity]), @"reviewed catalogue entries need separate Reuse identities");
        }
        for (NSDictionary *candidate in visiblePage[@"candidates"])
            CHECK(([candidate[@"identifier"] isEqual:@""]), @"live lookup must keep the native identifier");

        NSDictionary *productArrow = node(@"other",@"\uE61C",@"",@[@16.3,@61.3,@31,@18.7],@[]);
        NSDictionary *productTitle = node(@"staticText",@"商品档案",@"",@[@158,@59,@74,@22],@[]);
        NSDictionary *product = node(@"application",@"",@"",screen,@[productArrow,productTitle]);
        actions = candidates(policy,product);
        CHECK((actions.count == 1 && [actions[0][@"recognition"] isEqual:@"inferred_header_back"]),
              @"the reviewed product arrow glyph must be available for native return");
        NSDictionary *different = node(@"application",@"",@"",screen,@[
            productArrow,node(@"staticText",@"供应商管理",@"",@[@158,@59,@74,@22],@[])]);
        CHECK((![[candidates(policy,different) valueForKey:@"recognition"] containsObject:@"inferred_header_back"]),
              @"the product glyph must not be a generic return shortcut");

        NSDictionary *firstRow = node(@"other",@"商品A 123, 代码：, 10001, ¥2.00",@"",@[@0,@250,@90,@70],@[]);
        NSDictionary *hiddenRow = node(@"staticText",@"屏幕外商品",@"",@[@0,@150,@90,@25],@[]);
        NSMutableDictionary *scrollList = [node(@"scrollView",@"",@"",@[@0,@200,@390,@500],@[firstRow,hiddenRow,node(@"staticText",@"暂无数据",@"",@[@0,@340,@90,@25],@[])]) mutableCopy];
        scrollList[@"nativePath"] = @[@1];
        NSDictionary *listSnapshot = node(@"application",@"",@"",screen,@[scrollList]);
        NSDictionary *listPage = [FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:listSnapshot] bundleID:@"app"];
        NSDictionary *content = [FBTreeAdapter scrollContentForSnapshot:listSnapshot page:listPage];
        CHECK(([content[@[@1]] isEqual:[NSSet setWithObject:@"商品A"]]),
              @"only stable text inside the visible list contributes progress");
        NSLog(@"workbench, feedback and catalogue navigation tests passed");
    }
    return 0;
}

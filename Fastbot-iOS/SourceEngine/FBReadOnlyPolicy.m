#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
#import <math.h>
static NSString *FBText(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
@interface FBReadOnlyPolicy ()
@property(nonatomic) BOOL readOnly;
@property(nonatomic) BOOL valid;
@property(nonatomic) NSTimeInterval noveltySeconds;
@property(nonatomic) NSSet *allowed;
@property(nonatomic) NSArray *blocked;
@property(nonatomic) NSMutableSet *seenContexts;
@property(nonatomic) NSTimeInterval lastNovelty;
@property(nonatomic) BOOL started;
@property(nonatomic) BOOL inventoryFilterReviewed;
@end
@implementation FBReadOnlyPolicy
- (instancetype)initWithEnvironment:(NSDictionary<NSString *,NSString *> *)env {
    if (!(self=[super init])) return nil;
    _readOnly=![env[@"FASTBOT_READ_ONLY"] isEqual:@"0"];
    _valid=YES;
    _noveltySeconds=180;
    _seenContexts=[NSMutableSet set];
    NSMutableArray *lists=[NSMutableArray array];
    for (NSString *key in @[@"FASTBOT_ALLOWED_LABELS",@"FASTBOT_BLOCKED_MODULES"]) {
        NSString *source=env[key] ?: @"[]";
        id list=[NSJSONSerialization JSONObjectWithData:[source dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (![list isKindOfClass:NSArray.class]) { _valid=NO; list=@[]; }
        if ([list count]>100) _valid=NO;
        for (id label in list) {
            if (![label isKindOfClass:NSString.class]) { _valid=NO; continue; }
            if (![label length] || [label length]>100 || ![label isEqual:[label stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]]) _valid=NO;
            for (NSUInteger i=0;i<[label length];i++) if ([label characterAtIndex:i]<32 || [label characterAtIndex:i]==127) _valid=NO;
        }
        [lists addObject:list];
    }
    _allowed=[NSSet setWithArray:lists[0]];
    _blocked=lists[1];
    _inventoryFilterReviewed=[env[@"BUNDLEID"] isEqual:@"org.reactjs.native.example.xlb.test"] && [_allowed containsObject:@"库存查询"] && [_allowed containsObject:@"筛选"];
    for (NSString *label in _allowed) if ([label isKindOfClass:NSString.class] && [self mutationDangerous:@{@"label":label}]) _valid=NO;
    if (!_readOnly && _blocked.count) _valid=NO;
    for (NSString *key in @[@"duration",@"throttle"]) {
        NSString *raw=env[key];
        if (!raw) continue;
        if (![raw isKindOfClass:NSString.class] || !raw.length || [raw rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location!=NSNotFound) { _valid=NO; continue; }
        NSScanner *number=[NSScanner scannerWithString:raw];number.charactersToBeSkipped=nil;
        long long value=0;long long maximum=[key isEqual:@"duration"]?1440:60000;
        if (![number scanLongLong:&value] || !number.isAtEnd || value<([key isEqual:@"duration"]?1:0) || value>maximum) _valid=NO;
    }
    NSString *seconds=env[@"FASTBOT_NOVELTY_SECONDS"];
    if (seconds) {
        NSScanner *scanner=[NSScanner scannerWithString:seconds];
        scanner.charactersToBeSkipped=nil;
        long long value=0;
        if (![scanner scanLongLong:&value] || !scanner.isAtEnd || value<30 || value>3600) _valid=NO;
        else _noveltySeconds=value;
    }
    if (env[@"FASTBOT_READ_ONLY"] && ![@[@"0",@"1"] containsObject:env[@"FASTBOT_READ_ONLY"]]) _valid=NO;
    return self;
}
- (BOOL)mutationDangerous:(NSDictionary *)node {
    NSString *text=[[NSString stringWithFormat:@"%@ %@",FBText(node[@"label"]),FBText(node[@"identifier"])] lowercaseString];
    for (NSString *word in @[@"取消订单",@"撤回",@"作废",@"拒绝",@"付款",@"转账",@"结账",@"一键",@"执行",@"分享",@"拨打",@"电话",@"扫码",@"扫一扫",@"拍照",@"录音",@"切换账号",@"切换组织",@"切换门店",@"导出",@"下载",@"安装",@"升级",@"解绑",@"绑定",@"新增",@"同意",@"允许",@"allow",@"ok",@"send",@"submit",@"delete",@"remove",@"create",@"publish",@"post",@"pay",@"buy",@"purchase",@"order",@"confirm",@"save",@"upload",@"invite",@"logout",@"log out",@"sign out",@"reset",@"clear",@"edit",@"发送",@"提交",@"删除",@"移除",@"创建",@"新建",@"发布",@"支付",@"购买",@"下单",@"确认",@"确定",@"保存",@"上传",@"邀请",@"退出",@"注销",@"重置",@"清空",@"编辑"]) {
        if ([text containsString:word]) return YES;
    }
    return NO;
}
- (BOOL)dangerous:(NSDictionary *)node {
    // Module exclusions are exact display labels. Mutation words remain a
    // separate conservative veto over labels and accessibility identifiers.
    return [self mutationDangerous:node] || [self.blocked containsObject:FBText(node[@"label"])];
}
- (BOOL)dangerousSubtree:(NSDictionary *)node {
    if ([self dangerous:node] || [@[@"textField",@"secureTextField",@"textView",@"switch"] containsObject:FBText(node[@"kind"])]) return YES;
    for (id child in node[@"children"]) if ([child isKindOfClass:NSDictionary.class] && [self dangerousSubtree:child]) return YES;
    return NO;
}
- (BOOL)hasActionableDescendant:(NSDictionary *)node {
    for (NSDictionary *child in node[@"children"]) {
        if ([@[@"button",@"cell",@"link",@"switch",@"textField",@"secureTextField",@"textView",@"scrollView",@"table",@"collectionView",@"webView"] containsObject:FBText(child[@"kind"])]) return YES;
        if ([self hasActionableDescendant:child]) return YES;
    }
    return NO;
}
- (NSDictionary *)project:(NSDictionary *)node unsafeAncestor:(BOOL)unsafe {
    BOOL ownDanger=[self dangerous:node];
    BOOL safe=self.valid && !unsafe && ![self dangerousSubtree:node];
    NSString *kind=FBText(node[@"kind"]);
    BOOL semantic=[@[@"button",@"cell",@"link"] containsObject:kind];
    // The adapter still enforces its existing compact-label geometry rules.
    BOOL reviewedInferred=[@[@"other",@"staticText"] containsObject:kind] && ![self hasActionableDescendant:node];
    BOOL scroll=[@[@"scrollView",@"table",@"collectionView",@"webView"] containsObject:kind];
    NSMutableDictionary *result=[node mutableCopy];
    result[@"readOnlyClick"]=@(safe && (semantic || reviewedInferred) && [self.allowed containsObject:FBText(node[@"label"])]);
    result[@"readOnlyScroll"]=@(safe && scroll);
    NSMutableArray *children=[NSMutableArray array];
    for (id child in node[@"children"]) if ([child isKindOfClass:NSDictionary.class])
        [children addObject:[self project:child unsafeAncestor:unsafe || ownDanger ||
            [@[@"textField",@"secureTextField",@"textView",@"switch"] containsObject:kind]]];
    result[@"children"]=children;
    return result;
}
- (BOOL)hasBlockingOverlay:(NSDictionary *)node {
    if ([@[@"alert",@"sheet"] containsObject:FBText(node[@"kind"])]) return YES;
    for (NSDictionary *child in node[@"children"]) if ([self hasBlockingOverlay:child]) return YES;
    return NO;
}
// Only the captured inventory-query filter form is reviewed here. Generic
// confirmation buttons remain forbidden. All actions still pass fresh native lookup.
- (void)filterNodes:(NSDictionary *)node into:(NSMutableDictionary *)labels {
    NSString *label=FBText(node[@"label"]);
    if(label.length){if(!labels[label])labels[label]=[NSMutableArray array];[labels[label] addObject:node];}
    for(NSDictionary *child in node[@"children"]) [self filterNodes:child into:labels];
}
- (BOOL)filterNode:(NSDictionary *)node inside:(NSArray *)frame {
    NSArray *a=node[@"frame"];
    if(![a isKindOfClass:NSArray.class]||a.count!=4||![frame isKindOfClass:NSArray.class]||frame.count!=4||![node[@"enabled"] boolValue])return NO;
    for(id v in a)if(![v isKindOfClass:NSNumber.class]||!isfinite([v doubleValue]))return NO;
    return [a[2] doubleValue]>0 && [a[3] doubleValue]>0 && [a[0] doubleValue]>=[frame[0] doubleValue] && [a[1] doubleValue]>=[frame[1] doubleValue] && [a[0] doubleValue]+[a[2] doubleValue]<=[frame[0] doubleValue]+[frame[2] doubleValue]+0.5 && [a[1] doubleValue]+[a[3] doubleValue]<=[frame[1] doubleValue]+[frame[3] doubleValue]+0.5;
}
- (void)findInventoryFilter:(NSDictionary *)node viewport:(NSArray *)viewport scopes:(NSMutableArray *)scopes {
    NSUInteger before=scopes.count;
    for(NSDictionary *child in node[@"children"]) [self findInventoryFilter:child viewport:viewport scopes:scopes];
    if(scopes.count!=before)return; // Keep only deepest distinct forms.
    NSMutableDictionary *labels=[NSMutableDictionary dictionary];[self filterNodes:node into:labels];
    for(NSString *label in @[@"重置",@"确定"]) if([labels[label] count]!=1)return;
    NSDictionary *groups=@{@"仓库":@"仓库, 已选, ",@"库存数":@"库存数, 负库存, 零库存, 正库存",@"商品单位":@"商品单位, 基本单位, 库存单位, 采购单位, 批发单位, 配送单位",@"商品查询":@"商品查询, 过滤成分商品, 过滤多规格商品"};
    for(NSString *group in groups){NSUInteger matches=[labels[group] count];for(NSString *label in labels)if(([group isEqual:@"仓库"]?[label hasPrefix:groups[group]]:[label isEqual:groups[group]]))matches+=[labels[label] count];if(matches!=1)return;}
    NSArray *f=node[@"frame"];
    if(![self filterNode:node inside:viewport]||[f[1] doubleValue]<[viewport[1] doubleValue]+[viewport[3] doubleValue]*0.1||[f[2] doubleValue]<[viewport[2] doubleValue]*0.8)return;
    for(NSString *label in labels) for(NSDictionary *n in labels[label]){
        if(![label isEqual:@"重置"]&&![label isEqual:@"确定"]&&[self mutationDangerous:n])return;
    }
    NSDictionary *apply=[labels[@"确定"] firstObject],*reset=[labels[@"重置"] firstObject];
    if(![FBText(apply[@"kind"]) isEqual:@"button"]||![FBText(reset[@"kind"]) isEqual:@"button"]||![self filterNode:apply inside:f]||![self filterNode:reset inside:f])return;
    if(FBText(apply[@"identifier"]).length || [apply[@"children"] count])return;
    [scopes addObject:node];
}
- (NSDictionary *)filterProjection:(NSDictionary *)raw projected:(NSDictionary *)projected scope:(NSDictionary *)scope inside:(BOOL)inside {
    inside=inside||raw==scope;
    NSMutableDictionary *result=[projected mutableCopy];
    if(!inside){result[@"readOnlyClick"]=@NO;result[@"readOnlyScroll"]=@NO;}
    if(inside && [FBText(raw[@"label"]) isEqual:@"确定"] && [FBText(raw[@"kind"]) isEqual:@"button"] && [raw[@"enabled"] boolValue])result[@"readOnlyClick"]=@YES;
    NSMutableArray *children=[NSMutableArray array];
    NSArray *rawChildren=raw[@"children"] ?: @[],*projectedChildren=projected[@"children"] ?: @[];
    for(NSUInteger i=0;i<rawChildren.count;i++)[children addObject:[self filterProjection:rawChildren[i] projected:projectedChildren[i] scope:scope inside:inside]];
    result[@"children"]=children;return result;
}
- (NSDictionary *)navigationProjection:(NSDictionary *)raw projected:(NSDictionary *)projected siblings:(NSArray *)siblings viewport:(NSArray *)viewport {
    NSMutableDictionary *result=[projected mutableCopy];
    NSArray *f=raw[@"frame"];
    BOOL geometry=[f isKindOfClass:NSArray.class]&&f.count==4&&[viewport isKindOfClass:NSArray.class]&&viewport.count==4;
    BOOL title=geometry && [FBText(raw[@"kind"]) isEqual:@"staticText"] && ([self.allowed containsObject:FBText(raw[@"label"])] || (self.inventoryFilterReviewed && [FBText(raw[@"label"]) isEqual:@"全部应用"])) && fabs([f[0] doubleValue]+[f[2] doubleValue]/2-([viewport[0] doubleValue]+[viewport[2] doubleValue]/2))<24 && [f[1] doubleValue]>=20 && [f[1] doubleValue]<100;
    if(title)result[@"readOnlyClick"]=@NO;
    if(geometry && self.inventoryFilterReviewed && [FBText(raw[@"kind"]) isEqual:@"other"] && !FBText(raw[@"label"]).length && !FBText(raw[@"identifier"]).length && [raw[@"enabled"] boolValue] && ![self dangerousSubtree:raw] && [f[0] doubleValue]>=0 && [f[0] doubleValue]<=24 && [f[1] doubleValue]>=20 && [f[1] doubleValue]<=100 && [f[2] doubleValue]>=16 && [f[2] doubleValue]<=60 && [f[3] doubleValue]>=28 && [f[3] doubleValue]<=60){
        NSUInteger titles=0,arrows=0;
        for(NSDictionary *n in siblings){NSArray *a=n[@"frame"];if(![a isKindOfClass:NSArray.class]||a.count!=4)continue;
            if([FBText(n[@"kind"]) isEqual:@"staticText"] && ([self.allowed containsObject:FBText(n[@"label"])] || (self.inventoryFilterReviewed && [FBText(n[@"label"]) isEqual:@"全部应用"])) && fabs([a[0] doubleValue]+[a[2] doubleValue]/2-([viewport[0] doubleValue]+[viewport[2] doubleValue]/2))<24 && fabs([a[1] doubleValue]+[a[3] doubleValue]/2-[f[1] doubleValue]-[f[3] doubleValue]/2)<20)titles++;
            if([FBText(n[@"kind"]) isEqual:@"other"]&&!FBText(n[@"label"]).length&&[a[0] doubleValue]>=0&&[a[0] doubleValue]<=24&&[a[1] doubleValue]>=20&&[a[1] doubleValue]<=100&&[a[2] doubleValue]>=16&&[a[2] doubleValue]<=60&&[a[3] doubleValue]>=28&&[a[3] doubleValue]<=60)arrows++;
        }
        if(titles==1 && arrows==1)result[@"readOnlyClick"]=@YES;
    }
    NSMutableArray *children=[NSMutableArray array];NSArray *a=raw[@"children"] ?: @[],*b=projected[@"children"] ?: @[];
    for(NSUInteger i=0;i<a.count;i++)[children addObject:[self navigationProjection:a[i] projected:b[i] siblings:a viewport:viewport]];
    result[@"children"]=children;return result;
}
- (BOOL)allowsEdgeBackForTarget:(NSDictionary *)target inSnapshot:(NSDictionary *)snapshot {
    if(!self.inventoryFilterReviewed || [snapshot[@"inputVisible"] boolValue] || [self hasBlockingOverlay:snapshot] || ![target[@"recognition"] isEqual:@"inferred_header_back"])return NO;
    NSMutableArray *scopes=[NSMutableArray array];[self findInventoryFilter:snapshot viewport:snapshot[@"frame"] scopes:scopes];if(scopes.count)return NO;
    return [self allowsAction:@{@"act":@"CLICK",@"pos":target[@"bounds"]} target:target inSnapshot:snapshot];
}
// A reviewed catalogue scroll is a navigation gesture, not a click on its
// descendants. Mutation buttons remain excluded by the ordinary projection.
- (NSDictionary *)catalogueScroll:(NSDictionary *)raw projected:(NSDictionary *)projected viewport:(NSArray *)v unsafe:(BOOL)unsafe {
    NSMutableDictionary *out=[projected mutableCopy];
    BOOL blocked=unsafe || [self dangerous:raw];
    NSArray*f=raw[@"frame"];
    if (!blocked && [raw[@"kind"] isEqual:@"scrollView"] && f.count==4 && v.count==4 &&
        [f[2] doubleValue]>=[v[2] doubleValue]*0.9 && [f[3] doubleValue]>[v[3] doubleValue]*0.5)
        out[@"readOnlyScroll"]=@YES;
    NSMutableArray*children=[NSMutableArray array];NSArray*a=raw[@"children"] ?: @[],*b=projected[@"children"] ?: @[];
    for(NSUInteger i=0;i<a.count;i++)[children addObject:[self catalogueScroll:a[i] projected:b[i] viewport:v unsafe:blocked]];
    out[@"children"]=children;return out;
}
- (NSDictionary *)projectSnapshot:(NSDictionary *)snapshot {
    if(!self.readOnly)return snapshot;
    NSDictionary *projected=[self project:snapshot unsafeAncestor:[self hasBlockingOverlay:snapshot]];
    if(!self.valid||[self hasBlockingOverlay:snapshot])return projected;
    projected=[self navigationProjection:snapshot projected:projected siblings:@[] viewport:snapshot[@"frame"]];
    if(!self.inventoryFilterReviewed)return projected;
    NSMutableDictionary *labels=[NSMutableDictionary dictionary];[self filterNodes:snapshot into:labels];
    if([labels[@"全部应用"] count] && [labels[@"商品档案"] count] && [labels[@"供应商管理"] count] && ![snapshot[@"inputVisible"] boolValue])
        projected=[self catalogueScroll:snapshot projected:projected viewport:snapshot[@"frame"] unsafe:NO];
    if(![labels[@"库存查询"] count])return projected;
    NSMutableArray *scopes=[NSMutableArray array];[self findInventoryFilter:snapshot viewport:snapshot[@"frame"] scopes:scopes];
    if(scopes.count!=1)return projected;
    return [self filterProjection:snapshot projected:projected scope:scopes[0] inside:NO];
}
- (BOOL)allowsAction:(NSDictionary *)action target:(NSDictionary *)target inSnapshot:(NSDictionary *)snapshot {
    if (!self.readOnly) return YES;
    if (!self.valid || !snapshot || !target || (action[@"text"] && (![action[@"text"] isKindOfClass:NSString.class] || [action[@"text"] length]))) return NO;
    NSString *act=FBText(action[@"act"]);
    if (![act isEqual:@"CLICK"] && ![@[@"SCROLL_TOP_DOWN",@"SCROLL_BOTTOM_UP",@"SCROLL_BOTTOM_UP_N",@"SCROLL_LEFT_RIGHT",@"SCROLL_RIGHT_LEFT"] containsObject:act]) return NO;
    NSDictionary *page=[FBTreeAdapter pageFromSnapshot:[self projectSnapshot:snapshot] bundleID:@""];
    NSUInteger matches=0;
    for (NSDictionary *candidate in page[@"candidates"]) {
        // Preserve both raw identity and exact original geometry, not merely overlapping bounds.
        BOOL same=YES;
        for (NSString *key in @[@"identifier",@"label",@"type",@"nativePath",@"originalBounds",@"liveMatchCount"])
            if (![candidate[key] isEqual:target[key]]) same=NO;
        if (same && [FBTreeAdapter targetForAction:action candidates:@[candidate]]) matches++;
    }
    return matches==1;
}
- (BOOL)knownContextExpired:(NSDictionary *)page atTime:(NSTimeInterval)time {
    if (!self.readOnly) return NO;
    // Novelty is an unordered set of reviewed semantic identities. Geometry,
    // accessibility traversal paths, identifiers, input visibility, and unrelated tree churn
    // cannot extend the exploration budget. This is not business coverage.
    NSMutableSet *identities=[NSMutableSet set];
    for (NSDictionary *candidate in page[@"candidates"]) {
        // Only click labels were explicitly reviewed. Scroll labels and all
        // generated accessibility identifiers can change on every snapshot.
        BOOL reviewedClick=[candidate[@"clickable"] boolValue] && [self.allowed containsObject:candidate[@"label"]];
        if (!reviewedClick && ![candidate[@"scrollable"] boolValue]) continue;
        NSArray *identity=reviewedClick
            ? @[@"reviewed_click",candidate[@"label"],candidate[@"type"] ?: @0]
            : @[@"scroll",candidate[@"type"] ?: @0];
        [identities addObject:[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:identity options:0 error:nil] encoding:NSUTF8StringEncoding]];
    }
    NSString *key=[[identities.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"\n"];
    if (!self.started || ![self.seenContexts containsObject:key]) {
        self.started=YES;
        self.lastNovelty=time;
        [self.seenContexts addObject:key];
    }
    return time-self.lastNovelty>=self.noveltySeconds;
}
@end

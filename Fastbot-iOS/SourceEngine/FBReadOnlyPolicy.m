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
- (void)filterNodes:(NSDictionary *)node into:(NSMutableDictionary *)labels {
    NSString *label=FBText(node[@"label"]);
    if(label.length){if(!labels[label])labels[label]=[NSMutableArray array];[labels[label] addObject:node];}
    for(NSDictionary *child in node[@"children"]) [self filterNodes:child into:labels];
}
- (BOOL)knownDevelopmentNotice:(NSDictionary *)snapshot environment:(NSDictionary *)env {
    if (self.readOnly || ![env[@"FASTBOT_DEV_404"] isEqual:@"1"] ||
        ![env[@"BUNDLEID"] isEqual:@"org.reactjs.native.example.xlb.test"]) return NO;
    NSString *message=@"console.error: [globalContract] 获取版本信息失败: Error: fetch grayRules.json HTTP 404";
    if (![[self runtimeErrorInSnapshot:snapshot] isEqual:message]) return NO;
    NSMutableDictionary *labels=[NSMutableDictionary dictionary];
    [self filterNodes:snapshot into:labels];
    for (NSString *label in labels)
        if ([label hasPrefix:@"console.error:"] && ![label isEqual:message]) return NO;
    return [labels[message] count]==1;
}
- (NSString *)runtimeErrorInSnapshot:(NSDictionary *)snapshot {
    NSMutableDictionary *labels=[NSMutableDictionary dictionary];[self filterNodes:snapshot into:labels];
    for(NSString *name in @[@"Dismiss",@"Reload JS"]){
        NSUInteger buttons=0;for(NSDictionary *node in labels[name])if([node[@"kind"] isEqual:@"button"])buttons++;
        if(buttons!=1)return nil;
    }
    for(NSString *label in labels)if([label hasPrefix:@"console.error:"])
        for(NSDictionary *node in labels[label])if([node[@"kind"] isEqual:@"staticText"])return label;
    return nil;
}
- (NSDictionary *)projectSnapshot:(NSDictionary *)snapshot {
    return self.readOnly ? [self project:snapshot unsafeAncestor:[self hasBlockingOverlay:snapshot]] : snapshot;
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

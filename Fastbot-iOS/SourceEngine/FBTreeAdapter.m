#import "FBInteractionEvidence.h"
#import "FBTreeAdapter.h"
#import <math.h>
#import <CommonCrypto/CommonDigest.h>
static NSString *str(id x) { return [x isKindOfClass:NSString.class] ? x : @""; }
static NSString *token(NSString *value) {
    NSData *input = [value dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(input.bytes, (CC_LONG)input.length, bytes);
    NSMutableString *result = [NSMutableString string];
    for (int i = 0; i < 12; i++) [result appendFormat:@"%02x", bytes[i]];
    return result;
}
static NSString *normalizedValue(NSString *value) {
    return [value stringByReplacingOccurrencesOfString:@"[0-9]+" withString:@"#"
        options:NSRegularExpressionSearch range:NSMakeRange(0,value.length)];
}
// A set of roles collapses repeated list rows. Instance data never enters the scene digest.
static NSDictionary *projection(NSString *activity, NSMutableArray *items) {
    NSMutableSet *structure = [NSMutableSet set];
    NSMutableArray *content = [NSMutableArray array];
    for (NSUInteger i = 0; i < items.count; ++i) {
        NSMutableDictionary *c = [items[i] mutableCopy];
        NSString *identity = [str(c[@"identifier"]) length] ? c[@"identifier"] : str(c[@"label"]);
        NSArray *path = c[@"nativePath"];
        NSString *role = [NSString stringWithFormat:@"%@/%lu/%@/%@/%@", c[@"role"],
            (unsigned long)path.count, c[@"clickable"], c[@"scrollable"], c[@"navigationGroup"] ?: @""];
        if (c[@"navigationTabID"] || [c[@"recognition"] isEqual:@"inferred_header_back"] ||
            [c[@"role"] isEqual:@"button"]) {
            role = [role stringByAppendingFormat:@"/%@", normalizedValue(identity)];
        }
        [structure addObject:role];
        [content addObject:str(c[@"label"])];
        c[@"entryToken"] = c[@"navigationTabID"] ? token(c[@"navigationTabID"]) :
            token([NSString stringWithFormat:@"%@/%@/%@", role, normalizedValue(identity),
                   path.count ? path.lastObject : c[@"path"]]);
        items[i] = c;
    }
    NSString *title = [activity hasPrefix:@"ios-source-"] ? @"layout" : normalizedValue(activity);
    return @{@"structureToken":token([title stringByAppendingFormat:@"|%@", [structure.allObjects sortedArrayUsingSelector:@selector(compare:)]]),
             @"instanceToken":token([content componentsJoinedByString:@"|"])};
}
static NSString *escape(NSString *s) {
    for (NSArray *p in @[
             @[ @"&", @"&amp;" ], @[ @"<", @"&lt;" ], @[ @">", @"&gt;" ], @[ @"\"", @"&quot;" ],
             @[ @"'", @"&apos;" ]
         ])
        s = [s stringByReplacingOccurrencesOfString:p[0] withString:p[1]];
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 32 || c == 9 || c == 10 || c == 13)
            [safe appendFormat:@"%C", c];
    }
    return safe;
}
static BOOL numbers(id a) {
    if (![a isKindOfClass:NSArray.class] || [a count] != 4)
        return NO;
    for (id n in a)
        if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue]))
            return NO;
    return YES;
}
static NSString *klass(NSString *k) {
    NSDictionary *m = @{
        @"button" : @"Button",
        @"cell" : @"Button",
        @"link" : @"Button",
        @"switch" : @"Switch",
        @"textField" : @"EditText",
        @"secureTextField" : @"EditText",
        @"textView" : @"EditText",
        @"scrollView" : @"ScrollView",
        @"table" : @"ScrollView",
        @"collectionView" : @"ScrollView",
        @"webView" : @"WebView",
        @"staticText" : @"TextView"
    };
    return [@"android.widget." stringByAppendingString:m[k] ?: @"FrameLayout"];
}
// This is a candidate heuristic, not proof of an accessibility action trait.
static BOOL inferredLabelTarget(NSString *kind, NSString *label, double w, double h, double screenWidth) {
    if (![@[@"other", @"staticText"] containsObject:kind] || !label.length || label.length > 80 ||
        [label rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
        return NO;
    // Only inferred labels pass through here. Native buttons keep their role.
    static NSRegularExpression *progress;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        progress = [NSRegularExpression regularExpressionWithPattern:
            @"^(?:loading|processing(?: assets)?|please wait|正在加载(?:图片|头像|内容|数据|资源)?|加载中|处理中|正在处理|请稍候|请稍等|正在处理资源)(?:[ .…]+)?(?:[0-9]{1,3}%)?$"
            options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSString *trimmed = [label stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([progress firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)]) return NO;
    NSString *lower = label.lowercaseString;
    if ([lower containsString:@"滚动条"] || [lower containsString:@"scroll bar"] ||
        [lower containsString:@"scrollbar"])
        return NO;
    return w >= 8 && h >= 8 && h <= 88 && w <= screenWidth;
}
static BOOL pageCounter(NSString *label) {
    return [label rangeOfString:@"^\\s*[0-9]+\\s*/\\s*[0-9]+\\s*$"
                       options:NSRegularExpressionSearch].location != NSNotFound;
}
static BOOL isAccountCancellation(NSString *label) {
    NSString *title = [[label stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if ([title hasPrefix:@"取消"] || [title hasPrefix:@"暂不"] || [title hasPrefix:@"不注销"] ||
        [title hasPrefix:@"cancel "] || [title hasPrefix:@"keep "] || [title hasPrefix:@"do not "]) return NO;
    return [title containsString:@"注销"] || [title containsString:@"註銷"] ||
        [title containsString:@"delete account"] || [title containsString:@"delete my account"] ||
        [title containsString:@"close account"] || [title containsString:@"deactivate account"] ||
        [title containsString:@"deregister"];
}
static BOOL containsCounter(NSDictionary *node) {
    if (![node isKindOfClass:NSDictionary.class]) return NO;
    if (pageCounter(str(node[@"label"]))) return YES;
    for (NSDictionary *child in node[@"children"])
        if (containsCounter(child)) return YES;
    return NO;
}
static BOOL hasAlignedHeaderTitle(NSArray *nodes, NSArray *screen, double centerY, NSUInteger depth) {
    for (NSDictionary *node in nodes) {
        NSArray *frame = node[@"frame"];
        if ([node[@"kind"] isEqual:@"staticText"] && str(node[@"label"]).length && numbers(frame) &&
            fabs([frame[0] doubleValue] + [frame[2] doubleValue]/2 -
                ([screen[0] doubleValue] + [screen[2] doubleValue])/2) < 24 &&
            fabs([frame[1] doubleValue] + [frame[3] doubleValue]/2 - centerY) < 20) return YES;
        if (depth && [node[@"kind"] isEqual:@"other"] && !str(node[@"label"]).length &&
            hasAlignedHeaderTitle(node[@"children"], screen, centerY, depth - 1)) return YES;
    }
    return NO;
}

static BOOL hasSegmentedHeader(NSArray *siblings, NSArray *screen, double centerY) {
    double centerX = ([screen[0] doubleValue] + [screen[2] doubleValue]) / 2;
    double leftEdge = -INFINITY, rightEdge = INFINITY;
    for (NSDictionary *item in siblings) {
        NSArray *frame = item[@"frame"];
        if (![@[@"other", @"button", @"tab"] containsObject:str(item[@"kind"])] ||
            !str(item[@"label"]).length || !numbers(frame)) continue;
        double x = [frame[0] doubleValue], w = [frame[2] doubleValue], h = [frame[3] doubleValue];
        if (w < 28 || h < 18 || h > 54 ||
            fabs([frame[1] doubleValue] + h/2 - centerY) > 12) continue;
        if (x + w <= centerX && centerX - x <= 120) leftEdge = MAX(leftEdge, x + w);
        if (x >= centerX && x + w - centerX <= 120) rightEdge = MIN(rightEdge, x);
    }
    return rightEdge - leftEdge <= 80;
}

static BOOL headerBack(NSDictionary *node, NSArray *siblings, NSArray *screen, NSArray *headerChildren) {
    if (![str(node[@"kind"]) isEqual:@"other"] || str(node[@"label"]).length ||
        !numbers(node[@"frame"]) || !numbers(screen)) return NO;
    NSArray *f = node[@"frame"];
    double x=[f[0] doubleValue], y=[f[1] doubleValue], w=[f[2] doubleValue], h=[f[3] doubleValue];
    if (x < 0 || x > 24 || y < 20 || y > 100 || w < 16 || w > 60 || h < 28 || h > 60) return NO;
    if (headerChildren && [node[@"children"] count]) return NO;
    return hasAlignedHeaderTitle(siblings, screen, y+h/2, headerChildren ? 2 : 0) ||
        hasAlignedHeaderTitle(headerChildren, screen, y+h/2, 2) ||
        (![node[@"children"] count] &&
         (hasSegmentedHeader(siblings, screen, y+h/2) || hasSegmentedHeader(headerChildren, screen, y+h/2)));
}

static NSString *drawerExitGesture(NSDictionary *node, NSArray *screen) {
    if (!numbers(screen)) return nil;
    NSArray *children = node[@"children"];
    if ([node[@"kind"] isEqual:@"other"] && children.count == 2 && numbers(node[@"frame"])) {
        NSArray *outer = node[@"frame"];
        double x = [screen[0] doubleValue], y = [screen[1] doubleValue];
        double w = [screen[2] doubleValue] - x, h = [screen[3] doubleValue] - y;
        NSDictionary *backdrop = children[0], *panel = children[1];
        NSArray *f = backdrop[@"frame"], *p = panel[@"frame"];
        if ([backdrop[@"kind"] isEqual:@"other"] && !str(backdrop[@"label"]).length &&
            ![backdrop[@"children"] count] && [f isEqual:outer] &&
            [panel[@"kind"] isEqual:@"other"] && [panel[@"children"] count] >= 2 && numbers(p) &&
            fabs([outer[0] doubleValue] - x) <= 2 && fabs([outer[1] doubleValue] - y) <= 2 &&
            fabs([outer[2] doubleValue] - w) <= 2 && fabs([outer[3] doubleValue] - h) <= 2 &&
            fabs([p[1] doubleValue] - y) <= 2 && fabs([p[3] doubleValue] - h) <= 2 &&
            [p[2] doubleValue] >= w * .60 && [p[2] doubleValue] <= w * .92) {
            if (fabs([p[0] doubleValue] - x) <= 2) return @"drawer_swipe_left";
            if (fabs([p[0] doubleValue] + [p[2] doubleValue] - x - w) <= 2) return @"drawer_swipe_right";
        }
    }
    for (NSDictionary *child in children) {
        NSString *gesture = drawerExitGesture(child, screen);
        if (gesture) return gesture;
    }
    return nil;
}
static BOOL nativeClickDescendant(NSDictionary *node, NSArray *frame) {
    for (NSDictionary *child in node[@"children"]) {
        if (![child isKindOfClass:NSDictionary.class] || (child[@"enabled"] && ![child[@"enabled"] boolValue])) continue;
        NSString *kind=str(child[@"kind"]);
        BOOL native=[@[@"button",@"cell",@"link",@"switch",@"textField",@"secureTextField",@"textView"] containsObject:kind];
        if (native && numbers(child[@"frame"])) {
            BOOL same=YES;
            for (NSUInteger i=0;i<4;i++) if (fabs([frame[i] doubleValue]-[child[@"frame"][i] doubleValue])>0.5) same=NO;
            if (same) return YES;
        }
        if (nativeClickDescendant(child,frame)) return YES;
    }
    return NO;
}
static NSString *liveKey(NSDictionary *n, NSString *label) {
    return [NSString stringWithFormat:@"%@|%@|%@|%@", n[@"type"] ?: @0,
            str(n[@"identifier"]), label, n[@"frame"] ?: @[]];
}
static void collectTabControls(NSDictionary *node, NSUInteger wrapperDepth, NSMutableArray *controls) {
    for (NSDictionary *child in node[@"children"]) {
        if (child[@"enabled"] && ![child[@"enabled"] boolValue]) continue;
        NSString *kind = child[@"kind"];
        if ([@[@"button", @"tab"] containsObject:kind ?: @""]) {
            [controls addObject:child];
        } else if (wrapperDepth && [kind isEqual:@"other"] && !str(child[@"label"]).length) {
            collectTabControls(child, wrapperDepth - 1, controls);
        }
    }
}

// Key by snapshot node identity so a duplicate label elsewhere cannot inherit a Tab.
static NSDictionary<NSValue *, NSDictionary *> *navigationTabs(NSDictionary *node, NSArray *screen) {
    if (!numbers(screen) || !numbers(node[@"frame"])) return nil;
    NSArray *frame = node[@"frame"];
    double width = [screen[2] doubleValue] - [screen[0] doubleValue];
    double height = [screen[3] doubleValue] - [screen[1] doubleValue];
    BOOL native = [node[@"kind"] isEqual:@"tabBar"] || [node[@"kind"] isEqual:@"tabGroup"];
    if (native && ([frame[2] doubleValue] < width * .6 ||
                   [frame[1] doubleValue] < [screen[1] doubleValue] + height * .78)) return nil;
    if (!native && (![node[@"kind"] isEqual:@"other"] || [frame[2] doubleValue] < width * 0.6 ||
        [frame[1] doubleValue] < [screen[1] doubleValue] + height * 0.8 || [frame[3] doubleValue] > 100)) return nil;

    NSMutableDictionary *labels = [NSMutableDictionary dictionary];
    NSUInteger selected = 0;
    double right = -INFINITY;
    NSMutableArray *controls = [NSMutableArray array];
    collectTabControls(node, native ? 3 : 0, controls);
    double rowCenter = 0;
    for (NSDictionary *child in controls) {
        NSArray *f = child[@"frame"];
        NSString *label = str(child[@"label"]);
        if (!numbers(f) || !label.length || labels[label] ||
            [f[0] doubleValue] < right - 1 || [f[2] doubleValue] <= 0 || [f[3] doubleValue] <= 0) return nil;
        double top = [f[1] doubleValue], bottom = top + [f[3] doubleValue];
        double barTop = [frame[1] doubleValue], barBottom = barTop + [frame[3] doubleValue];
        if (native) {
            double center = (top + bottom) / 2;
            if ([f[0] doubleValue] < [screen[0] doubleValue] ||
                [f[0] doubleValue] + [f[2] doubleValue] > [screen[2] doubleValue] ||
                top < [screen[1] doubleValue] || bottom > [screen[3] doubleValue] ||
                bottom <= barTop || top >= barBottom ||
                (labels.count && fabs(center - rowCenter) > 12)) return nil;
            if (!labels.count) rowCenter = center;
        } else if (top < barTop - 1 || bottom > barBottom + 1) {
            return nil;
        }
        right = [f[0] doubleValue] + [f[2] doubleValue];
        labels[label] = child;
        if ([child[@"selected"] boolValue]) ++selected;
    }
    // A More-style subpage may retain its bottom bar with no current item.
    // The explorer still requires a previously verified group before use.
    if (labels.count < 2 || (selected != 1 && !(native && selected==0 && labels.count>=3))) return nil;
    NSMutableString *group = [NSMutableString stringWithString:@"fastbot:navigation:"];
    for (NSString *label in [labels.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [group appendFormat:@"%lu:%@", (unsigned long)label.length, label];
    BOOL fullyVisible = [frame[0] doubleValue] >= [screen[0] doubleValue] &&
        [frame[0] doubleValue] + [frame[2] doubleValue] <= [screen[2] doubleValue] &&
        [frame[1] doubleValue] >= [screen[1] doubleValue] &&
        [frame[1] doubleValue] + [frame[3] doubleValue] <= [screen[3] doubleValue];
    NSMutableDictionary *ids = [NSMutableDictionary dictionary];
    for (NSString *label in labels) {
        NSString *identity = [NSString stringWithFormat:@"%@/%lu:%@", group, (unsigned long)label.length, label];
        ids[[NSValue valueWithNonretainedObject:labels[label]]] =
            @{@"id":identity, @"group":group, @"fullyVisible":@(fullyVisible), @"nativeBottomBar":@(native)};
    }
    return ids;
}

// Group only explicit repeated native data rows. Uncertain menu/grid cells
// retain their individual operation identities and are not inferred as records.
static NSString *recordRowShape(NSDictionary *child, NSDictionary *parent) {
    if (![child[@"kind"] isEqual:@"cell"] || !numbers(child[@"frame"]) || !numbers(parent[@"frame"])) return nil;
    if ([child[@"frame"][2] doubleValue] < .7*[parent[@"frame"][2] doubleValue]) return nil;
    NSString *label = str(child[@"label"]);
    NSMutableArray *roles = [NSMutableArray array];
    NSUInteger textFields = 0;
    for (NSDictionary *descendant in child[@"children"]) {
        NSString *kind = str(descendant[@"kind"]);
        [roles addObject:kind];
        if ([kind isEqual:@"staticText"] && str(descendant[@"label"]).length) ++textFields;
    }
    // Numeric data or several independent text fields provides conservative
    // evidence of a record. Single-label menu cells remain exact entries.
    BOOL numeric = ![normalizedValue(label) isEqual:label];
    if (!numeric && textFields < 2) return nil;
    return [NSString stringWithFormat:@"cell/%@/%@",roles,textFields>=2 ? @"multiple_fields" : normalizedValue(label)];
}
static BOOL dismissLabelMatchesTitle(NSString *label, NSString *title);
static BOOL sheetHeaderDismiss(NSDictionary *child, NSDictionary *parent, NSArray *screen) {
    if (![child[@"kind"] isEqual:@"button"] || ![@[@"other",@"sheet"] containsObject:parent[@"kind"]] ||
        !numbers(child[@"frame"]) || !numbers(parent[@"frame"]) || !numbers(screen)) return NO;
    NSArray *p=parent[@"frame"], *f=child[@"frame"];
    double x=[p[0] doubleValue], y=[p[1] doubleValue], w=[p[2] doubleValue], h=[p[3] doubleValue];
    double sx=[screen[0] doubleValue], sy=[screen[1] doubleValue], sw=[screen[2] doubleValue]-sx, sh=[screen[3] doubleValue]-sy;
    double bx=[f[0] doubleValue], by=[f[1] doubleValue], bw=[f[2] doubleValue], bh=[f[3] doubleValue];
    if(w<sw*.8 || h<sh*.4 || y-sy<48 || fabs(y+h-[screen[3] doubleValue])>24 ||
       bx<x || bx+bw>x+w || bw<=0 || bw>90 || bh<=0 || bh>60 || by<y || by-y>50 ||
       (bx-x>32 && x+w-bx-bw>32)) return NO;
    for(NSDictionary *sibling in parent[@"children"]) {
        if(![sibling[@"kind"] isEqual:@"staticText"] || !numbers(sibling[@"frame"])) continue;
        NSArray *t=sibling[@"frame"];
        if(fabs([t[0] doubleValue]+[t[2] doubleValue]/2-x-w/2)>24 ||
           fabs([t[1] doubleValue]+[t[3] doubleValue]/2-by-bh/2)>16) continue;
        if(dismissLabelMatchesTitle(str(child[@"label"]),str(sibling[@"label"]))) return YES;
    }
    return NO;
}
// In a system photo picker a cell tap can immediately commit a selection.
static BOOL photoFooter(NSDictionary *node, NSUInteger depth) {
    for (NSDictionary *child in node[@"children"]) {
        if (depth && [child[@"kind"] isEqual:@"other"] && photoFooter(child,depth-1)) return YES;
        NSString *label=str(child[@"label"]);
        if ([child[@"kind"] isEqual:@"staticText"] &&
            ([label containsString:@"张照片"] || [label containsString:@"張照片"] ||
             [label.lowercaseString hasSuffix:@" photos"])) return YES;
    }
    return NO;
}
// Require a full-size native dismissal shield plus a bottom-aligned
// content sibling. Geometry alone must never hide ordinary list items.
static BOOL dismissalShield(NSDictionary *node, NSArray *screen) {
    NSArray *f=node[@"frame"], *children=node[@"children"];
    if (!numbers(f) || !numbers(screen) || children.count!=2 ||
        ![node[@"kind"] isEqual:@"other"] || [f[2] doubleValue]<.9*([screen[2] doubleValue]-[screen[0] doubleValue]) ||
        [f[3] doubleValue]<.65*([screen[3] doubleValue]-[screen[1] doubleValue])) return NO;
    NSDictionary *shield=children[0], *panel=children[1];
    NSString *name=str(shield[@"label"]).lowercaseString;
    NSArray *p=panel[@"frame"];
    if (![shield[@"kind"] isEqual:@"button"] || ![shield[@"frame"] isEqual:f] ||
        (shield[@"enabled"] && ![shield[@"enabled"] boolValue]) || nativeClickDescendant(shield,f) ||
        !([name hasPrefix:@"关闭"] || [name hasPrefix:@"close"] || [name hasPrefix:@"dismiss"]) ||
        !numbers(p) || ![panel[@"children"] count]) return NO;
    return [p[2] doubleValue]>=[f[2] doubleValue]*.8 && [p[3] doubleValue]>60 &&
        [p[1] doubleValue]>[f[1] doubleValue]+48 &&
        fabs([p[1] doubleValue]+[p[3] doubleValue]-[f[1] doubleValue]-[f[3] doubleValue])<=2;
}
static void collectSheetDismissHints(NSDictionary *parent, NSArray *screen, NSMutableArray *hints) {
    if (hints.count>1 || !numbers(screen) || ![parent isKindOfClass:NSDictionary.class]) return;
    NSArray *p=parent[@"frame"];
    if (numbers(p) && [@[@"other",@"sheet"] containsObject:parent[@"kind"]]) {
        double x=[p[0] doubleValue],y=[p[1] doubleValue],w=[p[2] doubleValue],h=[p[3] doubleValue];
        double sw=[screen[2] doubleValue]-[screen[0] doubleValue],sh=[screen[3] doubleValue]-[screen[1] doubleValue];
        if(w>=sw*.8 && h>=sh*.18 && y-[screen[1] doubleValue]>=48 && fabs(y+h-[screen[3] doubleValue])<=24) {
            for(NSDictionary *child in parent[@"children"]) {
                NSArray *f=child[@"frame"];
                BOOL button=[child[@"kind"] isEqual:@"button"];
                if((!button && ![child[@"kind"] isEqual:@"other"]) || str(child[@"label"]).length || str(child[@"identifier"]).length ||
                   str(child[@"value"]).length || [child[@"selected"] boolValue] ||
                   [child[@"children"] count] || (child[@"enabled"] && ![child[@"enabled"] boolValue]) || !numbers(f)) continue;
                double bx=[f[0] doubleValue],by=[f[1] doubleValue],bw=[f[2] doubleValue],bh=[f[3] doubleValue];
                if(bw<12||bw>36||bh<12||bh>36||fabs(bw-bh)>8||by<y||by-y>50||bx+bw>x+w||x+w-bx-bw>32) continue;
                for(NSDictionary *title in parent[@"children"]) {
                    NSArray *t=title[@"frame"];
                    if(![title[@"kind"] isEqual:@"staticText"] || !str(title[@"label"]).length || !numbers(t) ||
                       (fabs([t[0] doubleValue]+[t[2] doubleValue]/2-x-w/2)>24 &&
                        !(button && [t[2] doubleValue]>=w*.45 && [t[0] doubleValue]>=x &&
                          [t[0] doubleValue]+[t[2] doubleValue]<=bx)) ||
                       fabs([t[1] doubleValue]+[t[3] doubleValue]/2-by-bh/2)>16) continue;
                    [hints addObject:@{@"bounds":@[@(bx),@(by),@(bx+bw),@(by+bh)],@"nativePath":child[@"nativePath"] ?: @[],
                        @"title":str(title[@"label"]),@"containerFrame":p}];
                    break;
                }
                if(hints.count>1)return;
            }
        }
    }
    for(NSDictionary *child in parent[@"children"]) collectSheetDismissHints(child,screen,hints);
}

static void walk(NSDictionary *n, NSString *path, NSArray *screen, NSArray *clip, NSString *bundle, NSMutableString *xml,
                 NSMutableString *structure, NSMutableArray *candidates, NSUInteger *count,
                 BOOL ancestorEnabled, NSMutableDictionary *clickRegions, NSMutableDictionary *liveCounts, BOOL isHeaderBack, BOOL insideWeb, NSMutableSet *scrollRegions, NSDictionary *inheritedTabs, NSString *recordFamily, BOOL sheetDismiss, NSArray *headerChildren, BOOL captureSurface) {
    if (![n isKindOfClass:NSDictionary.class] || [FBTreeAdapter isSystemInputContainer:n])
        return;
    (*count)++;
    isHeaderBack = isHeaderBack || [n[@"readOnlyNavigation"] boolValue];
    NSString *kind = str(n[@"kind"]), *ident = str(n[@"identifier"]);
    BOOL secure = [kind isEqual:@"secureTextField"];
    BOOL enabled = ancestorEnabled && ![@[@"keyboard", @"statusBar"] containsObject:kind] &&
                   (!n[@"enabled"] || [n[@"enabled"] boolValue]);
    BOOL editable = [@[ @"textField", @"textView", @"secureTextField" ] containsObject:kind];
    BOOL scroll = [@[ @"scrollView", @"table", @"collectionView", @"webView" ] containsObject:kind];
    BOOL clipsChildren=scroll;
    BOOL click = editable || [@[ @"button", @"tab", @"cell", @"link", @"switch" ] containsObject:kind];
    double l = 0, t = 0, r = 0, b = 0;
    BOOL valid = numbers(n[@"frame"]) && numbers(clip);
    if (valid) {
        NSArray *f = n[@"frame"];
        double x = [f[0] doubleValue], y = [f[1] doubleValue], w = [f[2] doubleValue], h = [f[3] doubleValue];
        l = fmax(x, [clip[0] doubleValue]);
        t = fmax(y, [clip[1] doubleValue]);
        r = fmin(x + w, [clip[2] doubleValue]);
        b = fmin(y + h, [clip[3] doubleValue]);
        valid = w > 0 && h > 0 && r > l && b > t;
    }
    if (!valid) {
        l = 0;
        t = 0;
        r = 0;
        b = 0;
    }
    NSString *label = secure ? @"" : str(n[@"label"]);
    NSDictionary *tab = inheritedTabs[[NSValue valueWithNonretainedObject:n]];
    NSDictionary *tabs = inheritedTabs ?: (enabled && valid && !insideWeb ? navigationTabs(n, screen) : nil);
    BOOL inferred = !tabs && !insideWeb && !click && !pageCounter(label) && valid &&
        inferredLabelTarget(kind, label, [n[@"frame"][2] doubleValue],
                                                          [n[@"frame"][3] doubleValue],
                                                          [screen[2] doubleValue]-[screen[0] doubleValue]);
    if (valid && (inferred || isHeaderBack) && nativeClickDescendant(n,n[@"frame"])) {
        inferred = NO;
        isHeaderBack = NO;
    }
    click = (click || inferred || isHeaderBack) && enabled && valid;
    if (tab) {
        NSArray *frame = n[@"frame"];
        click = click && l == [frame[0] doubleValue] && t == [frame[1] doubleValue] &&
                r == [frame[0] doubleValue] + [frame[2] doubleValue] &&
                b == [frame[1] doubleValue] + [frame[3] doubleValue];
    }
    NSString *liveIdentity = liveKey(n, label);
    if (enabled && valid)
        liveCounts[liveIdentity] = @([liveCounts[liveIdentity] unsignedIntegerValue] + 1);
    NSString *region = [NSString stringWithFormat:@"%.0f,%.0f,%.0f,%.0f", l,t,r,b];
    NSMutableSet *regionIdentities=clickRegions[region];
    if (click && [regionIdentities containsObject:liveIdentity]) click=NO;
    if (click) {
        if (!regionIdentities) { regionIdentities=[NSMutableSet set];clickRegions[region]=regionIdentities; }
        [regionIdentities addObject:liveIdentity];
    }
    BOOL mediaGrid=[kind isEqual:@"collectionView"] && photoFooter(n,2);
    scroll = scroll && !mediaGrid && enabled && valid && ![scrollRegions containsObject:region];
    if (scroll) [scrollRegions addObject:region];
    if (n[@"readOnlyClick"]) click = click && [n[@"readOnlyClick"] boolValue];
    if (click && (isAccountCancellation(label) || FBUnsafeInteraction(label) || FBUnsafeInteraction(ident))) click = NO;
    if (click && !label.length) {
        for (NSDictionary *child in n[@"children"]) {
            if (isAccountCancellation(str(child[@"label"])) || FBUnsafeInteraction(str(child[@"label"]))) { click = NO; break; }
        }
    }
    if (captureSurface) {
        scroll=NO;
        click=click && [kind isEqual:@"button"] && [@[@"取消",@"关闭",@"返回",@"Cancel",@"Close",@"Back"] containsObject:label];
    }
    if (n[@"readOnlyScroll"]) scroll = scroll && [n[@"readOnlyScroll"] boolValue];
    BOOL horizontal=scroll && ![kind isEqualToString:@"webView"] &&
        [n[@"frame"][3] doubleValue] <= 96 && [n[@"frame"][2] doubleValue] > [n[@"frame"][3] doubleValue]*3;
    NSArray *bounds = @[ @(l), @(t), @(r), @(b) ];
    [structure
        appendFormat:@"(%lu:%@|%lu:%@", (unsigned long)kind.length, kind, (unsigned long)ident.length, ident];
    // Distinguish native business pages with identical RN wrapper structure.
    // Only a visible centered header contributes; list contents do not rename pages.
    if (screen && [kind isEqual:@"staticText"] && label.length && valid &&
        t>=20 && t<100 && b-t<=60 && fabs((l+r)/2-([screen[0] doubleValue]+[screen[2] doubleValue])/2)<24) {
        [structure appendFormat:@"|header:%lu:%@",(unsigned long)label.length,label];
    }
    NSString *modelID = str(n[@"modelResourceID"]);
    [xml appendFormat:
             @"<node index=\"%@\" text=\"%@\" resource-id=\"%@\" class=\"%@\" package=\"%@\" "
             @"content-desc=\"%@\" enabled=\"%@\" clickable=\"%@\" scrollable=\"%@\" "
             @"long-clickable=\"false\" selected=\"%@\" password=\"%@\" bounds=\"[%.0f,%.0f][%.0f,%.0f]\">",
             escape(path), escape(editable ? @"" : label), escape(tab[@"id"] ?: (modelID.length ? modelID : ident)), horizontal ? @"android.widget.HorizontalScrollView" : (n[@"readOnlyClick"] && editable ? @"android.widget.FrameLayout" : klass(kind)), escape(bundle),
             escape(label), enabled ? @"true" : @"false", click ? @"true" : @"false",
             scroll ? @"true" : @"false", [n[@"selected"] boolValue] ? @"true" : @"false",
             secure ? @"true" : @"false", l, t, r, b];
    if (click || scroll) {
        NSMutableDictionary *candidate = [@{
            @"identifier" : ident,
            @"role":kind,
            @"liveIdentity" : liveIdentity,
            @"recognition" : isHeaderBack ? @"inferred_header_back" : inferred ? (n[@"readOnlyClick"] ? @"reviewed_inferred_label" : @"inferred_label") : @"native_role",
            @"nativePath" : n[@"nativePath"] ?: @[],
            @"label" : label,
            @"type" : [n[@"type"] isKindOfClass:NSNumber.class] ? n[@"type"] : @0,
            @"bounds" : bounds,
            @"originalBounds" : @[
                @([n[@"frame"][0] doubleValue]), @([n[@"frame"][1] doubleValue]),
                @([n[@"frame"][0] doubleValue] + [n[@"frame"][2] doubleValue]),
                @([n[@"frame"][1] doubleValue] + [n[@"frame"][3] doubleValue])
            ],
            @"path" : path,
            @"editable" : @(editable && !secure),
            @"secure" : @(secure),
            @"scrollable" : @(scroll),
            @"scrollDirections" : horizontal
                ? @[ @"SCROLL_LEFT_RIGHT", @"SCROLL_RIGHT_LEFT" ]
                : [kind isEqualToString:@"webView"]
                ? @[ @"SCROLL_TOP_DOWN", @"SCROLL_BOTTOM_UP", @"SCROLL_LEFT_RIGHT", @"SCROLL_RIGHT_LEFT" ]
                : @[ @"SCROLL_TOP_DOWN", @"SCROLL_BOTTOM_UP" ],
            @"selected":@([n[@"selected"] boolValue]),
            @"clickable" : @(click)
        } mutableCopy];
        if (tab && click && [tab[@"fullyVisible"] boolValue]) {
            candidate[@"navigationTabID"] = tab[@"id"];
            candidate[@"navigationGroup"] = tab[@"group"];
            candidate[@"navigationSelected"] = @([n[@"selected"] boolValue]);
            candidate[@"navigationNativeBottomBar"] = tab[@"nativeBottomBar"];
        }
        if (scroll && ![kind isEqual:@"webView"]) {
            // Child geometry is positive evidence only. Virtualized lists can
            // expose no offscreen children even though they really do scroll.
            NSMutableSet *overflow=[NSMutableSet set];
            for (NSDictionary *child in n[@"children"]) {
                NSArray *f=child[@"frame"];
                if (!numbers(f) || [f[2] doubleValue]<=0 || [f[3] doubleValue]<=0) continue;
                double x=[f[0] doubleValue], y=[f[1] doubleValue];
                if (x<l-2) [overflow addObject:@"SCROLL_LEFT_RIGHT"];
                if (x+[f[2] doubleValue]>r+2) [overflow addObject:@"SCROLL_RIGHT_LEFT"];
                if (y<t-2) [overflow addObject:@"SCROLL_TOP_DOWN"];
                if (y+[f[3] doubleValue]>b+2) [overflow addObject:@"SCROLL_BOTTOM_UP"];
            }
            if (overflow.count) candidate[@"overflowDirections"]=[overflow.allObjects sortedArrayUsingSelector:@selector(compare:)];
        }
        if (recordFamily && click && [kind isEqual:@"cell"]) candidate[@"recordFamilyToken"] = recordFamily;
        if (click && [kind isEqual:@"button"] && [ident isEqual:@"BackButton"] &&
            l-[screen[0] doubleValue]<=24 && t-[screen[1] doubleValue]<=105 && r-l<=120 && b-t<=64)
            candidate[@"navigationHeaderDismiss"]=@YES;
        if (sheetDismiss && click && [kind isEqual:@"button"]) candidate[@"navigationSheetDismiss"] = @YES;
        [candidates addObject:candidate];
    }
    id children = n[@"children"];
    if ([children isKindOfClass:NSArray.class]) {
        NSArray *frame = n[@"frame"];
        if (enabled && !insideWeb && [kind isEqual:@"other"] && !label.length && numbers(frame) && numbers(screen) &&
            [frame[1] doubleValue] >= 20 && [frame[1] doubleValue] <= 100 &&
            [frame[3] doubleValue] > 0 && [frame[3] doubleValue] <= 90 &&
            [frame[2] doubleValue] >= ([screen[2] doubleValue]-[screen[0] doubleValue]) * .75) headerChildren = children;
        NSArray *childHeader = [kind isEqual:@"other"] && !label.length ? headerChildren : nil;
        NSMutableDictionary *rowCounts = [NSMutableDictionary dictionary];
        NSArray *childClip=clipsChildren && valid ? @[@(l),@(t),@(r),@(b)] : clip;
        BOOL nativeList = [@[@"table",@"collectionView"] containsObject:kind];
        if (nativeList) for (NSDictionary *child in children) {
            NSString *shape = recordRowShape(child,n);
            if (shape) rowCounts[shape] = @([rowCounts[shape] unsignedIntegerValue]+1);
        }
        NSDictionary *front=nil;
        if (!nativeList && enabled && !insideWeb) for (NSDictionary *child in children) {
            if (dismissalShield(child,screen)) {
                if (front) { front=nil; break; }
                front=child;
            }
        }
        BOOL shieldContainer=dismissalShield(n,screen);
        NSUInteger i = 0;
        for (NSDictionary *child in children) {
            // Never dispatch at the center of a transparent full-size control.
            if ((shieldContainer && i==0) || (front && child!=front && [child[@"frame"] isEqual:front[@"frame"]] &&
                [child[@"kind"] isEqual:@"other"])) { ++i; continue; }
            NSDictionary *childTabs = (!inheritedTabs || [kind isEqual:@"other"]) ? tabs : nil;
            NSString *shape = nativeList ? recordRowShape(child,n) : nil;
            NSString *family = shape && [rowCounts[shape] unsignedIntegerValue]>=3 ?
                token([NSString stringWithFormat:@"%@/%@/%@",kind,path,shape]) : nil;
            // XCTest can expose an offscreen native row with descendants whose
            // stale frames all collapse into the visible top-left of the list.
            // Require the real row to intersect the list viewport before any
            // of its descendants can be offered as live actions.
            // A button's own title is not a second independently tappable control.
            BOOL titleChild = [kind isEqual:@"button"] && [child[@"kind"] isEqual:@"staticText"] &&
                label.length && [str(child[@"label"]) isEqual:label];
            BOOL childEnabled = enabled && !mediaGrid && !titleChild;
            if (nativeList && [child[@"kind"] isEqual:@"cell"] && numbers(child[@"frame"])) {
                NSArray *f = child[@"frame"];
                double x=[f[0] doubleValue], y=[f[1] doubleValue];
                childEnabled = childEnabled && valid && [f[2] doubleValue]>0 && [f[3] doubleValue]>0 &&
                    fmin(x+[f[2] doubleValue],r)>fmax(x,l) && fmin(y+[f[3] doubleValue],b)>fmax(y,t);
            }
            walk(child, [path stringByAppendingFormat:@"/%lu", (unsigned long)i++], screen, childClip, bundle, xml,
                 structure, candidates, count, childEnabled, clickRegions, liveCounts, headerBack(child, children, screen, childHeader), insideWeb || [kind isEqual:@"webView"], scrollRegions, childTabs, family, sheetHeaderDismiss(child,n,screen), childHeader, captureSurface);
        }
    }
    [xml appendString:@"</node>"];
    [structure appendString:@")"];
}
static void layoutBackHints(NSDictionary *node, NSArray *screen, double titleCenter,
                            NSMutableOrderedSet *hints) {
    if (node[@"enabled"] && ![node[@"enabled"] boolValue]) return;
    NSArray *f = node[@"frame"];
    if (numbers(f) && [node[@"kind"] isEqual:@"other"] &&
        !str(node[@"label"]).length && !str(node[@"identifier"]).length) {
        double x=[f[0] doubleValue], y=[f[1] doubleValue];
        double w=[f[2] doubleValue], h=[f[3] doubleValue], cy=y+h/2;
        double left=[screen[0] doubleValue], top=[screen[1] doubleValue];
        if (x>=left && x-left<=16 && y-top>=20 && y-top<=100 &&
            w>=32 && w<=56 && h>=32 && h<=56 && fabs(w-h)<=12 && fabs(cy-titleCenter)<=12) {
            double cx=x+w/2;
            [hints addObject:@{@"originalBounds":@[@(x),@(y),@(x+w),@(y+h)],
                               @"backChevronBounds":@[@(cx-10),@(cy-10),@(cx+10),@(cy+10)]}];
        }
    }
    for (NSDictionary *child in node[@"children"]) layoutBackHints(child,screen,titleCenter,hints);
}
static void activityHeaders(NSDictionary *node, NSArray *viewport, NSMutableDictionary *titles) {
    if (![node isKindOfClass:NSDictionary.class] || !numbers(viewport)) return;
    NSArray *f=node[@"frame"];NSString *label=str(node[@"label"]);
    if (numbers(f) && [str(node[@"kind"]) isEqual:@"staticText"] && label.length &&
        [f[1] doubleValue]>=20 && [f[1] doubleValue]<100 && [f[2] doubleValue]>0 && [f[3] doubleValue]>0 && [f[3] doubleValue]<=60 &&
        fabs([f[0] doubleValue]+[f[2] doubleValue]/2-[viewport[0] doubleValue]-[viewport[2] doubleValue]/2)<24)
        titles[label] = @([f[1] doubleValue]+[f[3] doubleValue]/2);
    for (NSDictionary *child in node[@"children"]) activityHeaders(child,viewport,titles);
}
static BOOL dismissLabelMatchesTitle(NSString *label, NSString *title) {
    label=label.lowercaseString;
    NSString *target=nil;
    for(NSString *prefix in @[@"关闭",@"返回",@"取消",@"close ",@"back to ",@"cancel "]) {
        if([label hasPrefix:prefix] && label.length>prefix.length) { target=[label substringFromIndex:prefix.length]; break; }
    }
    if (!target.length || !title.length) return NO;
    target=[target stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    title=[title.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([target isEqual:title]) return YES;
    // CJK accessibility labels can place the same title words in reverse order.
    // Require exactly the same characters, never merely a generic close prefix.
    if (target.length!=title.length || target.length<2) return NO;
    NSCountedSet *chars=[NSCountedSet set];
    for(NSUInteger i=0;i<target.length;i++) {
        unichar c=[target characterAtIndex:i]; if(c<0x4e00||c>0x9fff)return NO;
        [chars addObject:@(c)];
    }
    for(NSUInteger i=0;i<title.length;i++) {
        NSNumber *c=@([title characterAtIndex:i]); if(![chars countForObject:c]) return NO;
        [chars removeObject:c];
    }
    return chars.count==0;
}
static BOOL headerDismissesTitle(NSDictionary *candidate, NSString *title, NSArray *screen) {
    NSArray *b=candidate[@"originalBounds"];
    if (![candidate[@"role"] isEqual:@"button"] || ![candidate[@"recognition"] isEqual:@"native_role"] ||
        ![candidate[@"clickable"] boolValue] || !numbers(b) || !numbers(screen) ||
        [b[0] doubleValue]<[screen[0] doubleValue] || [b[0] doubleValue]-[screen[0] doubleValue]>24 ||
        [b[1] doubleValue]-[screen[1] doubleValue]<20 || [b[1] doubleValue]-[screen[1] doubleValue]>100 ||
        [b[2] doubleValue]-[b[0] doubleValue]>100 || [b[3] doubleValue]-[b[1] doubleValue]>60) return NO;
    NSString *label = str(candidate[@"label"]);
    BOOL compact = [b[2] doubleValue] - [b[0] doubleValue] <= 60;
    NSString *lower = label.lowercaseString;
    BOOL backLabel = [lower isEqual:@"back"] || [lower hasSuffix:@" back"] ||
        [label isEqual:@"返回"] || [label hasSuffix:@"返回"] || [label isEqual:@"后退"];
    return (compact && backLabel) || dismissLabelMatchesTitle(label,title);
}
static void selectedTabs(NSDictionary *node, NSArray *viewport, NSMutableSet *tabs) {
    if(![node isKindOfClass:NSDictionary.class] || !numbers(viewport))return;
    NSArray *f=node[@"frame"];NSString *label=str(node[@"label"]);
    if(numbers(f) && [str(node[@"kind"]) isEqual:@"button"] && [node[@"selected"] boolValue] &&
       (!node[@"enabled"] || [node[@"enabled"] boolValue]) && label.length &&
       [f[1] doubleValue]>=[viewport[1] doubleValue]+[viewport[3] doubleValue]*0.85 &&
       [f[1] doubleValue]+[f[3] doubleValue]<=[viewport[1] doubleValue]+[viewport[3] doubleValue] &&
       [f[2] doubleValue]>0 && [f[2] doubleValue]<[viewport[2] doubleValue]*0.4 && [f[3] doubleValue]>0 && [f[3] doubleValue]<=80)
        [tabs addObject:label];
    for(NSDictionary *child in node[@"children"])selectedTabs(child,viewport,tabs);
}
@implementation FBTreeAdapter
+ (BOOL)consumeSnapshotNodeAtDepth:(NSUInteger)depth remaining:(NSUInteger *)remaining {
    if (depth>60) { *remaining=0; return NO; }
    if (*remaining==0) return NO;
    --*remaining;
    return YES;
}
+ (BOOL)inputVisibleForPrunedNode:(NSDictionary *)node viewport:(NSArray *)viewport {
    if (![node isKindOfClass:NSDictionary.class] || !numbers(viewport)) return NO;
    NSString *kind=str(node[@"kind"]);
    BOOL input=[@[@"keyboard",@"key"] containsObject:kind] ||
        [str(node[@"identifier"]) isEqual:@"SystemInputAssistantView"];
    if (!input) {
        for (NSDictionary *child in node[@"children"])
            if ([child isKindOfClass:NSDictionary.class] &&
                [str(child[@"identifier"]) isEqual:@"SystemInputAssistantView"] &&
                [self inputVisibleForPrunedNode:child viewport:viewport]) return YES;
        return NO;
    }
    NSArray *f=node[@"frame"];
    if (!numbers(f) || [f[2] doubleValue]<=0 || [f[3] doubleValue]<=0 ||
        [viewport[2] doubleValue]<=0 || [viewport[3] doubleValue]<=0) return NO;
    return fmin([f[0] doubleValue]+[f[2] doubleValue], [viewport[0] doubleValue]+[viewport[2] doubleValue]) >
               fmax([f[0] doubleValue], [viewport[0] doubleValue]) &&
           fmin([f[1] doubleValue]+[f[3] doubleValue], [viewport[1] doubleValue]+[viewport[3] doubleValue]) >
               fmax([f[1] doubleValue], [viewport[1] doubleValue]);
}
+ (BOOL)isSystemInputContainer:(NSDictionary *)node {
    if ([@[@"keyboard", @"key", @"statusBar"] containsObject:str(node[@"kind"])] ||
        [str(node[@"identifier"]) isEqualToString:@"SystemInputAssistantView"])
        return YES;
    // On iOS 26, suggestions and the emoji inputView are siblings under this
    // system host. Removing only the Keyboard role leaves these native Cells.
    id children = node[@"children"];
    if ([children isKindOfClass:NSArray.class])
        for (id child in children)
            if ([child isKindOfClass:NSDictionary.class] &&
                [str(child[@"identifier"]) isEqualToString:@"SystemInputAssistantView"])
                return YES;
    return NO;
}
+ (NSDictionary *)pageFromSnapshot:(NSDictionary *)snapshot bundleID:(NSString *)bundleID {
    NSMutableString
        *xml = [NSMutableString
            stringWithString:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?><hierarchy rotation=\"0\">"],
        *structure = [NSMutableString stringWithString:str(bundleID)];
    NSMutableArray *candidates = [NSMutableArray array];
    NSUInteger count = 0;
    NSArray *screen = nil;
    if ([snapshot isKindOfClass:NSDictionary.class] && numbers(snapshot[@"frame"])) {
        NSArray *f = snapshot[@"frame"];
        double x = [f[0] doubleValue], y = [f[1] doubleValue], w = [f[2] doubleValue], h = [f[3] doubleValue];
        if (w > 0 && h > 0)
            screen = @[ @(x), @(y), @(x + w), @(y + h) ];
    }
    NSMutableDictionary *liveCounts = [NSMutableDictionary dictionary];
    walk(snapshot, @"0", screen, screen, str(bundleID), xml, structure, candidates, &count, YES,
         [NSMutableDictionary dictionary], liveCounts, NO, NO, [NSMutableSet set], nil, nil, NO, nil, FBCaptureSurface(snapshot));
    for (NSUInteger i=0; i<candidates.count; i++) {
        NSMutableDictionary *candidate = [candidates[i] mutableCopy];
        candidate[@"liveMatchCount"] = liveCounts[candidate[@"liveIdentity"]] ?: @1;
        [candidate removeObjectForKey:@"liveIdentity"];
        candidates[i] = candidate;
    }
    [xml appendString:@"</hierarchy>"];
    uint64_t hash = 14695981039346656037ULL;
    NSData *data = [structure dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        hash ^= bytes[i];
        hash *= 1099511628211ULL;
    }
    NSMutableDictionary *headers=[NSMutableDictionary dictionary];activityHeaders(snapshot,[snapshot isKindOfClass:NSDictionary.class]?snapshot[@"frame"]:nil,headers);
    if(headers.count==1) for(NSUInteger i=0;i<candidates.count;i++) {
        NSDictionary *candidate=candidates[i];
        if ([candidate[@"role"] isEqual:@"staticText"] && [candidate[@"recognition"] isEqual:@"inferred_label"] &&
            [candidate[@"label"] isEqual:headers.allKeys.firstObject] && ![candidate[@"identifier"] length] &&
            fabs(([candidate[@"bounds"][1] doubleValue]+[candidate[@"bounds"][3] doubleValue])/2 -
                 [headers.allValues.firstObject doubleValue]) < 2) {
            NSMutableDictionary *title=[candidate mutableCopy];
            title[@"staticHeader"]=@YES;
            candidates[i]=title;
        }
        if(headerDismissesTitle(candidate,headers.allKeys.firstObject,screen)) {
            NSMutableDictionary *marked=[candidate mutableCopy]; marked[@"navigationHeaderDismiss"]=@YES; candidates[i]=marked;
        } else if ([candidate[@"role"] isEqual:@"button"] && [candidate[@"clickable"] boolValue] &&
                   !str(candidate[@"label"]).length && !str(candidate[@"identifier"]).length) {
            NSArray *b = candidate[@"originalBounds"];
            double x=[b[0] doubleValue], y=[b[1] doubleValue];
            double width=[b[2] doubleValue]-x, height=[b[3] doubleValue]-y;
            if (x >= [screen[0] doubleValue] && x-[screen[0] doubleValue] <= 24 &&
                y-[screen[1] doubleValue] >= 20 && y-[screen[1] doubleValue] <= 100 &&
                width >= 44 && width <= ([screen[2] doubleValue]-[screen[0] doubleValue]) * .36 &&
                height >= 32 && height <= 64) {
                double cy = y + height/2;
                NSMutableDictionary *marked = [candidate mutableCopy];
                marked[@"backChevronBounds"] = @[@(x), @(cy-10), @(x+20), @(cy+10)];
                candidates[i] = marked;
            }
        }
    }
    NSMutableSet *tabs=[NSMutableSet set];selectedTabs(snapshot,[snapshot isKindOfClass:NSDictionary.class]?snapshot[@"frame"]:nil,tabs);
    NSString *activityKey=headers.count==1 ? [NSString stringWithFormat:@"%@/header/%@",str(bundleID),headers.allKeys.firstObject] :
        tabs.count==1 ? [NSString stringWithFormat:@"%@/tab/%@",str(bundleID),tabs.anyObject] :
        [NSString stringWithFormat:@"ios-source-%016llx",(unsigned long long)hash];
    NSDictionary *identity = projection(activityKey, candidates);
    NSMutableArray *sheetDismissHints=[NSMutableArray array];
    collectSheetDismissHints(snapshot,screen,sheetDismissHints);
    NSMutableOrderedSet *layoutHints = [NSMutableOrderedSet orderedSet];
    if (headers.count == 1 && screen.count == 4)
        layoutBackHints(snapshot, screen, [headers.allValues.firstObject doubleValue], layoutHints);
    return @{
        @"structureToken":identity[@"structureToken"], @"instanceToken":identity[@"instanceToken"],
        @"headerToken":headers.count == 1 ? token(normalizedValue(headers.allKeys.firstObject)) : @"",
        @"activityKey":activityKey,
        @"xml" : xml,
        @"pageKey" : [NSString stringWithFormat:@"ios-source-%016llx", (unsigned long long)hash],
        @"candidates" : candidates,
        @"sheetDismissHints":sheetDismissHints,
        @"layoutBackHints":layoutHints.array,
        @"escapeGesture" : drawerExitGesture(snapshot, screen) ?:
            (candidates.count == 0 && containsCounter(snapshot) ? @"preview_tap" : @"edge_back"),
        @"nodeCount" : @(count)
    };
}
+ (NSArray<NSDictionary *> *)scopedHeaderReturnTargets:(NSArray<NSDictionary *> *)candidates {
    NSMutableArray *targets = [NSMutableArray array];
    for (NSDictionary *candidate in candidates) {
        if (![candidate[@"navigationHeaderDismiss"] boolValue]) continue;
        if ([candidate[@"liveMatchCount"] unsignedIntegerValue] != 1 ||
            !numbers(candidate[@"originalBounds"]) || targets.count == 2) return @[];
        [targets addObject:candidate];
    }
    if (targets.count != 2) return targets;
    NSDictionary *first = targets[0], *second = targets[1];
    if (![first[@"label"] isEqual:second[@"label"]] ||
        ![str(first[@"identifier"]) isEqual:str(second[@"identifier"])]) return @[];
    NSArray *a = first[@"originalBounds"], *b = second[@"originalBounds"];
    if ([a isEqual:b]) return @[];
    BOOL aContainsB = YES, bContainsA = YES;
    for (NSUInteger i = 0; i < 4; i++) {
        double delta = [a[i] doubleValue] - [b[i] doubleValue];
        aContainsB &= i < 2 ? delta <= 0 : delta >= 0;
        bContainsA &= i < 2 ? delta >= 0 : delta <= 0;
    }
    return aContainsB ? @[first, second] : bContainsA ? @[second, first] : @[];
}
+ (NSDictionary *)targetForAction:(NSDictionary *)action candidates:(NSArray<NSDictionary *> *)candidates {
    if (![action isKindOfClass:NSDictionary.class] || !numbers(action[@"pos"]) ||
        ![candidates isKindOfClass:NSArray.class])
        return nil;
    NSString *act = str(action[@"act"]);
    BOOL click = [act isEqual:@"CLICK"];
    BOOL scroll = [@[
        @"SCROLL_BOTTOM_UP", @"SCROLL_TOP_DOWN", @"SCROLL_LEFT_RIGHT", @"SCROLL_RIGHT_LEFT",
        @"SCROLL_BOTTOM_UP_N"
    ] containsObject:act];
    if (!click && !scroll)
        return nil;
    NSArray *p = action[@"pos"];
    if ([p[0] doubleValue] < 0 || [p[1] doubleValue] < 0 || [p[2] doubleValue] <= [p[0] doubleValue] ||
        [p[3] doubleValue] <= [p[1] doubleValue])
        return nil;
    NSDictionary *found = nil;
    NSMutableArray *alternatives=[NSMutableArray array];
    for (id c in candidates) {
        if (![c isKindOfClass:NSDictionary.class] || ![c[click ? @"clickable" : @"scrollable"] boolValue] ||
            !numbers(c[@"bounds"]))
            continue;
        NSString *direction = [act isEqual:@"SCROLL_BOTTOM_UP_N"] ? @"SCROLL_BOTTOM_UP" : act;
        if (scroll && [c[@"scrollDirections"] isKindOfClass:NSArray.class] &&
            ![c[@"scrollDirections"] containsObject:direction]) continue;
        BOOL match = YES;
        for (NSUInteger i = 0; i < 4; i++)
            // XML and guard operation keys use the same integer event region.
            // A distance tolerance can steal a neighboring region or reject it
            // as ambiguous even though the core selected an exact region.
            if (![[NSString stringWithFormat:@"%.0f",[p[i] doubleValue]]
                  isEqual:[NSString stringWithFormat:@"%.0f",[c[@"bounds"][i] doubleValue]]])
                match = NO;
        if (match) {
            if (found) {
                if (!click || [found isEqual:c]) return nil;
                // Only truly equivalent rounded event regions may share a live lookup.
                // Nearby but distinct targets remain ambiguous, never silently merged.
                for (NSUInteger i=0;i<4;i++)
                    if (![[NSString stringWithFormat:@"%.0f",[found[@"bounds"][i] doubleValue]]
                          isEqual:[NSString stringWithFormat:@"%.0f",[c[@"bounds"][i] doubleValue]]]) return nil;
            } else found = c;
            [alternatives addObject:c];
        }
    }
    if (alternatives.count>1) {
        NSMutableDictionary *group=[found mutableCopy];group[@"alternatives"]=alternatives;return group;
    }
    return found;
}
+ (NSDictionary *)uniqueLiveTargetForCandidates:(NSArray<NSDictionary *> *)candidates lookup:(NSDictionary * (^)(NSDictionary *candidate))lookup {
    return [self uniqueLiveTargetForCandidates:candidates lookup:lookup diagnostics:[NSMutableDictionary dictionary]];
}
+ (NSDictionary *)uniqueLiveTargetForCandidates:(NSArray<NSDictionary *> *)candidates lookup:(NSDictionary * (^)(NSDictionary *candidate))lookup diagnostics:(NSMutableDictionary *)diagnostics {
    [diagnostics removeAllObjects];
    NSMutableArray *lookups=[NSMutableArray array];
    diagnostics[@"lookups"]=lookups;
    NSDictionary *resolved=nil;
    for (NSDictionary *candidate in candidates) {
        NSDictionary *status=lookup(candidate);
        NSMutableDictionary *entry=[status mutableCopy] ?: [NSMutableDictionary dictionary];
        [entry removeObjectForKey:@"element"]; // XCUIElement is not JSON data.
        entry[@"candidatePath"]=candidate[@"path"] ?: @"";
        [lookups addObject:entry];
        if (![status[@"complete"] boolValue]) {
            diagnostics[@"reason"]=status[@"reason"] ?: @"lookup_incomplete";
            return nil;
        }
        id element=status[@"element"];
        if (element && element!=NSNull.null) {
            if (resolved) {
                diagnostics[@"reason"]=@"ambiguous_hittable_targets";
                return nil;
            }
            resolved=@{@"element":element,@"candidate":candidate};
        }
    }
    diagnostics[@"reason"]=resolved ? @"matched" : @"no_hittable_target";
    return resolved;
}
+ (NSPredicate *)livePredicateForTarget:(NSDictionary *)target {
    NSPredicate *identifier=[NSPredicate predicateWithFormat:@"identifier == %@",str(target[@"identifier"])];
    // liveKey includes both identity fields. Secure labels are redacted in both
    // snapshots and candidates, so never compare them with unredacted live text.
    if ([target[@"secure"] boolValue]) return identifier;
    return [NSCompoundPredicate andPredicateWithSubpredicates:@[identifier,
        [NSPredicate predicateWithFormat:@"label == %@",str(target[@"label"])]]];
}
+ (BOOL)target:(NSDictionary *)target matchesLiveBounds:(NSArray<NSNumber *> *)bounds {
    NSArray *expected = target[@"originalBounds"] ?: target[@"bounds"];
    if (!numbers(expected) || !numbers(bounds))
        return NO;
    double w = [bounds[2] doubleValue] - [bounds[0] doubleValue],
           h = [bounds[3] doubleValue] - [bounds[1] doubleValue];
    double ew = [expected[2] doubleValue] - [expected[0] doubleValue],
           eh = [expected[3] doubleValue] - [expected[1] doubleValue];
    if (w <= 0 || h <= 0 || ew <= 0 || eh <= 0)
        return NO;
    double iw = fmax(0, fmin([bounds[2] doubleValue], [expected[2] doubleValue]) -
                            fmax([bounds[0] doubleValue], [expected[0] doubleValue]));
    double ih = fmax(0, fmin([bounds[3] doubleValue], [expected[3] doubleValue]) -
                            fmax([bounds[1] doubleValue], [expected[1] doubleValue]));
    double intersection = iw * ih, unionArea = w * h + ew * eh - intersection;
    return unionArea > 0 && intersection / unionArea >= 0.85;
}
@end

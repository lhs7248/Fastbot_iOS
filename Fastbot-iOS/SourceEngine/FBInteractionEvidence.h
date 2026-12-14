#import <Foundation/Foundation.h>

// Pure evidence functions. Never query XCTest, perform a gesture or persist labels.
static inline NSString *FBLookupOutcome(NSDictionary *diagnostic) {
    NSString *reason=diagnostic[@"reason"];
    if (![reason isEqual:@"no_hittable_target"]) return reason ?: @"unknown";
    NSSet *causes=[NSSet setWithArray:[diagnostic[@"lookups"] valueForKey:@"reason"] ?: @[]];
    return causes.count==1 && [causes.anyObject isKindOfClass:NSString.class] ? causes.anyObject : @"unresolved_group";
}

// Keep evidence local to the chosen scroll container. Text elsewhere can
// change due to timers or background refresh even when the list is stationary.
static inline NSArray *FBViewport(NSDictionary *page, NSArray *path) {
    if (!path.count) return @[];
    NSMutableArray *items=[NSMutableArray array];
    for (NSDictionary *c in page[@"candidates"]) {
        NSArray *child=c[@"nativePath"];
        if (child.count<=path.count || ![c[@"entryToken"] length]) continue;
        if (![[child subarrayWithRange:NSMakeRange(0,path.count)] isEqual:path]) continue;
        [items addObject:@[c[@"entryToken"],c[@"label"] ?: @"",c[@"bounds"] ?: @[]]];
        if (items.count>=64) break;
    }
    return items;
}

static inline NSString *FBActionOutcome(NSDictionary *prior, NSDictionary *effect, NSDictionary *page, BOOL keyboard) {
    if (!prior || ![effect[@"act"] isEqual:prior[@"act"]] ||
        ![effect[@"beforeFingerprint"] isEqual:prior[@"fingerprint"]]) return @"unknown";
    if ([effect[@"effect"] isEqual:@"no_observable_change"]) return @"no_change";
    if (![effect[@"effect"] isEqual:@"changed"]) return @"unknown";
    if ([prior[@"act"] hasPrefix:@"SCROLL_"]) {
        if (![prior[@"activity"] isEqual:page[@"activityKey"]]) return @"unknown";
        NSArray *view=FBViewport(page,prior[@"path"]);
        if (!view.count || ![prior[@"viewport"] count]) return @"unknown";
        if ([prior[@"viewport"] isEqual:view]) return @"no_change";
        return @"viewport_changed";
    }
    if ([prior[@"tab"] length]) {
        NSUInteger selected=0;
        BOOL matches=NO;
        for (NSDictionary *item in page[@"candidates"]) {
            if (![item[@"navigationSelected"] boolValue]) continue;
            ++selected;
            matches=[item[@"navigationTabID"] isEqual:prior[@"tab"]];
        }
        return selected==1 && matches && ![prior[@"selected"] boolValue] ? @"tab_arrived" : @"unknown";
    }
    if ([prior[@"entry"] length] && [prior[@"activity"] isEqual:page[@"activityKey"]]) {
        NSUInteger found=0;
        BOOL changed=NO;
        for (NSDictionary *item in page[@"candidates"]) {
            if (![prior[@"entry"] isEqual:item[@"entryToken"]]) continue;
            ++found;
            changed=[item[@"selected"] boolValue] != [prior[@"selected"] boolValue];
        }
        if (found==1 && changed) return @"selection_changed";
    }
    if ([prior[@"structure"] length] && [page[@"structureToken"] length] &&
        ![prior[@"structure"] isEqual:page[@"structureToken"]]) return @"scene_changed";
    if (keyboard && [prior[@"editable"] boolValue] && ![prior[@"keyboard"] boolValue]) return @"input_opened";
    return @"unknown";
}

static inline BOOL FBCaptureSurface(NSDictionary *snapshot) {
    if (![snapshot isKindOfClass:NSDictionary.class]) return NO;
    NSMutableArray *stack=[NSMutableArray arrayWithObject:snapshot];
    BOOL lens=NO, mode=NO;
    NSUInteger remaining=512;
    while (stack.count && remaining--) {
        NSDictionary *node=stack.lastObject;
        [stack removeLastObject];
        if (![node isKindOfClass:NSDictionary.class]) continue;
        NSString *label=node[@"label"] ?: @"";
        lens |= [@[@"相机选取器",@"自动微距",@"Camera Chooser",@"Camera Picker",@"Auto Macro"] containsObject:label];
        mode |= [@[@"照片",@"视频",@"Photo",@"Video",@"快门",@"Shutter"] containsObject:label];
        if (lens && mode) return YES;
        if ([node[@"children"] isKindOfClass:NSArray.class]) [stack addObjectsFromArray:node[@"children"]];
    }
    return NO;
}

static inline BOOL FBUnsafeInteraction(NSString *label) {
    if (!label.length || [@[@"取消注销",@"不注销",@"取消",@"Cancel"] containsObject:label]) return NO;
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern=[NSRegularExpression regularExpressionWithPattern:
          @"自动填充|自動填寫|AutoFill|注销|註銷|拍摄|拍照|快门|上传|录像|删除|清空|退出登录|登出|提交|转账|支付|付款|下单|拨打|撥打|打电話|打电话|打電話|致电|致電|电话联系|语音通话|视频通话|撥號|tel:|^ *[+]?([ ()-]*[0-9]){7,15} *$|发送|会议|录制|直播|发布|拨号|呼叫|保存修改|确认购买|\\b(take photo|capture|shutter|upload|delete|submit|send|pay|purchase|transfer|logout|log out|sign out|start recording|meeting|call|dial|publish)\\b"
          options:NSRegularExpressionCaseInsensitive error:nil];
    });
    return [pattern firstMatchInString:label options:0 range:NSMakeRange(0,label.length)] != nil;
}

// Omit only offscreen leaves or whole native list rows. Zero-sized wrappers
// may contain visible children, and system input hosts must still be inspected.
static inline BOOL FBOffscreenBranch(NSArray *viewport, NSArray *frame, BOOL leaf, BOOL listRow) {
    if ((!leaf && !listRow) || viewport.count!=4 || frame.count!=4) return NO;
    double x=[frame[0] doubleValue], y=[frame[1] doubleValue];
    double w=[frame[2] doubleValue], h=[frame[3] doubleValue];
    double l=[viewport[0] doubleValue], t=[viewport[1] doubleValue];
    double width=[viewport[2] doubleValue], height=[viewport[3] doubleValue];
    return w>0 && h>0 && width>0 && height>0 &&
        (x+w<=l || y+h<=t || x>=l+width || y>=t+height);
}

// A direct preview action plus a single inset image-sized passive surface.
// Empty trees alone are never sufficient evidence for a center tap.
static inline BOOL FBPreviewSurface(NSDictionary *snapshot) {
    NSArray *f=snapshot[@"frame"];
    if (f.count!=4) return NO;
    double w=[f[2] doubleValue],h=[f[3] doubleValue];
    if (w<=0 || h<=0) return NO;
    NSMutableArray *stack=[NSMutableArray arrayWithArray:snapshot[@"children"] ?: @[]];
    NSUInteger found=0,limit=128;
    while (stack.count) {
        if (!limit--) return NO;
        NSDictionary *node=stack.lastObject;
        [stack removeLastObject];
        if (![node[@"kind"] isEqual:@"other"] || [node[@"label"] length] || [node[@"identifier"] length]) return NO;
        NSArray *b=node[@"frame"];
        if ([node[@"children"] count]) [stack addObjectsFromArray:node[@"children"]];
        else if (b.count==4 && fabs([b[2] doubleValue]-w)<2 && [b[3] doubleValue]>.3*h &&
                 [b[3] doubleValue]<.94*h && fabs([b[1] doubleValue]+[b[3] doubleValue]/2-[f[1] doubleValue]-h/2)<3) ++found;
    }
    return found==1;
}

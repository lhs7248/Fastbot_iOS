#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

static inline void FBCollectCancellationButtons(NSArray *nodes, NSUInteger depth,
                                                NSMutableArray *cancel, NSMutableArray *destructive) {
    for (NSDictionary *node in nodes) {
        NSString *kind = node[@"kind"];
        NSString *label = [node[@"label"] isKindOfClass:NSString.class] ? node[@"label"] : @"";
        if (node[@"enabled"] && ![node[@"enabled"] boolValue]) continue;
        if ([@[@"button", @"other"] containsObject:kind ?: @""] && [node[@"frame"] count] == 4) {
            if ([@[@"取消", @"取消注销", @"cancel"] containsObject:label.lowercaseString]) [cancel addObject:node];
            if ([@[@"去注销", @"确认注销", @"注销账号", @"注销实名", @"delete account",
                   @"close account", @"deactivate account"] containsObject:label.lowercaseString]) [destructive addObject:node];
        }
        if (depth && [kind isEqual:@"other"] && !label.length)
            FBCollectCancellationButtons(node[@"children"], depth - 1, cancel, destructive);
    }
}

static inline void FBCollectCancellationPaths(NSDictionary *node, double screenHeight, NSMutableSet *paths) {
    NSArray *container = node[@"frame"];
    NSMutableArray *cancel = [NSMutableArray array], *destructive = [NSMutableArray array];
    if (container.count == 4 && [container[3] doubleValue] > 0 &&
        [container[3] doubleValue] <= screenHeight * .8)
        FBCollectCancellationButtons(node[@"children"], 2, cancel, destructive);
    for (NSDictionary *safe in cancel) for (NSDictionary *danger in destructive) {
        NSArray *a = safe[@"frame"], *b = danger[@"frame"], *path = safe[@"nativePath"];
        double ax = [a[0] doubleValue], bx = [b[0] doubleValue];
        double aw = [a[2] doubleValue], bw = [b[2] doubleValue];
        double ah = [a[3] doubleValue], bh = [b[3] doubleValue];
        double gap = MAX(ax - bx - bw, bx - ax - aw);
        CGRect scope = CGRectMake([container[0] doubleValue], [container[1] doubleValue],
                                   [container[2] doubleValue], [container[3] doubleValue]);
        CGRect safeRect = CGRectMake(ax, [a[1] doubleValue], aw, ah);
        CGRect dangerRect = CGRectMake(bx, [b[1] doubleValue], bw, bh);
        if (path.count && CGRectContainsRect(scope, safeRect) && CGRectContainsRect(scope, dangerRect) &&
            aw >= 44 && bw >= 44 && ah >= 28 && bh >= 28 &&
            fabs([a[1] doubleValue] + ah/2 - [b[1] doubleValue] - bh/2) <= 12 &&
            gap >= -2 && gap <= 40) [paths addObject:path];
    }
    for (NSDictionary *child in node[@"children"]) FBCollectCancellationPaths(child, screenHeight, paths);
}

static inline NSDictionary *FBAccountCancelTarget(NSDictionary *tree, NSArray *candidates) {
    NSMutableSet *paths = [NSMutableSet set];
    NSArray *screen = tree[@"frame"];
    if (screen.count != 4 || [screen[3] doubleValue] <= 0) return nil;
    FBCollectCancellationPaths(tree, [screen[3] doubleValue], paths);
    if (paths.count != 1) return nil;
    NSDictionary *target = nil;
    for (NSDictionary *candidate in candidates) {
        if (![candidate[@"clickable"] boolValue] || ![paths containsObject:candidate[@"nativePath"] ?: @[]]) continue;
        if (target) return nil;
        target = candidate;
    }
    return target;
}

// A screenshot alone never supplies an action. This verifies the glyph only
// inside an independently qualified, fresh accessibility sheet-header hint.
static inline BOOL FBReadGlyphPixels(CGImageRef image, CGRect screen, NSArray *bounds, unsigned char pixels[25][25]) {
    if(!image || CGRectIsEmpty(screen) || bounds.count!=4) return NO;
    double x=[bounds[0] doubleValue],y=[bounds[1] doubleValue],w=[bounds[2] doubleValue]-x,h=[bounds[3] doubleValue]-y;
    if(w<12||w>36||h<12||h>36||fabs(w-h)>8||!CGRectContainsRect(screen,CGRectMake(x,y,w,h)))return NO;
    double sx=(double)CGImageGetWidth(image)/CGRectGetWidth(screen),sy=(double)CGImageGetHeight(image)/CGRectGetHeight(screen);
    if(sx<=0||sy<=0||fabs(sx-sy)>MAX(sx,sy)*.05)return NO;
    CGImageRef crop=CGImageCreateWithImageInRect(image,CGRectMake((x-CGRectGetMinX(screen))*sx,(y-CGRectGetMinY(screen))*sy,w*sx,h*sy));
    if(!crop)return NO;
    enum { n=25 };
    CGColorSpaceRef gray=CGColorSpaceCreateDeviceGray();
    CGContextRef context=CGBitmapContextCreate(pixels,n,n,8,n,gray,(CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if(!context){CGImageRelease(crop);return NO;}
    CGContextDrawImage(context,CGRectMake(0,0,n,n),crop);
    CGContextRelease(context);CGImageRelease(crop);
    return YES;
}

static inline BOOL FBHasVisualBackChevron(CGImageRef image, CGRect screen, NSArray *bounds) {
    enum { n=25 };
    unsigned char pixels[n][n]={};
    if (!FBReadGlyphPixels(image,screen,bounds,pixels)) return NO;
    int left[n];
    for (int y=0;y<n;y++) {
        left[y]=n;
        int background=MAX(pixels[y][0],pixels[y][n-1]);
        for(int x=1;x<n-1;x++) {
            if (background-pixels[y][x]>=65) {left[y]=x;break;}
        }
    }
    for (int tip=10;tip<=14;tip++) {
        if(left[tip]>=13)continue;
        int upper=0,lower=0;
        for(int offset=3;offset<=8;offset++) {
            int a=left[tip-offset],b=left[tip+offset];
            upper += a<n && a-left[tip]>=offset-2 && a-left[tip]<=offset*2+3;
            lower += b<n && b-left[tip]>=offset-2 && b-left[tip]<=offset*2+3;
        }
        if(upper>=4 && lower>=4)return YES;
    }
    return NO;
}

static inline BOOL FBVisualBackTapPoint(CGImageRef image, CGRect screen, NSDictionary *hint, CGPoint *point) {
    NSArray *glyph = hint[@"backChevronBounds"], *button = hint[@"originalBounds"];
    if (glyph.count != 4 || button.count != 4 || !point) return NO;
    double x = [glyph[0] doubleValue], y = [glyph[1] doubleValue];
    CGRect crop = CGRectMake(x, y, [glyph[2] doubleValue]-x, [glyph[3] doubleValue]-y);
    double left = [button[0] doubleValue], top = [button[1] doubleValue];
    CGRect control = CGRectMake(left, top, [button[2] doubleValue]-left, [button[3] doubleValue]-top);
    if (!CGRectContainsRect(control, crop) || !FBHasVisualBackChevron(image, screen, glyph)) return NO;
    *point = CGPointMake((CGRectGetMidX(crop)-CGRectGetMinX(screen))/CGRectGetWidth(screen),
                         (CGRectGetMidY(crop)-CGRectGetMinY(screen))/CGRectGetHeight(screen));
    return YES;
}

static inline BOOL FBHasVisualCloseGlyph(CGImageRef image, CGRect screen, NSArray *bounds) {
    enum { n=25 };
    unsigned char pixels[n][n]={}; unsigned int histogram[256]={};
    if (!FBReadGlyphPixels(image,screen,bounds,pixels)) return NO;
    for(int i=0;i<n;i++)for(int j=0;j<n;j++)++histogram[pixels[i][j]];
    unsigned int sum=0;int background=255;
    for(int i=0;i<256;i++){sum+=histogram[i];if(sum>=n*n/2){background=i;break;}}
    int first=0,second=0,off=0,offTotal=0,compact=0;
    for(int i=3;i<n-3;i++) {
        BOOL a=NO,b=NO;
        for(int delta=-2;delta<=2;delta++) {
            a |= abs((int)pixels[i][i+delta]-background)>=45;
            b |= abs((int)pixels[i][n-1-i+delta]-background)>=45;
        }
        first+=a;second+=b;
        if(i>=6 && i<=18 && a && b) ++compact;
    }
    for(int i=1;i<n-1;i++)for(int j=1;j<n-1;j++) {
        if(abs(i-j)<=3||abs(i+j-(n-1))<=3)continue;
        ++offTotal;off+=abs((int)pixels[i][j]-background)>=45;
    }
    // A padded control may have a smaller centered glyph. Both arms
    // must be present on every central row, with a clean margin.
    return offTotal>0 && ((first>=15 && second>=15 && off*100<=18*offTotal) ||
            (compact==13 && off*100<=3*offTotal));
}

// A visual hint, used only to pause and collect evidence: a broad bright card
// surrounded on all four sides by a dim, approximately uniform backdrop.
static inline BOOL FBHasCenteredCard(CGImageRef image) {
    if (!image) return NO;
    enum { size = 64 };
    unsigned char pixels[size][size] = {};
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGContextRef context = CGBitmapContextCreate(pixels, size, size, 8, size, gray, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(gray);
    if (!context) return NO;
    CGContextDrawImage(context, CGRectMake(0, 0, size, size), image);
    CGContextRelease(context);
    unsigned int dimRows = 0, brightRows = 0;
    for (int y = 20; y < 44; ++y) {
        int left = pixels[y][1], right = pixels[y][62];
        if (left > 185 || right > 185 || abs(left - right) > 20) continue;
        ++dimRows;
        int bright = 0;
        for (int x = 10; x < 54; ++x)
            if (pixels[y][x] > MAX(left, right) + 40) ++bright;
        if (bright >= 33) ++brightRows;
    }
    int surround = 0;
    for (int x = 10; x < 54; ++x)
        if (pixels[17][x] < 185 && pixels[47][x] < 185) ++surround;
    return dimRows >= 18 && brightRows >= 7 && surround >= 33;
}

// Require two independently hittable native controls on the same outer toolbar.
// Background tabs and inferred text may still be in a shielded accessibility tree.
static inline NSArray *FBInteractiveToolbar(NSArray *candidates, CGRect screen,
                                           BOOL (^hittable)(NSDictionary *)) {
    if (CGRectIsEmpty(screen)) return nil;
    NSMutableArray *verified = [NSMutableArray array];
    for (NSDictionary *candidate in candidates) {
        if (![candidate[@"recognition"] isEqual:@"native_role"] || ![candidate[@"clickable"] boolValue] ||
            candidate[@"navigationTabID"] || [candidate[@"editable"] boolValue] ||
            [candidate[@"liveMatchCount"] unsignedIntegerValue] != 1) continue;
        NSArray *b = candidate[@"bounds"];
        if (b.count != 4) continue;
        double y = ([b[1] doubleValue] + [b[3] doubleValue]) / 2;
        double fraction = (y - CGRectGetMinY(screen)) / CGRectGetHeight(screen);
        if (fraction > 0.18 && fraction < 0.82) continue;
        if (!hittable(candidate)) continue;
        for (NSDictionary *other in verified) {
            NSArray *a = other[@"bounds"];
            double otherY = ([a[1] doubleValue] + [a[3] doubleValue]) / 2;
            double separation = MAX([a[0] doubleValue] - [b[2] doubleValue],
                                    [b[0] doubleValue] - [a[2] doubleValue]);
            if (fabs(y - otherY) <= CGRectGetHeight(screen) * 0.06 &&
                separation >= CGRectGetWidth(screen) * 0.15) return @[other, candidate];
        }
        [verified addObject:candidate];
    }
    return nil;
}

// Call only after a visual card has been detected. Two adjacent, independently
// verified buttons inside the card are required. Never choose an affirmative
// action merely because it is the first visible button.
static inline BOOL FBMayConfirmNavigationExit(NSString *label) {
    NSString *text = label.lowercaseString;
    for (NSString *sensitive in @[@"登录",@"账号",@"账户",@"注销",@"删除",@"清空",@"支付",@"付款",@"订单",@"交易",@"数据",@"保存",@"提交",
                                  @"account",@"sign out",@"log out",@"logout",@"delete",@"payment",@"order",@"transaction",@"data",@"save",@"submit"]) {
        if ([text containsString:sensitive]) return NO;
    }
    return YES;
}
static inline NSDictionary *FBCenteredDismissalForExit(NSArray *candidates, CGRect screen,
                                                       BOOL (^hittable)(NSDictionary *), BOOL preferExit) {
    if (CGRectIsEmpty(screen)) return nil;
    NSMutableArray *central = [NSMutableArray array];
    for (NSDictionary *c in candidates) {
        if (![c[@"recognition"] isEqual:@"native_role"] || ![c[@"clickable"] boolValue] ||
            c[@"navigationTabID"] || [c[@"editable"] boolValue] || [c[@"liveMatchCount"] unsignedIntegerValue] != 1) continue;
        NSArray *b = c[@"bounds"];
        if (b.count != 4) continue;
        double y = ([b[1] doubleValue]+[b[3] doubleValue])/2;
        if (fabs(y-CGRectGetMidY(screen)) > .22*CGRectGetHeight(screen)) continue;
        if ([b[2] doubleValue]-[b[0] doubleValue] < .18*CGRectGetWidth(screen)) continue;
        [central addObject:c];
    }
    NSDictionary *result = nil;
    for (NSDictionary *a in central) for (NSDictionary *b in central) {
        if (a == b) continue;
        NSString *label = a[@"label"], *other = b[@"label"];
        if (!label.length || !other.length) continue;
        BOOL cancellation = [@[@"取消",@"关闭",@"稍后",@"稍后再读",@"稍后再说",@"Cancel",@"Close",@"Not Now",@"Later",@"Read Later"] containsObject:label];
        BOOL remain = ([label hasPrefix:@"继续"] && [other hasPrefix:@"退出"]) ||
            ([label.lowercaseString hasPrefix:@"continue"] && [other.lowercaseString hasPrefix:@"exit"]);
        if (!cancellation && !remain) continue;
        NSArray *x = a[@"bounds"], *z = b[@"bounds"];
        double gap = MAX([x[0] doubleValue]-[z[2] doubleValue],[z[0] doubleValue]-[x[2] doubleValue]);
        if (fabs([x[1] doubleValue]-[z[1] doubleValue]) > .04*CGRectGetHeight(screen) ||
            gap < -3 || gap > .12*CGRectGetWidth(screen) || !hittable(a) || !hittable(b)) continue;
        NSDictionary *choice = remain && preferExit && FBMayConfirmNavigationExit(other) && FBMayConfirmNavigationExit(label) ? b : a;
        if (result && result != choice) return nil;
        result = choice;
    }
    if (result) {
        NSUInteger matching = 0;
        for (NSDictionary *candidate in candidates)
            if ([candidate[@"clickable"] boolValue] && [candidate[@"label"] isEqual:result[@"label"]]) ++matching;
        if (matching != 1) return nil;
    }
    return result;
}
static inline NSDictionary *FBCenteredDismissal(NSArray *candidates, CGRect screen,
                                                BOOL (^hittable)(NSDictionary *)) {
    return FBCenteredDismissalForExit(candidates,screen,hittable,NO);
}

#import <Foundation/Foundation.h>

// Only a SpringBoard alert naming this app may grant library access.
static inline NSString *FBPhotoAccessChoice(BOOL systemAlert, NSString *policy, NSString *appName,
                                           NSString *prompt, NSArray<NSString *> *buttons) {
    if (!systemAlert || ![policy isEqual:@"full"] || !appName.length) return nil;
    NSString *quoted = [NSString stringWithFormat:@"“%@”", appName];
    NSString *plain = [NSString stringWithFormat:@"\"%@\"", appName];
    if (![prompt containsString:quoted] && ![prompt containsString:plain]) return nil;
    BOOL chinese = [prompt containsString:@"照片"] && [prompt containsString:@"访问"];
    BOOL english = [prompt localizedCaseInsensitiveContainsString:@"photo"] &&
                   [prompt localizedCaseInsensitiveContainsString:@"access"];
    if (!chinese && !english) return nil;
    NSString *full = chinese ? @"允许完全访问" : @"Allow Full Access";
    NSString *deny = chinese ? @"不允许" : @"Don’t Allow";
    if (![buttons containsObject:deny] && (chinese || ![buttons containsObject:@"Don't Allow"])) return nil;
    return [buttons indexesOfObjectsPassingTest:^BOOL(NSString *label, NSUInteger i, BOOL *stop) {
        return [label isEqual:full];
    }].count == 1 ? full : nil;
}

// SpringBoard can publish the same physical button twice. Different locations
// must remain ambiguous even if the labels match.
static inline NSArray *FBPhotoButtonLabels(NSArray *items) {
    NSMutableOrderedSet *unique=[NSMutableOrderedSet orderedSet];
    for (NSDictionary *item in items) {
        if (![item[@"frame"] length] || ![item[@"label"] length]) continue;
        [unique addObject:item];
    }
    return [unique.array valueForKey:@"label"];
}

static inline NSString *FBCameraAccessChoice(BOOL systemAlert, NSString *policy, NSString *appName,
                                            NSString *prompt, NSArray *buttons) {
    if (!systemAlert || ![policy isEqual:@"allow"] || !appName.length || buttons.count!=2) return nil;
    for (NSString *quoted in @[[NSString stringWithFormat:@"“%@”",appName],
                             [NSString stringWithFormat:@"\"%@\"",appName]]) {
        if ([prompt containsString:[quoted stringByAppendingString:@"访问相机"]] ||
            [prompt containsString:[quoted stringByAppendingString:@"想要访问您的相机"]]) {
            if ([buttons containsObject:@"允许"] && [buttons containsObject:@"不允许"]) return @"允许";
        }
        if ([prompt localizedCaseInsensitiveContainsString:[quoted stringByAppendingString:@" would like to access the camera"]] &&
            [buttons containsObject:@"Allow"] && ([buttons containsObject:@"Don’t Allow"] || [buttons containsObject:@"Don't Allow"])) return @"Allow";
    }
    return nil;
}

static inline BOOL FBMicrophonePrompt(NSString *policy, NSString *app, NSArray *texts, NSArray *labels) {
    if (![policy isEqual:@"allow"] || !app.length || labels.count!=2) return NO;
    return ([texts containsObject:[NSString stringWithFormat:@"允许“%@”访问麦克风？",app]] &&
            [labels containsObject:@"不允许"] && [labels containsObject:@"允许"]);
}

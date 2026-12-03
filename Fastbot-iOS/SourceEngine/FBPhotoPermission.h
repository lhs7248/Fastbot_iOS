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

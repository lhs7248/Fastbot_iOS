#import <Foundation/Foundation.h>

// Restrict the visual gate to the distinct system update passcode wording.
// Recognized text is neither retained nor used to enter credentials.
static inline BOOL FBSystemUpdateCredentialPrompt(NSArray<NSString *> *lines) {
    NSString *text = [[lines componentsJoinedByString:@" "] lowercaseString];
    text = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
    BOOL chinese = [text containsString:@"输入密码以在今晚更新"] && [text containsString:@"稍后提醒我"];
    BOOL english = [text containsString:@"enterpasscodetoupdatetonight"] && [text containsString:@"remindmelater"];
    return chinese || english;
}

// UIKit can host this informational alert in the target process. Do not
// generalize OK to app confirmations, or open system settings.
static inline NSString *FBAutofillNotice(NSArray *texts, NSArray *buttons) {
    if (buttons.count!=2 || ![buttons containsObject:@"好"] ||
        ![buttons containsObject:@"打开自动填充与密码"] ||
        ![texts containsObject:@"自动填充不可用"]) return nil;
    for (NSString *raw in texts) {
        NSString *line=[[raw componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
        if ([line hasPrefix:@"若要自动填充密码"] && [line containsString:@"设置"] &&
            ([line containsString:@"多个App"] || [line containsString:@"从至少一个App自动填充"])) return @"好";
    }
    return nil;
}

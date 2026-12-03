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

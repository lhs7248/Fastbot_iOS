#import <Foundation/Foundation.h>

static inline BOOL FBHasFatalActionEvidence(NSString *reason) {
    for (NSString *fatal in @[@"crash", @"terminated", @"exited unexpectedly", @"exc_bad_access", @"sigabrt", @"sigsegv", @"lost communication", @"testmanagerd", @"lost connection", @"disconnected",
                               @"not running", @"failed to synthesize"]) {
        if ([reason containsString:fatal]) return YES;
    }
    return NO;
}

static inline BOOL FBMayResumeTargetInterruption(NSException *exception, BOOL matched, BOOL unexpected,
                                               BOOL foreground) {
    return matched && !unexpected && foreground &&
        [exception.name isEqual:@"_XCTestCaseInterruptionException"] &&
        !FBHasFatalActionEvidence(exception.reason.lowercaseString ?: @"");
}

static inline BOOL FBIsRecoverableActionIssue(NSString *summary, NSString *details) {
    NSString *operation = summary.lowercaseString;
    NSString *decoration = @"ui automation failure: ";
    if ([operation hasPrefix:decoration]) operation = [operation substringFromIndex:decoration.length];
    if (![operation hasPrefix:@"failed to "]) return NO;
    NSArray<NSString *> *targetOperations = @[@"determine hittability", @"tap ", @"long press ",
                                              @"press ", @"swipe ", @"find ", @"resolve ",
                                              @"type text"];
    BOOL targetOperation = [operation hasPrefix:@"failed to no matches found for elements matching predicate"] ||
        [operation hasPrefix:@"failed to get matching snapshot: no matches found for elements matching predicate"];
    for (NSString *verb in targetOperations) {
        if ([operation hasPrefix:[@"failed to " stringByAppendingString:verb]]) {
            targetOperation = YES;
            break;
        }
    }
    if (!targetOperation) return NO;

    NSString *reason = [[NSString stringWithFormat:@"%@\n%@", summary, details ?: @""] lowercaseString];
    if (FBHasFatalActionEvidence(reason)) return NO;
    return [reason containsString:@"no matches found"] ||
           [reason containsString:@"activation point invalid"] ||
           [reason containsString:@"no suggested hit points"];
}

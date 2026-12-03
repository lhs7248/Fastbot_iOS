#import <Foundation/Foundation.h>

// Two additional per-run evidence slots, independent of the usual page budget.
static inline NSUInteger FBDensityEvidenceBucket(NSUInteger candidates) {
    return candidates >= 500 ? 2 : candidates >= 200 ? 1 : 0;
}

static inline BOOL FBShouldCaptureExitFailure(NSString *reason, NSUInteger count, BOOL alreadyCaptured) {
    return count < 4 && !alreadyCaptured &&
        [@[@"exit_loop",@"exit_unavailable",@"exit_limit"] containsObject:reason ?: @""];
}
static inline BOOL FBShouldCaptureModalFailure(NSUInteger count, BOOL alreadyCaptured) {
    return count<4 && !alreadyCaptured;
}

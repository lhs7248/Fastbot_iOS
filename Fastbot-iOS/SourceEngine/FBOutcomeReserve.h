#import <Foundation/Foundation.h>
#import <math.h>

// Native XCTest operations cannot be interrupted mid-gesture. Use observed
// action cost to reserve a bounded final, observation-only interval.
static inline NSTimeInterval FBOutcomeReserve(NSTimeInterval longestAction, BOOL readOnly) {
    if (readOnly) return 8;
    double cost = isfinite(longestAction) && longestAction > 0 ? longestAction : 0;
    return MIN(25, MAX(4, cost + 2));
}

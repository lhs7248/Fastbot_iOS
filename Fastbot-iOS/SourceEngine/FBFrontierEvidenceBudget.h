#import <Foundation/Foundation.h>

// Two additional per-run evidence slots, independent of the usual page budget.
static inline NSUInteger FBDensityEvidenceBucket(NSUInteger candidates) {
    return candidates >= 500 ? 2 : candidates >= 200 ? 1 : 0;
}

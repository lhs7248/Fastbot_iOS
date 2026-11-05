#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// Observation only. This class cannot authorize or synthesize any native action.
@interface FBBusinessDepth : NSObject
@property(nonatomic,readonly) BOOL valid;
@property(nonatomic,readonly) BOOL configured;
@property(nonatomic,readonly) BOOL finalOutcomePending;
@property(nonatomic,readonly) NSArray<NSDictionary *> *observationSelectors;
- (instancetype)initWithProfile:(nullable id)profile startTime:(NSTimeInterval)start deadline:(NSTimeInterval)deadline;
- (instancetype)initWithEnvironment:(NSDictionary<NSString *,NSString *> *)environment startTime:(NSTimeInterval)start deadline:(NSTimeInterval)deadline;
// Resolves only reviewed observation selectors, at most 128 nodes. Missing proof is invisible.
- (nullable NSDictionary *)snapshotByResolvingVisibility:(NSDictionary *)snapshot resolver:(BOOL (^)(NSDictionary *node))resolver;
- (void)observeSnapshot:(NSDictionary *)snapshot foreground:(BOOL)foreground atTime:(NSTimeInterval)time;
- (void)recordAction:(NSDictionary *)action target:(nullable NSDictionary *)target allowed:(BOOL)allowed executed:(BOOL)executed atTime:(NSTimeInterval)time;
- (void)invalidatePending;
// Recheck after costly observations/resolution and immediately before each native dispatch.
- (BOOL)canDispatchAtTime:(NSTimeInterval)time;
- (BOOL)expiredAtTime:(NSTimeInterval)time;
- (NSDictionary *)qualityAtTime:(NSTimeInterval)time finalSnapshotAvailable:(BOOL)available;
@end
NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface FBExplorationGuard : NSObject
@property(nonatomic,copy,readonly) NSString *fingerprint;
@property(nonatomic,readonly) NSUInteger noEffectCount;
@property(nonatomic,readonly) NSUInteger progressCount, observedActionCount;
@property(nonatomic,readonly) NSUInteger blockedCount;
// Rejected selections that neither spend a fresh retry nor eliminate an action.
@property(nonatomic,readonly) NSUInteger stalledRejectionCount;
- (nullable NSDictionary *)observeSnapshot:(NSDictionary *)normalized;
// Use the same projected candidates as the model; unrelated raw nodes are not progress.
- (nullable NSDictionary *)observePage:(NSDictionary *)page inputVisible:(BOOL)inputVisible;
// Defer effective routes while unattempted allowed actions remain; never reopen blocks.
- (NSArray<NSDictionary *> *)selectionExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates;
// Offer unvisited sibling tabs after a bounded number of actions in one region.
- (nullable NSArray<NSDictionary *> *)navigationExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates;
// Update the region budget from the current complete foreground observation.
- (nullable NSArray *)regionExclusionsForPage:(NSDictionary *)page atTime:(NSTimeInterval)now;
- (BOOL)regionNeedsExitAtTime:(NSTimeInterval)now;
- (BOOL)keyboardRegionNeedsExitAtTime:(NSTimeInterval)now;
- (BOOL)regionalExitBackoffAtTime:(NSTimeInterval)now;
- (BOOL)regionalRecoveryRequiredAtTime:(NSTimeInterval)now;
- (nullable NSArray *)keyboardExitExclusionsForPage:(NSDictionary *)page atTime:(NSTimeInterval)now;
@property(nonatomic, readonly, nullable) NSString *regionDecision;
@property(nonatomic, readonly) NSString *regionScene;
@property(nonatomic, readonly) NSUInteger exitAttempts;
@property(nonatomic, readonly) NSUInteger cooldownHits;
@property(nonatomic, readonly, nullable) NSString *navigationOutcome;
@property(nonatomic, readonly) BOOL protectingArrival;
// Scope exit decisions to complete foreground Monkey observations.
@property(nonatomic, readonly) BOOL hasObservedParent;
@property(nonatomic) BOOL nativePriorityEnabled;
@property(nonatomic) BOOL adaptiveEnabled;
@property(nonatomic, readonly) NSUInteger deferredRetryCount;
- (BOOL)hasForwardActionForCandidates:(NSArray *)candidates;
- (nullable NSArray *)exhaustedExitExclusionsForCandidates:(NSArray *)candidates;
- (NSArray *)forwardSelectionExclusionsForCandidates:(NSArray *)candidates;
// Prefer admitted navigation for a verified revisit. Permanent failures still veto it.
- (nullable NSArray<NSDictionary *> *)preferredExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates
                                                                 labels:(NSArray<NSString *> *)labels
                                                           reviewedBack:(nullable NSDictionary *)reviewedBack;
- (nullable NSArray<NSDictionary *> *)scrollExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates;
- (void)recordAction:(NSDictionary *)action executed:(BOOL)executed reason:(NSString *)reason;
- (NSArray<NSDictionary *> *)exclusionsForCandidates:(NSArray<NSDictionary *> *)candidates;
- (BOOL)hasAvailableActionForCandidates:(NSArray *)candidates canGoBack:(BOOL)canGoBack;
- (BOOL)confirmExhaustion:(BOOL)exhausted atTime:(NSTimeInterval)time;
- (NSString *)exhaustionContextForCandidates:(NSArray *)candidates canGoBack:(BOOL)canGoBack;
- (BOOL)confirmExhaustion:(BOOL)exhausted atTime:(NSTimeInterval)time context:(NSString *)context;
// Reopen effective routes only after new context discovery and when this context has an exit.
- (NSUInteger)beginNextPassForCandidates:(NSArray *)candidates canGoBack:(BOOL)canGoBack;
// Only graph-confirmed scene changes qualify. YES indicates a sustained route reset.
- (BOOL)observeConfirmedRoute:(NSString *)transition scene:(NSString *)scene atTime:(NSTimeInterval)now;
- (void)observeRecoveryProgress:(NSString *)transition atTime:(NSTimeInterval)now;
- (void)recordRecoveryAtTime:(NSTimeInterval)now;
- (NSUInteger)recoveryFailuresAtTime:(NSTimeInterval)now;
// Invalidate one interrupted dispatch without discarding the verified parent stack.
- (void)discardInterruptedAction;
- (void)clearPending;
@end
NS_ASSUME_NONNULL_END

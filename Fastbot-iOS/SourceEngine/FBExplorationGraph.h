#import <Foundation/Foundation.h>

// Owned by one Runner. The graph never retains XCUI elements or raw snapshots.
@interface FBExplorationGraph : NSObject
@property(nonatomic, readonly) NSDictionary *recommendation;
@property(nonatomic, readonly) NSString *selectionReason;
@property(nonatomic, readonly) NSDictionary *summary;
@property(nonatomic, readonly) NSDictionary *memory;
- (instancetype)initWithPolicy:(NSString *)policy history:(NSDictionary *)history;
- (NSDictionary *)observe:(NSDictionary *)page blocked:(NSArray *)blocked time:(double)now;
- (void)record:(NSDictionary *)action executed:(BOOL)executed reason:(NSString *)reason
         time:(double)time planned:(BOOL)planned;
- (void)updateRetestHints:(NSArray *)entries;
- (void)invalidate;
- (void)resetContextAt:(double)time;
- (NSArray *)maskForPlanWithAllowedExclusions:(NSArray *)excluded;
- (void)settleRegionAt:(double)time loop:(BOOL)loop;
@end

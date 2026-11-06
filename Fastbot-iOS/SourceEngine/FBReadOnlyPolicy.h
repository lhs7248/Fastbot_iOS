#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// A conservative host-configured action boundary, independent of the native model.
@interface FBReadOnlyPolicy : NSObject
@property(nonatomic,readonly) BOOL readOnly;
@property(nonatomic,readonly) BOOL valid;
@property(nonatomic,readonly) NSTimeInterval noveltySeconds;
- (instancetype)initWithEnvironment:(NSDictionary<NSString *,NSString *> *)environment;
- (NSDictionary *)projectSnapshot:(NSDictionary *)snapshot;
- (BOOL)allowsAction:(NSDictionary *)action target:(NSDictionary *)target inSnapshot:(NSDictionary *)snapshot;
- (BOOL)allowsEdgeBackForTarget:(NSDictionary *)target inSnapshot:(NSDictionary *)snapshot;
// Call with monotonic time. State deliberately survives exploration passes and app relaunches.
- (BOOL)knownContextExpired:(NSDictionary *)page atTime:(NSTimeInterval)time;
@end
NS_ASSUME_NONNULL_END

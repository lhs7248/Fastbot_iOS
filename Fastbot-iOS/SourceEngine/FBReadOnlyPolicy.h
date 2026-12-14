#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// A conservative host-configured action boundary, independent of the native model.
@interface FBReadOnlyPolicy : NSObject
@property(nonatomic,readonly) BOOL readOnly;
@property(nonatomic,readonly) BOOL valid;
@property(nonatomic,readonly) NSTimeInterval noveltySeconds;
- (instancetype)initWithEnvironment:(NSDictionary<NSString *,NSString *> *)environment;
- (BOOL)knownDevelopmentNotice:(NSDictionary *)snapshot environment:(NSDictionary *)env;
- (nullable NSString *)runtimeErrorInSnapshot:(NSDictionary *)snapshot;
- (NSDictionary *)projectSnapshot:(NSDictionary *)snapshot;
- (BOOL)allowsAction:(NSDictionary *)action target:(NSDictionary *)target inSnapshot:(NSDictionary *)snapshot;
- (BOOL)knownContextExpired:(NSDictionary *)page atTime:(NSTimeInterval)time;
@end
NS_ASSUME_NONNULL_END

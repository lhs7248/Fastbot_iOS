#import "FBInteractionClock.h"
@interface MockApp : NSObject
@property NSUInteger flags;
@end
@implementation MockApp
- (void)_performWithInteractionOptions:(NSUInteger)options block:(void (^)(void))block {
    self.flags=options;block();
}
@end
@interface Mock32 : NSObject
@property unsigned int flags;
@end
@implementation Mock32
- (void)_performWithInteractionOptions:(unsigned int)options block:(void (^)(void))block {
    self.flags=options;block();
}
@end
int main(int argc,char **argv){@autoreleasepool{
    MockApp *app=[MockApp new];
    __block int calls=0;
    FBScopedInteraction(app,NO,^{ ++calls; });
    NSCAssert(!app.flags && calls==1,@"disabled");
    FBScopedInteraction(app,YES,^{ ++calls; });
    NSCAssert(app.flags==3 && calls==2,@"one gesture");
    FBScopedInteraction([NSObject new],YES,^{ ++calls; });
    NSCAssert(calls==3,@"unsupported fallback");
    @try { FBScopedInteraction(app,YES,^{ ++calls; [NSException raise:@"failure" format:@"test"]; }); }
    @catch (NSException *e) { NSCAssert([e.name isEqual:@"failure"],@"propagate"); }
    NSCAssert(calls==4 && FBStalledSeconds(61,60,0)==0 && FBStalledSeconds(120,60,5)==60,@"no retry or double charge");
    NSCAssert(FBActiveSeconds(630,2,4,20,4)==600 && FBActiveSeconds(1,1,1,1,1)==0,@"effective time");
    NSCAssert(FBStalledSeconds(7,0,0)==0 && FBStalledSeconds(7,0,3)==3,@"dense tree vs slow gesture");
    Mock32 *app32=[Mock32 new];
    FBScopedInteraction(app32,YES,^{ ++calls; });
    NSCAssert(calls==5 && app32.flags==3,@"32-bit option mask");
    if(argc==2){
        double stalled=0,wall=0;
        for(NSString *line in [[NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"]){
            if(!line.length)continue;
            NSDictionary *e=[NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if([e[@"kind"] isEqual:@"action"]) stalled+=FBStalledSeconds([e[@"elapsedMs"] doubleValue]/1000,0,0);
            if([e[@"kind"] isEqual:@"summary"])wall=[e[@"elapsedSeconds"] doubleValue];
        }
        NSLog(@"raw %.2f blocked %.2f upper bound %.2f",wall,stalled,wall-stalled);
        NSCAssert(wall>600 && stalled>300 && wall-stalled<600,@"archived idle timeout must not pass");
    }
}return 0;}

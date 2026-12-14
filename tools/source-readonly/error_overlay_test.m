#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
@interface FBReadOnlyPolicy (ErrorTest)
- (NSString *)runtimeErrorInSnapshot:(NSDictionary *)snapshot;
@end
int main(int argc,const char **argv){@autoreleasepool{
 FBReadOnlyPolicy*p=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{}];
 if(![p respondsToSelector:@selector(runtimeErrorInSnapshot:)]){NSLog(@"FAIL runtime overlay detection missing");return 1;}
 NSDictionary *message=@{@"kind":@"staticText",@"label":@"console.error: fetch grayRules.json HTTP 404"};
 NSDictionary *raw=@{@"children":@[message,@{@"kind":@"button",@"label":@"Dismiss"},@{@"kind":@"button",@"label":@"Reload JS"}]};
 if(![[p runtimeErrorInSnapshot:raw] containsString:@"HTTP 404"])return 2;
 if([p runtimeErrorInSnapshot:@{@"children":@[message]}])return 3;
 NSDictionary *env=@{@"FASTBOT_DEV_404":@"1",@"BUNDLEID":@"org.reactjs.native.example.xlb.test",@"FASTBOT_READ_ONLY":@"0"};
 FBReadOnlyPolicy *test=[[FBReadOnlyPolicy alloc]initWithEnvironment:env];
 if([test knownDevelopmentNotice:raw environment:env])return 4;
 for(int i=1;i<argc;i++){
  NSDictionary *snap=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[i])] options:0 error:nil][@"snapshot"];
  if(![test knownDevelopmentNotice:snap environment:env])return 5;
  if([test knownDevelopmentNotice:snap environment:@{@"BUNDLEID":@"prod",@"FASTBOT_DEV_404":@"1"}])return 6;
  if([test knownDevelopmentNotice:snap environment:@{@"BUNDLEID":env[@"BUNDLEID"]}])return 7;
  if([test knownDevelopmentNotice:@{@"children":@[snap,message]} environment:env])return 8;
 }
 NSLog(@"runtime overlay tests passed");
}return 0;}

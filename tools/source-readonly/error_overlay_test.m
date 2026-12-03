#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
@interface FBReadOnlyPolicy (ErrorTest)
- (NSString *)runtimeErrorInSnapshot:(NSDictionary *)snapshot;
@end
int main(){@autoreleasepool{
 FBReadOnlyPolicy*p=[[FBReadOnlyPolicy alloc]initWithEnvironment:@{}];
 if(![p respondsToSelector:@selector(runtimeErrorInSnapshot:)]){NSLog(@"FAIL runtime overlay detection missing");return 1;}
 NSDictionary *message=@{@"kind":@"staticText",@"label":@"console.error: fetch grayRules.json HTTP 404"};
 NSDictionary *raw=@{@"children":@[message,@{@"kind":@"button",@"label":@"Dismiss"},@{@"kind":@"button",@"label":@"Reload JS"}]};
 if(![[p runtimeErrorInSnapshot:raw] containsString:@"HTTP 404"])return 2;
 if([p runtimeErrorInSnapshot:@{@"children":@[message]}])return 3;
 NSLog(@"runtime overlay tests passed");
}return 0;}

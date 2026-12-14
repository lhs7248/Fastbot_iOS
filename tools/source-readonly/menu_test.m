#import <Foundation/Foundation.h>
#import "FBReadOnlyPolicy.h"
#import "FBTreeAdapter.h"
int main(int argc, char **argv) { @autoreleasepool {
    if (argc != 2) return 1;
    NSDictionary *raw = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])]
                                                       options:0 error:nil][@"snapshot"];
    if (!raw) return 1;
    NSArray *labelsByApp[2];
    for (NSUInteger i = 0; i < 2; i++) {
        NSString *bundle = i ? @"other.app" : @"org.reactjs.native.example.xlb.test";
        FBReadOnlyPolicy *policy = [[FBReadOnlyPolicy alloc] initWithEnvironment:@{
            @"BUNDLEID":bundle, @"FASTBOT_ALLOWED_LABELS":@"[\"工作台\",\"库存查询\",\"筛选\"]"}];
        NSArray *candidates = [FBTreeAdapter pageFromSnapshot:[policy projectSnapshot:raw] bundleID:bundle][@"candidates"];
        labelsByApp[i] = [candidates valueForKey:@"label"];
        if ([labelsByApp[i] containsObject:@"日历"]) {
            NSLog(@"Menu layout cannot grant an unreviewed click");
            return 2;
        }
    }
    if (![labelsByApp[0] isEqual:labelsByApp[1]]) return 3;
    NSLog(@"Menu uses the same read-only admission for both bundle IDs");
} return 0; }

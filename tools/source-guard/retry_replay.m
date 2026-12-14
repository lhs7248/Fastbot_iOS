// Inject a first miss into a real archived candidate set. No device input.
#import "FBExplorationGuard.h"
#import "FBTreeAdapter.h"
int main(int argc, const char **argv) {
    NSUInteger frames=0, trials=0, deferred=0, clicks=0;
    for (int i=1;i<argc;i++) @autoreleasepool {
        NSData *data=[NSData dataWithContentsOfFile:@(argv[i])];
        NSDictionary *snapshot=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil][@"snapshot"];
        if (!snapshot) continue;
        NSDictionary *page=[FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"];
        NSArray *items=page[@"candidates"];
        FBExplorationGuard *guard=[FBExplorationGuard new];
        guard.nativePriorityEnabled=YES; guard.adaptiveEnabled=YES;
        [guard observePage:page inputVisible:NO];
        NSArray *mask=[guard forwardSelectionExclusionsForCandidates:items];
        NSMutableOrderedSet *ops=[NSMutableOrderedSet orderedSet];
        for (NSDictionary *c in items) {
            NSMutableArray *acts=[NSMutableArray array];
            if ([c[@"clickable"] boolValue]) [acts addObject:@"CLICK"];
            if ([c[@"scrollable"] boolValue]) [acts addObjectsFromArray:c[@"scrollDirections"] ?: @[]];
            for (NSString *act in acts) {
                NSDictionary *op=@{@"act":act,@"pos":c[@"bounds"]};
                if (![mask containsObject:op]) [ops addObject:op];
            }
        }
        frames++;
        NSUInteger sampledClicks=0;
        for (NSDictionary *op in ops) {
            BOOL click=[op[@"act"] isEqual:@"CLICK"];
            if (click && sampledClicks++>=4) continue;
            for (int executed=0;executed<=1;executed++) @autoreleasepool {
                FBExplorationGuard *g=[FBExplorationGuard new];
                g.nativePriorityEnabled=YES; g.adaptiveEnabled=YES;
                [g observePage:page inputVisible:NO];
                [g recordAction:op executed:executed reason:executed ? @"" : @"no_hittable_target"];
                [g observePage:page inputVisible:NO];
                NSArray *after=[g forwardSelectionExclusionsForCandidates:items];
                trials++; clicks+=click;
                if (!g.deferredRetryCount) continue;
                deferred++;
                NSMutableSet *remaining=[NSMutableSet set];
                for (NSDictionary *item in items) {
                    if ([item[@"clickable"] boolValue])
                        [remaining addObject:@{@"act":@"CLICK",@"pos":item[@"bounds"]}];
                    for (NSString *axis in item[@"scrollDirections"])
                        if ([item[@"scrollable"] boolValue]) [remaining addObject:@{@"act":axis,@"pos":item[@"bounds"]}];
                }
                [remaining minusSet:[NSSet setWithArray:after]];
                NSCAssert(remaining.count, @"lost last forward choice");
                NSCAssert(![[g exclusionsForCandidates:items] containsObject:op], @"first miss permanently blocked");
            }
        }
    }
    printf("frames=%lu trials=%lu deferred=%lu clicks=%lu\n",(unsigned long)frames,(unsigned long)trials,(unsigned long)deferred,(unsigned long)clicks);
    return trials && deferred ? 0 : 1;
}

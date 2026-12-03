#import <Foundation/Foundation.h>
#import "FBExplorationGuard.h"
#import "FBTreeAdapter.h"
#import "FBExplorationGraph.h"

static NSDictionary *readJSON(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}
static void checkRotation(FBExplorationGuard *guard, NSDictionary *root, double now) {
    [guard observePage:root inputVisible:NO];
    NSArray *mask = [guard regionExclusionsForPage:root atTime:now];
    NSCAssert([mask containsObject:@{@"act":@"BACK"}], @"root must not back out");
    NSUInteger choices = 0;
    for (NSDictionary *candidate in root[@"candidates"]) {
        if (![candidate[@"clickable"] boolValue]) continue;
        NSMutableArray *pos = [NSMutableArray array];
        for (NSNumber *n in candidate[@"bounds"]) [pos addObject:@(llround(n.doubleValue))];
        NSDictionary *click = @{@"act":@"CLICK", @"pos":pos};
        if ([mask containsObject:click]) continue;
        NSCAssert(candidate[@"navigationTabID"] && ![candidate[@"navigationSelected"] boolValue], @"non-tab leaked");
        ++choices;
    }
    NSCAssert(choices, @"no alternative tab");
    NSLog(@"injected root: %lu eligible other tabs", (unsigned long)choices);
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        NSCAssert(argc == 2, @"pass exploration directory");
        NSString *dir = @(argv[1]);
        NSString *lines = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"exploration.jsonl"]
                                                   encoding:NSUTF8StringEncoding error:nil];
        FBExplorationGuard *guard = [FBExplorationGuard new];
        FBExplorationGraph *shadow = [[FBExplorationGraph alloc] initWithPolicy:@"shadow" history:nil];
        FBExplorationGraph *frontier = [[FBExplorationGraph alloc] initWithPolicy:@"frontier" history:nil];
        NSUInteger graphFrames = 0;
        NSDictionary *root = nil;
        double start = 0, now = 0, previous = 0;
        NSUInteger exits = 0, cycles = 0, actions = 0, missing = 0;
        for (NSString *line in [lines componentsSeparatedByString:@"\n"]) {
            if (!line.length) continue;
            NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([event[@"kind"] isEqual:@"page_observation"]) {
                now = [event[@"monotonicSeconds"] doubleValue];
                if (!start) start = now;
            }
            if (![event[@"kind"] isEqual:@"action"]) continue;
            ++actions;
            NSString *file = [NSString stringWithFormat:@"device/observed-%@.json", event[@"pageKey"]];
            NSDictionary *snapshot = readJSON([dir stringByAppendingPathComponent:file])[@"snapshot"];
            NSDictionary *page = snapshot ? [FBTreeAdapter pageFromSnapshot:snapshot bundleID:@"replay"] : nil;
            if (!event[@"structureToken"]) ++missing;
            if (!root) { NSCAssert(page, @"missing first page"); root = page; }
            // Most frames have only counts. Never synthesize a clickable target.
            NSMutableArray *items = [NSMutableArray array];
            for (NSUInteger i = 0; i < [event[@"candidateCount"] unsignedIntegerValue]; ++i) [items addObject:@{}];
            NSDictionary *frame = @{@"pageKey":event[@"pageKey"], @"activityKey":event[@"activityKey"],
                @"nodeCount":event[@"nodeCount"], @"candidates":page[@"candidates"] ?: items};
            [guard observePage:frame inputVisible:NO];
            NSArray *exit = [guard regionExclusionsForPage:frame atTime:now];
            if (exit && ( [guard.regionDecision isEqual:@"cycle"] || [guard.regionDecision isEqual:@"region_budget"])) {
                if (!exits) {
                    NSCAssert(previous-start < 75, @"missed budget boundary");
                    NSCAssert(![exit containsObject:@{@"act":@"BACK"}], @"deep exit blocked");
                    NSLog(@"first exit %.1fs reason=%@", now-start, guard.regionDecision);
                    // Exercise the return branch separately so replay stays on the recorded path.
                    FBExplorationGuard *branch = [FBExplorationGuard new];
                    [branch observePage:root inputVisible:NO];
                    [branch regionExclusionsForPage:root atTime:start];
                    [branch observePage:frame inputVisible:NO];
                    NSCAssert([branch regionExclusionsForPage:frame atTime:start+75], @"deep exit");
                    [branch recordAction:@{@"act":@"BACK"} executed:YES reason:@""];
                    checkRotation(branch, root, start+76);
                }
                ++exits;
                if ([guard.regionDecision isEqual:@"cycle"]) {
                    if (!cycles) NSLog(@"first repeated sequence %.1fs", now-start);
                    ++cycles;
                }
            }
            previous = now;
            NSMutableDictionary *action = [event mutableCopy];
            if (event[@"bounds"]) action[@"pos"] = event[@"bounds"];
            if (page && [page[@"candidates"] count] == [event[@"candidateCount"] integerValue] &&
                [page[@"nodeCount"] isEqual:event[@"nodeCount"]]) {
                ++graphFrames;
                for (FBExplorationGraph *graph in @[shadow,frontier]) {
                    [graph observe:page blocked:@[] time:now];
                    if (graph == shadow) NSCAssert(![graph maskForPlanWithAllowedExclusions:@[]], @"passive");
                    [graph record:action executed:[event[@"executed"] boolValue] reason:event[@"reason"] time:now planned:NO];
                }
            } else {
                [shadow invalidate];
                [frontier invalidate];
            }
            [guard recordAction:action executed:[event[@"executed"] boolValue] reason:event[@"reason"]];
        }
        NSCAssert(graphFrames && [shadow.summary isEqual:frontier.summary], @"same recorded transitions");
        NSLog(@"usable archived snapshots %lu, missing or mismatched %lu", (unsigned long)graphFrames, (unsigned long)(actions-graphFrames));
        NSDictionary *coverage = shadow.summary;
        NSLog(@"replayed exact operations=%@ entry families=%@ record operations=%@ record families=%@ confirmed families=%@",
              coverage[@"entries"],coverage[@"entryFamilies"],coverage[@"recordOperations"],coverage[@"recordFamilies"],coverage[@"reachedFamilies"]);
        NSLog(@"legacy frames without exact structureToken: %lu", (unsigned long)missing);
        NSLog(@"actions=%lu exit windows=%lu cycle windows=%lu", (unsigned long)actions,(unsigned long)exits,(unsigned long)cycles);
        NSCAssert(exits && cycles, @"expected both exit and loop evidence");
    }
    return 0;
}

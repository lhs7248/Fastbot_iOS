#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"

static NSDictionary *page(NSString *title, NSString *row, NSString *button, NSInteger offset) {
    return [FBTreeAdapter pageFromSnapshot:@{@"kind":@"other",@"frame":@[@0,@0,@320,@640],@"children":@[
        @{@"kind":@"staticText",@"frame":@[@90,@44,@140,@35],@"label":title},
        @{@"kind":@"cell",@"frame":@[@10,@(120+offset),@260,@34],@"label":row},
        @{@"kind":@"button",@"frame":@[@10,@(180+offset),@55,@36],@"identifier":button,@"label":@"Next"}
    ]} bundleID:@"sample"];
}

static NSString *tabToken(NSInteger pathIndex) {
    NSDictionary *raw = @{@"kind":@"application",@"frame":@[@0,@0,@320,@640],@"children":@[
        @{@"kind":@"tabBar",@"frame":@[@0,@580,@320,@60],@"children":@[
            @{@"kind":@"button",@"label":@"One",@"selected":@YES,@"frame":@[@0,@580,@160,@60],@"nativePath":@[@0,@(pathIndex)]},
            @{@"kind":@"button",@"label":@"Two",@"frame":@[@160,@580,@160,@60],@"nativePath":@[@0,@(pathIndex+1)]}
        ]}
    ]};
    for (NSDictionary *c in [FBTreeAdapter pageFromSnapshot:raw bundleID:@"sample"][@"candidates"])
        if ([c[@"navigationSelected"] boolValue]) return c[@"entryToken"];
    return nil;
}

int main(void) {
    @autoreleasepool {
        NSDictionary *a=page(@"Items 1",@"Record A",@"next",0);
        NSDictionary *b=page(@"Items 2",@"Record B",@"next",2);
        NSCAssert([a[@"structureToken"] isEqual:b[@"structureToken"]], @"data and small layout shifts merge");
        NSCAssert(![a[@"instanceToken"] isEqual:b[@"instanceToken"]], @"instances remain distinct");
        NSCAssert(![a[@"structureToken"] isEqual:page(@"Reports",@"Record A",@"next",0)[@"structureToken"]], @"distinct title");
        NSCAssert(![a[@"structureToken"] isEqual:page(@"Items 1",@"Record A",@"edit",0)[@"structureToken"]], @"distinct function");
        NSCAssert(tabToken(1) && [tabToken(1) isEqual:tabToken(3)], @"same tab survives native path changes");
        NSLog(@"semantic scene identity fixtures passed");
    }
}

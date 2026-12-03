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
        NSMutableArray *rows = [NSMutableArray array];
        for (NSUInteger i=0;i<3;i++) [rows addObject:@{@"kind":@"cell", @"label":[NSString stringWithFormat:@"Record %lu",(unsigned long)i], @"frame":@[@0,@(100+i*45),@320,@40]}];
        NSDictionary *table = @{@"kind":@"table",@"frame":@[@0,@100,@320,@200],@"children":rows};
        NSDictionary *menu = @{@"kind":@"button",@"label":@"Settings",@"frame":@[@0,@400,@100,@45]};
        NSDictionary *list = [FBTreeAdapter pageFromSnapshot:@{@"kind":@"application",@"frame":@[@0,@0,@320,@640],@"children":@[table,menu]} bundleID:@"sample"];
        NSMutableSet *exact=[NSMutableSet set], *families=[NSMutableSet set];
        for (NSDictionary *c in list[@"candidates"]) {
            if ([c[@"role"] isEqual:@"cell"]) {
                [exact addObject:c[@"entryToken"]];
                NSCAssert(c[@"recordFamilyToken"], @"recognized repeated native data row must have a family");
                [families addObject:c[@"recordFamilyToken"]];
            } else NSCAssert(!c[@"recordFamilyToken"], @"function button and container retain individual semantics");
        }
        NSCAssert(exact.count==3 && families.count==1, @"three exact row operations one inferred record family");
        NSArray *functions = @[@"Sales 1",@"Inventory 2",@"Reports 3"];
        NSMutableArray *menuRows = [NSMutableArray array];
        for (NSUInteger i=0;i<3;i++) [menuRows addObject:@{@"kind":@"cell",@"label":functions[i],@"frame":@[@0,@(100+i*45),@320,@40]}];
        NSDictionary *menuTable = @{@"kind":@"table",@"frame":@[@0,@100,@320,@200],@"children":menuRows};
        NSDictionary *menuPage=[FBTreeAdapter pageFromSnapshot:menuTable bundleID:@"sample"];
        for (NSDictionary *c in menuPage[@"candidates"]) NSCAssert(!c[@"recordFamilyToken"], @"numeric badges do not merge different function labels");
        NSLog(@"semantic scene identity fixtures passed");
    }
}

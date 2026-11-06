#import <Foundation/Foundation.h>
#import "FBExplorationGuard.h"
#define CHECK(x) do{if(!(x)){NSLog(@"FAIL line %d",__LINE__);return 1;}}while(0)
int main(){@autoreleasepool{
 FBExplorationGuard*g=[FBExplorationGuard new];
 NSDictionary*a=@{@"clickable":@YES,@"label":@"Inventory",@"bounds":@[@0,@0,@100,@40]};
 NSDictionary*b=@{@"clickable":@YES,@"label":@"Products",@"bounds":@[@0,@50,@100,@90]};
 NSDictionary*page=@{@"pageKey":@"catalogue",@"candidates":@[a,b]};
 NSDictionary*action=@{@"act":@"CLICK",@"pos":a[@"bounds"]};
 [g observeSnapshot:@{@"kind":@"other",@"label":@"catalogue"}];
 [g recordAction:action executed:YES reason:@""];
 [g observeSnapshot:@{@"kind":@"other",@"label":@"inventory"}];
 [g observeSnapshot:@{@"kind":@"other",@"label":@"catalogue"}];
 CHECK([[g selectionExclusionsForCandidates:page[@"candidates"]] containsObject:action]);
 CHECK(![[g selectionExclusionsForCandidates:@[a]] containsObject:action]);
 CHECK([g hasAvailableActionForCandidates:page[@"candidates"] canGoBack:NO]);
 [g recordAction:@{@"act":@"CLICK",@"pos":b[@"bounds"]} executed:NO reason:@"unsafe"];
 CHECK(![[g selectionExclusionsForCandidates:page[@"candidates"]] containsObject:action]);
 [g observePage:page inputVisible:NO];NSString*fp=g.fingerprint;
 [g observePage:[page mutableCopy] inputVisible:NO];CHECK([fp isEqual:g.fingerprint]);
 [g observePage:page inputVisible:YES];CHECK(![fp isEqual:g.fingerprint]);
 NSMutableDictionary*changed=[a mutableCopy];changed[@"label"]=@"Different business";
 [g observePage:@{@"pageKey":@"catalogue",@"candidates":@[changed,b]} inputVisible:NO];CHECK(![fp isEqual:g.fingerprint]);
 NSLog(@"route feedback passed");
}return 0;}

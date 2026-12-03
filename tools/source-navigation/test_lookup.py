from pathlib import Path
import subprocess,tempfile,atexit,shutil,re
work=Path(tempfile.mkdtemp(prefix="fastbot-native-path-"));atexit.register(shutil.rmtree,work)
r=Path(__file__).resolve().parents[2]
s=(r/'Fastbot-iOS/SourceEngine/FBSourceExplorer.m').read_text();a=re.search(r'^    if\s*\(\s*\(?\[target\[@"recognition"\] isEqual:@"inferred_header_back"\]',s,re.M).start();b=s.index('    XCUIElementQuery *query = [app descendantsMatchingType:',a);branch=s[a:b]
prefix='''#import <Foundation/Foundation.h>
#import "FBTreeAdapter.h"
typedef NSRect CGRect;
#define CGRectGetMaxX NSMaxX
#define CGRectGetMaxY NSMaxY
#define XCUIElementTypeAny 0
static double CACurrentMediaTime(){return 10;}
@protocol XCUIElementSnapshot
@property CGRect frame;
@property BOOL enabled;
@property NSUInteger elementType;
@property NSString *identifier;
@property NSString *label;
@end
@class XCUIElement;
@interface Query:NSObject
@property NSArray *items;
-(XCUIElement*)elementBoundByIndex:(NSUInteger)i;
@end
@interface XCUIElement:NSObject<XCUIElementSnapshot>
@property CGRect frame;
@property BOOL enabled;
@property NSUInteger elementType;
@property NSString *identifier;
@property NSString *label;
@property BOOL hittable;
@property NSArray *children;
@property NSUInteger snapshotCalls;
-(Query*)childrenMatchingType:(NSUInteger)t;
-(id<XCUIElementSnapshot>)snapshotWithError:(id)e;
@end
@implementation Query
-(XCUIElement*)elementBoundByIndex:(NSUInteger)i{return i<self.items.count?self.items[i]:nil;}
@end
@implementation XCUIElement
-(Query*)childrenMatchingType:(NSUInteger)t{Query*q=[Query new];q.items=self.children;return q;}
-(id<XCUIElementSnapshot>)snapshotWithError:(id)e{self.snapshotCalls++;return self;}
@end
static XCUIElement *lookup(XCUIElement *app,NSDictionary *target,NSMutableDictionary *diagnostic,double groupDeadline){
'''
suffix='''return nil;}
static void ck(BOOL b){if(!b)exit(1);}
int main(){@autoreleasepool{
XCUIElement*app=[XCUIElement new],*arrow=[XCUIElement new];arrow.enabled=YES;arrow.hittable=YES;arrow.frame=NSMakeRect(8,48,20,43);arrow.elementType=1;arrow.label=@"";arrow.identifier=@"";
NSMutableArray*nodes=[NSMutableArray array];for(int i=0;i<500;i++)[nodes addObject:[XCUIElement new]];nodes[499]=arrow;app.children=nodes;
NSMutableDictionary*t=[@{@"recognition":@"inferred_header_back",@"nativePath":@[@499],@"liveMatchCount":@1,@"type":@1,@"label":@"",@"identifier":@"",@"originalBounds":@[@8,@48,@28,@91]} mutableCopy];NSMutableDictionary*d=[NSMutableDictionary dictionary];
ck(lookup(app,t,d,20)==arrow);ck(arrow.snapshotCalls==1);ck([d[@"method"] isEqual:@"reviewed_native_path"]);
arrow.hittable=NO;ck(lookup(app,t,d,20)==nil);arrow.hittable=YES;
arrow.label=@"Other";ck(lookup(app,t,d,20)==nil);arrow.label=@"";
arrow.frame=NSMakeRect(100,200,20,43);ck(lookup(app,t,d,20)==nil);arrow.frame=NSMakeRect(8,48,20,43);
t[@"nativePath"]=@[@-1];ck(lookup(app,t,d,20)==nil);t[@"nativePath"]=@[@499];
ck(lookup(app,t,d,9)==nil);t[@"liveMatchCount"]=@2;ck(lookup(app,t,d,20)==nil);
// Labeled native sheet buttons must use the exact live query rather than
// assuming an accessibility snapshot's child indexes are XCUI query indexes.
t[@"recognition"]=@"native_role";t[@"navigationSheetDismiss"]=@YES;t[@"liveMatchCount"]=@1;
t[@"label"]=@"Close selection";arrow.label=@"Close selection";
NSUInteger calls=arrow.snapshotCalls;ck(lookup(app,t,d,20)==nil);ck(arrow.snapshotCalls==calls);
NSLog(@"actual native-path branch passed");}return 0;}
'''
p=work/'lookup_fixture.m';p.write_text(prefix+branch+suffix)
subprocess.run(['clang','-fobjc-arc','-framework','Foundation','-I',str(r/'Fastbot-iOS/SourceEngine'),str(r/'Fastbot-iOS/SourceEngine/FBTreeAdapter.m'),str(p),'-o',str(work/'lookup_fixture')],check=True)
subprocess.run([str(work/'lookup_fixture')],check=True)

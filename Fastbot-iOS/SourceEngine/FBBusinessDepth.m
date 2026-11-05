#import "FBBusinessDepth.h"
#import <math.h>
static BOOL text(id v) {
    if (![v isKindOfClass:NSString.class] || ![v length] || [v length]>100 || ![v isEqual:[v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]]) return NO;
    for (NSUInteger i=0;i<[v length];i++) { unichar c=[v characterAtIndex:i]; if(c<32 || c==127 || (CFStringIsSurrogateHighCharacter(c) && (i+1==[v length] || !CFStringIsSurrogateLowCharacter([v characterAtIndex:++i]))) || CFStringIsSurrogateLowCharacter(c)) return NO; }
    return YES;
}
static BOOL keys(NSDictionary *v,NSArray *allowed) { if (![v isKindOfClass:NSDictionary.class]) return NO;for(id k in v)if(![allowed containsObject:k])return NO;return YES; }
static BOOL integer(id v,NSInteger low,NSInteger high) { return [v isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)v)!=CFBooleanGetTypeID() && !CFNumberIsFloatType((__bridge CFNumberRef)v) && floor([v doubleValue])==[v doubleValue] && [v doubleValue]>=low && [v doubleValue]<=high; }
static BOOL labels(id v,NSUInteger max) { if(![v isKindOfClass:NSArray.class] || ![v count] || [v count]>max)return NO;for(id s in v)if(!text(s))return NO;return [NSSet setWithArray:v].count==[v count]; }
static BOOL frame(id a,double *x,double *y,double *w,double *h) { if(![a isKindOfClass:NSArray.class] || [a count]!=4)return NO;for(id n in a)if(![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue]))return NO;*x=[a[0] doubleValue];*y=[a[1] doubleValue];*w=[a[2] doubleValue];*h=[a[3] doubleValue];return *w>0&&*h>0; }
@interface FBBusinessDepth ()
@property(nonatomic) BOOL valid,configured,expired,pendingOutcome;
@property(nonatomic) NSArray *pages,*observationSelectors;
@property(nonatomic) NSDictionary *profile,*pending;
@property(nonatomic) NSString *current;
@property(nonatomic) NSMutableSet *seenPages,*details;
@property(nonatomic) NSMutableArray *transitions,*arrivals,*catalogues;
@property(nonatomic) double start,deadline,lastBusiness,lastNovelty,maxBusiness,maxNovelty,lastTime;
@end
@implementation FBBusinessDepth
- (instancetype)initWithProfile:(id)p startTime:(double)start deadline:(double)deadline {
    if(!(self=[super init]))return nil;
    _start=_lastTime=_lastBusiness=_lastNovelty=start;_deadline=deadline;_valid=isfinite(start)&&isfinite(deadline)&&deadline>start;
    _seenPages=[NSMutableSet set];_details=[NSMutableSet set];_transitions=[NSMutableArray array];_arrivals=[NSMutableArray array];_catalogues=[NSMutableArray array];_observationSelectors=@[];
    _configured=p!=nil;if(!_configured)return self;
    _valid=_valid && keys(p,@[@"version",@"pages",@"min_business_pages",@"min_distinct_details",@"require_catalogue"]);
    if(!_valid)return self;
    _valid=integer(p[@"version"],1,1)&&integer(p[@"min_business_pages"],1,16)&&integer(p[@"min_distinct_details"],1,100)&&[p[@"require_catalogue"] isKindOfClass:NSNumber.class]&&CFGetTypeID((__bridge CFTypeRef)p[@"require_catalogue"])==CFBooleanGetTypeID()&&[p[@"pages"] isKindOfClass:NSArray.class]&&[p[@"pages"] count]>0&&[p[@"pages"] count]<=16;
    if(!_valid)return self;
    NSMutableSet *ids=[NSMutableSet set],*headers=[NSMutableSet set];NSMutableArray *selectors=[NSMutableArray array];BOOL detail=NO,catalogue=NO;NSUInteger businessCount=0;
    for(id page in p[@"pages"]) {
        if(!keys(page,@[@"id",@"kind",@"scope_identifier",@"header",@"required_labels",@"record",@"entry_labels"])) {_valid=NO;break;}
        if(!text(page[@"id"])||!text(page[@"scope_identifier"])||!text(page[@"header"])||![ @[@"business",@"detail",@"catalogue"] containsObject:page[@"kind"]]||!labels(page[@"required_labels"],8)||[ids containsObject:page[@"id"]]||[headers containsObject:page[@"header"]]) {_valid=NO;break;}
        if([page[@"kind"] isEqual:@"business"])businessCount++;
        [ids addObject:page[@"id"]];[headers addObject:page[@"header"]];
        if(page[@"entry_labels"]&&!labels(page[@"entry_labels"],8)){_valid=NO;break;}
        if([page[@"kind"] isEqual:@"detail"]) {detail=YES;id r=page[@"record"];if(!keys(r,@[@"label_prefix",@"identifier"])||!text(r[@"label_prefix"])||(r[@"identifier"]&&!text(r[@"identifier"]))){_valid=NO;break;}[selectors addObject:@{@"prefix":r[@"label_prefix"],@"identifier":r[@"identifier"] ?: @""}];}
        else if(page[@"record"]){_valid=NO;break;}
        if([page[@"kind"] isEqual:@"catalogue"]){catalogue=YES;if(!labels(page[@"entry_labels"],8)){_valid=NO;break;}}
        [selectors addObject:@{@"identifier":page[@"scope_identifier"]}];[selectors addObject:@{@"label":page[@"header"]}];
        for(NSString *label in page[@"required_labels"])[selectors addObject:@{@"label":label}];
    }
    _valid=_valid && detail && (![p[@"require_catalogue"] boolValue]||catalogue) && [p[@"min_business_pages"] integerValue]<=businessCount;
    if(_valid){_profile=[p copy];_pages=p[@"pages"];_observationSelectors=selectors;}
    return self;
}
- (instancetype)initWithEnvironment:(NSDictionary<NSString *,NSString *> *)env startTime:(double)start deadline:(double)deadline {
    NSString *raw=env[@"FASTBOT_BUSINESS_PROFILE"];
    if(!raw || ([raw isKindOfClass:NSString.class] && !raw.length))return [self initWithProfile:nil startTime:start deadline:deadline];
    id p=nil;
    if([raw isKindOfClass:NSString.class]&&[raw lengthOfBytesUsingEncoding:NSUTF8StringEncoding]<=32768)p=[NSJSONSerialization JSONObjectWithData:[raw dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingFragmentsAllowed error:nil];
    self=[self initWithProfile:p ?: @{} startTime:start deadline:deadline];
    if([env[@"FASTBOT_READ_ONLY"] isEqual:@"0"] || (env[@"FASTBOT_NOVELTY_SECONDS"]&&![env[@"FASTBOT_NOVELTY_SECONDS"] isEqual:@"180"]))self.valid=NO;
    return self;
}
- (NSDictionary *)resolveNode:(NSDictionary *)node resolver:(BOOL (^)(NSDictionary *))resolver remaining:(NSUInteger *)remaining observations:(NSUInteger *)observations depth:(NSUInteger)depth {
    if(![node isKindOfClass:NSDictionary.class]||depth>48||!*remaining)return nil;(*remaining)--;
    BOOL relevant=NO;
    for(NSDictionary *selector in self.observationSelectors) {
        if(selector[@"label"] && [selector[@"label"] isEqual:node[@"label"]])relevant=YES;
        if(selector[@"identifier"] && !selector[@"prefix"] && [selector[@"identifier"] isEqual:node[@"identifier"]])relevant=YES;
        if(selector[@"prefix"] && [node[@"label"] isKindOfClass:NSString.class] && [node[@"label"] hasPrefix:selector[@"prefix"]] && (![selector[@"identifier"] length]||[selector[@"identifier"] isEqual:node[@"identifier"]]))relevant=YES;
    }
    NSMutableDictionary *copy=[node mutableCopy];[copy removeObjectForKey:@"visible"];
    if(relevant){if(++*observations>128)return nil;copy[@"visible"]=@(resolver(node));}
    NSMutableArray *children=[NSMutableArray array];for(id child in node[@"children"]){NSDictionary *resolved=[self resolveNode:child resolver:resolver remaining:remaining observations:observations depth:depth+1];if(!resolved)return nil;[children addObject:resolved];}copy[@"children"]=children;return copy;
}
- (NSDictionary *)snapshotByResolvingVisibility:(NSDictionary *)snapshot resolver:(BOOL (^)(NSDictionary *))resolver {
    NSUInteger remaining=5000,observations=0;
    return [self resolveNode:snapshot resolver:resolver remaining:&remaining observations:&observations depth:0];
}
- (BOOL)expiredAtTime:(double)t {
    if(!self.configured)return NO;
    if(!isfinite(t)||t<self.lastTime){self.expired=YES;return YES;}
    self.lastTime=t;self.maxBusiness=MAX(self.maxBusiness,t-self.lastBusiness);self.maxNovelty=MAX(self.maxNovelty,t-self.lastNovelty);
    if(t-self.lastBusiness>=180 || t-self.lastNovelty>=180)self.expired=YES;
    return self.expired;
}
- (void)collect:(NSDictionary *)n viewport:(NSArray *)viewport nodes:(NSMutableArray *)out depth:(NSUInteger)d remaining:(NSUInteger *)remaining {
    if(![n isKindOfClass:NSDictionary.class] || d>48 || !*remaining)return;(*remaining)--;
    if([n[@"visible"] isEqual:@NO]||[n[@"hidden"] boolValue])return;
    double x,y,w,h,vx,vy,vw,vh;
    if(!frame(viewport,&vx,&vy,&vw,&vh)||!frame(n[@"frame"],&x,&y,&w,&h)||x<vx||y<vy||x+w>vx+vw||y+h>vy+vh)return;
    if([n[@"visible"] isEqual:@YES])[out addObject:n];
    for(id child in n[@"children"])[self collect:child viewport:viewport nodes:out depth:d+1 remaining:remaining];
}
- (NSArray *)visibleNodes:(NSDictionary *)snapshot {
    NSMutableArray *nodes=[NSMutableArray array];NSUInteger remaining=5001;[self collect:snapshot viewport:snapshot[@"frame"] nodes:nodes depth:0 remaining:&remaining];return remaining?nodes:@[];
}
- (NSString *)record:(NSDictionary *)page nodes:(NSArray *)nodes {
    NSDictionary *r=page[@"record"];if(!r)return nil;NSString *found=nil;
    for(NSDictionary *n in nodes) {NSString *s=n[@"label"];if(!text(s)||![s hasPrefix:r[@"label_prefix"]]||s.length<=[r[@"label_prefix"] length]||(r[@"identifier"]&&![r[@"identifier"] isEqual:n[@"identifier"]]))continue;if(found)return nil;found=[s substringFromIndex:[r[@"label_prefix"] length]];}
    return found;
}
- (void)observeSnapshot:(NSDictionary *)s foreground:(BOOL)foreground atTime:(double)t {
    if(!self.valid||!self.configured)return;
    // Check before accepting novelty. Crossing the boundary is a permanent failure.
    BOOL expired=[self expiredAtTime:t];
    if(expired||t>=self.deadline||!foreground){self.pending=nil;self.current=nil;return;}
    self.pendingOutcome=NO;
    NSArray *all=[self visibleNodes:s];NSDictionary *match=nil;NSString *record=nil;
    for(NSDictionary *p in self.pages) {
        NSArray *scopes=[all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"identifier == %@",p[@"scope_identifier"]]];
        if(scopes.count!=1)continue;
        NSArray *nodes=[self visibleNodes:scopes[0]];NSUInteger headers=0;for(NSDictionary *n in all)if([n[@"label"] isEqual:p[@"header"]])headers++;
        if(headers!=1)continue;
        BOOL complete=NO;for(NSDictionary *n in nodes)if([n[@"label"] isEqual:p[@"header"]])complete=YES;
        for(NSString *required in p[@"required_labels"]) {NSUInteger count=0;for(NSDictionary *n in nodes)if([n[@"label"] isEqual:required])count++;if(count!=1)complete=NO;}
        if(!complete)continue;
        if(match){match=nil;break;}match=p;record=[self record:p nodes:nodes];
    }
    if(!match){self.current=nil;self.pending=nil;return;}
    BOOL fresh=self.pending && t-[self.pending[@"time"] doubleValue]<=60 && t>=[self.pending[@"time"] doubleValue];
    BOOL detail=[match[@"kind"] isEqual:@"detail"],catalogue=[match[@"kind"] isEqual:@"catalogue"];
    BOOL paired=fresh && self.pending[@"source"] && ![self.pending[@"source"] isEqual:match[@"id"]];
    if(detail)paired=paired&&record&&[self.pending[@"label"] isEqual:[match[@"record"][@"label_prefix"] stringByAppendingString:record]];
    else paired=paired&&[(match[@"entry_labels"] ?: @[match[@"header"]]) containsObject:self.pending[@"label"] ?: @""];
    if(paired || (!self.seenPages.count && !detail)) {
        if(![self.seenPages containsObject:match[@"id"]]){[self.seenPages addObject:match[@"id"]];self.lastNovelty=t;}
        if(paired) {
            NSDictionary *event=@{@"from":self.pending[@"source"],@"to":match[@"id"],@"elapsed_seconds":@(t-self.start),@"click_elapsed_seconds":@([self.pending[@"time"] doubleValue]-self.start)};
            if(self.transitions.count>=4096){self.expired=YES;return;}[self.transitions addObject:event];self.lastBusiness=t;
            if(catalogue)[self.catalogues addObject:event];
            if(detail){NSString *identity=[NSString stringWithFormat:@"%lu:%@%@",(unsigned long)[match[@"id"] length],match[@"id"],record];if(self.details.count>=1024){self.expired=YES;return;}if(![self.details containsObject:identity]){[self.details addObject:identity];self.lastNovelty=t;}[self.arrivals addObject:@{@"page":match[@"id"],@"record_identity":identity,@"elapsed_seconds":@(t-self.start)}];}
        }
    }
    BOOL settling=fresh && [self.pending[@"source"] isEqual:match[@"id"]] && !detail;
    self.current=match[@"id"];self.pendingOutcome=settling;if(!settling)self.pending=nil;
}
- (void)recordAction:(NSDictionary *)a target:(NSDictionary *)target allowed:(BOOL)allowed executed:(BOOL)executed atTime:(double)t {
    if(!self.configured)return;[self expiredAtTime:t];self.pending=nil;self.pendingOutcome=executed;
    if(self.valid&&!self.expired&&t<self.deadline&&allowed&&executed&&[a[@"act"] isEqual:@"CLICK"]&&text(target[@"label"])&&self.current)self.pending=@{@"source":self.current,@"label":target[@"label"],@"time":@(t)};
}
- (BOOL)finalOutcomePending { return self.pendingOutcome || self.pending!=nil; }
- (BOOL)canDispatchAtTime:(double)t {
    BOOL expired=[self expiredAtTime:t];
    return self.valid && isfinite(t) && t>=self.start && t<self.deadline && !expired;
}
- (void)invalidatePending { self.pending=nil;self.current=nil; }
- (NSDictionary *)qualityAtTime:(double)t finalSnapshotAvailable:(BOOL)available {
    if(!self.configured)return @{@"status":@"not_configured",@"measurement":@"accessibility_context_novelty",@"businessCoverageClaimed":@NO,@"passed":@NO,@"reasons":@[@"business_profile_not_configured"]};
    [self expiredAtTime:t];NSMutableArray *reasons=[NSMutableArray array];
    if(!self.valid)[reasons addObject:@"invalid_business_profile"];
    if(self.maxBusiness>=180)[reasons addObject:@"business_idle_timeout"];
    if(self.maxNovelty>=180)[reasons addObject:@"novelty_idle_timeout"];
    if(self.expired&&self.maxBusiness<180&&self.maxNovelty<180)[reasons addObject:@"invalid_or_bounded_evidence"];
    NSMutableArray *businessIDs=[NSMutableArray array];for(NSDictionary *page in self.pages)if([page[@"kind"] isEqual:@"business"]&&[self.seenPages containsObject:page[@"id"]])[businessIDs addObject:page[@"id"]];
    if(businessIDs.count<[self.profile[@"min_business_pages"] unsignedIntegerValue])[reasons addObject:@"insufficient_business_pages"];
    if(self.details.count<[self.profile[@"min_distinct_details"] unsignedIntegerValue])[reasons addObject:@"insufficient_distinct_details"];
    if(!self.transitions.count)[reasons addObject:@"missing_business_transitions"];
    if([self.profile[@"require_catalogue"] boolValue]&&!self.catalogues.count)[reasons addObject:@"missing_native_catalogue_reentry"];
    if(!available||self.finalOutcomePending)[reasons addObject:@"final_snapshot_pending"];
    return @{@"status":reasons.count?@"failed":@"passed",@"measurement":@"business_profile",@"businessCoverageClaimed":@(self.valid),@"business_pages":@(businessIDs.count),@"business_transitions":@(self.transitions.count),@"verified_detail_arrivals":@(self.arrivals.count),@"distinct_detail_states":@(self.details.count),@"native_catalogue_reentries":@(self.catalogues.count),@"novelty_discoveries":@(self.seenPages.count+self.details.count),@"max_business_idle_seconds":@(self.maxBusiness),@"max_novelty_idle_seconds":@(self.maxNovelty),@"idle_limit_seconds":@180,@"novelty_limit_seconds":@180,@"min_business_pages":self.profile[@"min_business_pages"] ?: @0,@"min_distinct_details":self.profile[@"min_distinct_details"] ?: @0,@"require_catalogue":self.profile[@"require_catalogue"] ?: @NO,@"passed":@(reasons.count==0),@"reasons":reasons,@"finalOutcomePending":@(self.finalOutcomePending),@"business_page_ids":[businessIDs sortedArrayUsingSelector:@selector(compare:)],@"transition_evidence":self.transitions,@"detail_arrival_evidence":self.arrivals,@"catalogue_evidence":self.catalogues,@"elapsed_seconds":@(t-self.start),@"elapsedSeconds":@(t-self.start)};
}
@end

#import "FBExplorationGraph.h"
#import <math.h>

static NSDictionary *opFor(NSString *act, NSArray *bounds) {
    NSMutableArray *pos = [NSMutableArray array];
    for (NSNumber *n in bounds) [pos addObject:@(llround(n.doubleValue))];
    return @{@"act":act, @"pos":pos};
}
// Use the same fixed seed as the native engine without advancing its RNG.
static uint64_t tieOrder(NSString *key) {
    uint64_t hash = 42;
    for (const unsigned char *p=(const unsigned char *)key.UTF8String; *p; ++p)
        hash = (hash ^ *p) * 1099511628211ULL;
    return hash;
}
static double ratio(double a, double b) { return b > 0 ? a/b : 0; }
static void increment(NSMutableDictionary *row, NSString *key) {
    row[key] = @([row[key] unsignedIntegerValue] + 1);
}
@interface FBExplorationGraph ()
@property(nonatomic, copy) NSString *policy, *scene, *region, *expected, *phase, *confirmedEntry;
@property(nonatomic, copy) NSString *stage, *allocation;
@property(nonatomic, copy, readwrite) NSString *selectionReason;
@property(nonatomic, strong) NSMutableDictionary *entries, *edges, *regions, *instances, *visible, *totals;
@property(nonatomic, strong) NSDictionary *pending, *recommendation, *history;
@property(nonatomic, strong) NSMutableSet *scenes, *tabs, *arrivals, *windows;
@property(nonatomic, strong) NSMutableSet *moduleAnchors;
@property(nonatomic, strong) NSMutableSet *knownFamilies;
@property(nonatomic, strong) NSMutableSet *familyTransitions;
@property(nonatomic, strong) NSMutableDictionary *tabFailures, *tabCooldowns;
@property(nonatomic, copy) NSString *headerToken;
@property(nonatomic) NSUInteger sequence, deviations, visits, actions, loops, windowIndex, flatWindows;
@property(nonatomic) double now, started, since, gain, suspendedUntil, retestSeconds;
@property(nonatomic, strong) NSMutableSet *allOperations, *confirmedScenes;
@property(nonatomic) NSUInteger windowActions;
@property(nonatomic) NSUInteger reachableUntried;
@property(nonatomic, copy) NSSet *liveHints;
@property(nonatomic) BOOL pendingRetest;
@property(nonatomic, strong) NSMutableArray *recent;
@property(nonatomic, strong) NSMutableIndexSet *marked;
@end
@implementation FBExplorationGraph
- (instancetype)initWithPolicy:(NSString *)policy history:(NSDictionary *)history {
    if ((self = [super init])) {
        _policy = policy;
        _entries = [NSMutableDictionary dictionary];
        _edges = [NSMutableDictionary dictionary];
        _regions = [NSMutableDictionary dictionary];
        _instances = [NSMutableDictionary dictionary];
        _scenes = [NSMutableSet set];
        _arrivals = [NSMutableSet set];
        _tabs = [NSMutableSet set];
        _moduleAnchors = [NSMutableSet set];
        _knownFamilies = [NSMutableSet set];
        _familyTransitions = [NSMutableSet set];
        _tabFailures = [NSMutableDictionary dictionary];
        _tabCooldowns = [NSMutableDictionary dictionary];
        _totals = [NSMutableDictionary dictionary];
        _windows = [NSMutableSet set];
        _confirmedScenes = [NSMutableSet set];
        _history = history ?: @{};
        _phase = @"explore";
        _stage = @"initial";
        _allocation = @"breadth";
        _recent = [NSMutableArray array];
        _marked = [NSMutableIndexSet indexSet];
    }
    return self;
}
- (void)updateRetestHints:(NSArray *)entries {
    if (![entries isKindOfClass:NSArray.class] || entries.count > 96) return;
    NSMutableSet *accepted = [NSMutableSet set];
    for (id key in entries) {
        if (![key isKindOfClass:NSString.class]) continue;
        NSDictionary *e = self.entries[key];
        if ([e[@"safe"] boolValue] && [e[@"arrivals"] integerValue]) [accepted addObject:key];
    }
    self.liveHints = accepted;
}
- (void)invalidate {
    if (self.pending) increment(self.totals, @"unknown");
    self.pending = nil;
    [self.recent removeAllObjects];
    self.expected = nil;
    self.recommendation = nil;
}
- (void)resetContextAt:(double)time {
    [self invalidate];
    [self settleRegionAt:time loop:NO];
    self.region = nil;
    self.scene = nil;
    self.headerToken = nil;
    self.visible = nil;
    self.allOperations = nil;
    self.since = time;
}
- (void)settleRegionAt:(double)time loop:(BOOL)loop {
    if (!self.region) return;
    NSMutableDictionary *stats = self.regions[self.region];
    if (loop) increment(self.totals, @"cycleExits");
    if (!self.actions && !self.gain) return;
    double seconds = MAX(time - self.since, 0.001);
    double reward = MIN(1, self.gain / seconds);
    stats[@"reward"] = @([stats[@"reward"] doubleValue] + reward);
    stats[@"loopRate"] = @(MIN(1, ratio(self.loops,self.actions)));
    increment(stats, @"visits");
    self.visits++;
    self.gain = self.actions = self.loops = 0;
    [self.recent removeAllObjects];
    [self.marked removeAllIndexes];
    self.since = time;
}
- (void)miss:(NSMutableDictionary *)entry reason:(NSString *)reason {
    increment(entry, @"failures");
    entry[@"failure"] = reason;
    increment(entry, @"consecutive");
    NSString *tab = entry[@"tab"];
    if (tab && ![self.arrivals containsObject:tab]) {
        increment(self.tabFailures,tab);
        if ([self.tabFailures[tab] unsignedIntegerValue]>=2) {
            self.tabCooldowns[tab]=@(self.now+45);
            self.tabFailures[tab]=@0;
        }
    }
    if ([entry[@"consecutive"] integerValue] >= 2) {
        entry[@"until"] = @(self.now + 45);
        entry[@"consecutive"] = @0;
    }
    if (self.expected && ++self.deviations >= 3) {
        self.suspendedUntil = self.now + 45;
        self.deviations = 0;
        increment(self.totals, @"fallbacks");
    }
    self.expected = nil;
}
- (void)settlePending:(NSString *)tab stable:(BOOL)stable newEntries:(NSUInteger)added {
    if (!self.pending) return;
    NSDictionary *pending = self.pending;
    if (self.pendingRetest) {
        self.retestSeconds += MAX(0,self.now-[pending[@"time"] doubleValue]);
        increment(self.totals, @"retestAttempts");
    }
    self.pending = nil;
    NSString *key = pending[@"entry"];
    NSMutableDictionary *entry = self.entries[key];
    if (!stable || !entry || self.sequence != [pending[@"sequence"] unsignedIntegerValue]+1) {
        increment(self.totals, @"unknown");
        self.expected = nil;
        return;
    }
    BOOL scroll = [entry[@"act"] hasPrefix:@"SCROLL_"];
    BOOL arrived = entry[@"tab"] ? [entry[@"tab"] isEqual:tab] :
        (scroll ? added > 0 : ![entry[@"source"] isEqual:self.scene]);
    if (!arrived) {
        [self miss:entry reason:@"unconfirmed"];
        increment(self.totals, @"unconfirmed");
        return;
    }
    if (self.expected && ![self.expected isEqual:self.scene]) {
        [self miss:entry reason:@"deviation"];
        increment(self.totals, @"deviations");
    } else {
        entry[@"consecutive"] = @0;
        if (self.expected) self.deviations = 0;
    }
    self.expected = nil;
    increment(entry, @"arrivals");
    if ([entry[@"source"] isEqual:self.scene]) {
        // A scroll may expose a previously hidden action without changing the
        // semantic scene. Count discovery independently of navigation coverage.
        increment(self.totals, @"sameSceneDiscovery");
        return;
    }
    self.confirmedEntry = key;
    if (!tab && [entry[@"root"] boolValue] && !entry[@"tab"] &&
        [entry[@"act"] isEqual:@"CLICK"] && self.headerToken.length &&
        ![entry[@"sourceHeader"] isEqual:self.headerToken] && self.moduleAnchors.count < 1024) {
        [self.moduleAnchors addObject:[NSString stringWithFormat:@"%@/%@",entry[@"area"],self.headerToken]];
    }
    NSString *edgeID = [key stringByAppendingFormat:@">%@",self.scene];
    NSMutableDictionary *edge = self.edges[edgeID];
    if (!edge) {
        if (self.edges.count >= 4096) {
            NSString *victim = nil;
            double worst = INFINITY;
            for (NSString *eid in self.edges) {
                NSDictionary *old = self.edges[eid];
                if ([old[@"target"] isEqual:self.scene] || [old[@"entry"] isEqual:key]) continue;
                double priority = [old[@"last"] doubleValue] + 60 * [old[@"success"] doubleValue];
                if (priority < worst) { worst = priority; victim = eid; }
            }
            if (!victim) return;
            [self.edges removeObjectForKey:victim];
        }
        edge = [@{@"entry":key, @"source":entry[@"source"], @"target":self.scene} mutableCopy];
        self.edges[edgeID] = edge;
        NSString *familyTransition = [entry[@"family"] stringByAppendingFormat:@">%@",self.scene];
        if (self.familyTransitions.count < 4096 && ![self.familyTransitions containsObject:familyTransition]) {
            [self.familyTransitions addObject:familyTransition];
            self.gain += 2;
            [self.windows addObject:@"edge"];
        }
    }
    increment(edge, @"success");
    edge[@"seconds"] = @([edge[@"seconds"] doubleValue] + MAX(.01,self.now-[pending[@"time"] doubleValue]));
    edge[@"last"] = @(self.now);
    increment(self.totals, @"confirmed");
    if (self.pendingRetest) increment(self.totals, @"retestConfirmed");
}
- (void)updateWindow {
    if (![self.policy isEqual:@"adaptive"]) return;
    NSUInteger window = (NSUInteger)((self.now-self.started)/300);
    if (window != self.windowIndex) {
        self.flatWindows = window == self.windowIndex+1 && !self.windows.count && self.windowActions && self.reachableUntried < 5 ?
            self.flatWindows + 1 : 0;
        self.windowIndex = window;
        self.windowActions = 0;
        self.retestSeconds = 0;
        [self.windows removeAllObjects];
    }
    self.phase = self.flatWindows >= 3 ? @"pressure" : @"explore";
}
- (void)updateAllocation {
    if (![self.policy isEqual:@"adaptive"]) return;
    double breadth, depth;
    if (self.flatWindows >= 6) { self.stage=@"long_stable"; breadth=.10; depth=.20; }
    else if (self.flatWindows >= 3) { self.stage=@"saturated"; breadth=.15; depth=.35; }
    else if (self.windowIndex) { self.stage=@"growth"; breadth=.40; depth=.45; }
    else { self.stage=@"initial"; breadth=.70; depth=.25; }
    double position = fmod(MAX(0,self.now-self.started),300)/300;
    self.allocation = position < breadth ? @"breadth" : position < breadth+depth ? @"depth" : @"pressure";
}
- (NSDictionary *)observe:(NSDictionary *)page blocked:(NSArray *)blocked time:(double)now {
    self.now = now;
    if (!self.sequence) self.started = self.since = now;
    self.sequence++;
    [self updateWindow];
    NSString *tab = nil;
    NSUInteger selectedCount=0;
    for (NSDictionary *c in page[@"candidates"]) {
        if (!c[@"navigationTabID"]) continue;
        [self.tabs addObject:c[@"entryToken"]];
        if ([c[@"navigationSelected"] boolValue]) { ++selectedCount; tab = c[@"entryToken"]; }
    }
    if (selectedCount>1) { tab=nil; [self invalidate]; }
    NSString *area = tab ?: self.region ?: page[@"structureToken"];
    if (![self.region isEqual:area]) {
        [self settleRegionAt:now loop:NO];
        self.region = area;
        if (!self.regions[area]) { self.regions[area] = [NSMutableDictionary dictionary]; self.gain += 8; }
    }
    if (tab) { [self.arrivals addObject:tab]; [self.tabFailures removeObjectForKey:tab]; [self.tabCooldowns removeObjectForKey:tab]; }
    self.headerToken = page[@"headerToken"] ?: @"";
    self.scene = [area stringByAppendingFormat:@"/%@",page[@"structureToken"]];
    if (![self.scenes containsObject:self.scene] && self.scenes.count < 1024) {
        [self.scenes addObject:self.scene];
        self.instances[self.scene] = [NSMutableSet set];
        [self.windows addObject:@"scene"];
        self.gain += 4;
    }
    NSMutableSet *seen = self.instances[self.scene];
    if (seen && seen.count < 4 && ![seen containsObject:page[@"instanceToken"]]) {
        [seen addObject:page[@"instanceToken"]];
        self.gain += .25;
    }
    self.visible = [NSMutableDictionary dictionary];
    self.allOperations = [NSMutableSet set];
    NSSet *blockedOperations = [NSSet setWithArray:blocked ?: @[]];
    NSUInteger added = 0, addedFamilies = 0, clipped = 0;
    for (NSDictionary *c in page[@"candidates"]) {
        BOOL cropped = ![c[@"originalBounds"] isEqual:c[@"bounds"]];
        if (cropped) ++clipped;
        if ([c[@"clickable"] boolValue]) [self.allOperations addObject:opFor(@"CLICK",c[@"bounds"])];
        NSMutableArray *acts = [NSMutableArray array];
        if ([c[@"clickable"] boolValue] && ![c[@"navigationSelected"] boolValue]) [acts addObject:@"CLICK"];
        if ([c[@"scrollable"] boolValue]) [acts addObjectsFromArray:c[@"scrollDirections"]];
        for (NSString *act in acts) {
            NSDictionary *op = opFor(act,c[@"bounds"]);
            [self.allOperations addObject:op];
            if (cropped) continue;
            NSString *key = [NSString stringWithFormat:@"%@/%@/%@",self.scene, act,c[@"entryToken"]];
            NSMutableDictionary *entry = self.entries[key];
            if (!entry) {
                if (self.entries.count >= 8192 || !seen) continue;
                entry = [@{@"source":self.scene, @"area":area, @"act":act, @"first":@(now),
                           @"safe":@(c[@"navigationTabID"] != nil || [act hasPrefix:@"SCROLL_"])} mutableCopy];
                if (c[@"navigationTabID"]) entry[@"tab"] = c[@"entryToken"];
                NSString *recordFamily = [act isEqual:@"CLICK"] ? c[@"recordFamilyToken"] : nil;
                entry[@"family"] = entry[@"tab"] ? [@"tab/" stringByAppendingString:entry[@"tab"]] :
                    recordFamily.length ? [NSString stringWithFormat:@"%@/CLICK/record:%@",self.scene,recordFamily] : key;
                entry[@"recordFamily"] = @(recordFamily.length > 0);
                self.entries[key] = entry;
                if (![blockedOperations containsObject:op]) ++added;
            }
            entry[@"last"] = @(now);
            entry[@"root"] = @(tab != nil);
            entry[@"sourceHeader"] = self.headerToken;
            entry[@"blocked"] = @([blockedOperations containsObject:op]);
            if (![entry[@"blocked"] boolValue] && ![self.knownFamilies containsObject:entry[@"family"]]) {
                [self.knownFamilies addObject:entry[@"family"]];
                ++addedFamilies;
            }
            self.visible[key] = op;
        }
    }
    if (addedFamilies) {
        [self.windows addObject:@"entry"];
        self.flatWindows = 0;
        self.phase = @"explore";
    }
    [self updateAllocation];
    BOOL stable = tab || ([page[@"candidates"] count] && ([page[@"activityKey"] containsString:@"/header/"] ||
                   [self.confirmedScenes containsObject:self.scene]));
    if (seen && [page[@"candidates"] count]) [self.confirmedScenes addObject:self.scene];
    self.confirmedEntry = nil;
    [self settlePending:tab stable:stable newEntries:[page[@"localScrollUnchanged"] boolValue] ? 0 : added];
    self.recommendation = [self plan];
    return @{@"kind":@"frontier", @"observation":@(self.sequence), @"scene":self.scene, @"region":self.region,
             @"instance":page[@"instanceToken"], @"confirmedEntry":self.confirmedEntry ?: @"", @"added":@(added), @"addedFamilies":@(addedFamilies), @"clipped":@(clipped),
             @"phase":self.phase, @"stage":self.stage, @"allocation":self.allocation, @"window":@(self.windowIndex), @"retestSeconds":@(self.retestSeconds), @"plan":self.recommendation ?: @{}, @"entries":self.visible.allKeys,
             @"discoveredTabs":@(self.tabs.count), @"reachedTabs":@(self.arrivals.count)};
}
- (void)record:(NSDictionary *)action executed:(BOOL)executed reason:(NSString *)reason time:(double)time planned:(BOOL)planned {
    if (self.pending) [self invalidate];
    if ([@[@"ACTIVATE",@"START",@"RESTART"] containsObject:action[@"act"] ?: @""]) {
        if (executed) [self resetContextAt:time];
        return;
    }
    self.now = time;
    if (executed) {
        self.actions++;
        self.windowActions++;
        [self.recent addObject:self.scene];
        if (self.recent.count > 12) [self.recent removeObjectAtIndex:0];
        NSUInteger n = self.recent.count;
        for (NSUInteger period = 1; period <= 4; ++period) {
            NSUInteger length = MAX(6, period*3);
            if (n < length) continue;
            BOOL match = YES;
            for (NSUInteger i=n-length+period; i<n; ++i)
                if (![self.recent[i] isEqual:self.recent[i-period]]) { match = NO; break; }
            if (match) {
                [self.marked addIndexesInRange:NSMakeRange(self.actions-length,length)];
                self.loops = self.marked.count;
                break;
            }
        }
    }
    self.pendingRetest = planned && [self.recommendation[@"retest"] boolValue];
    NSString *key = nil;
    for (NSString *candidate in self.visible) {
        if (![self.visible[candidate][@"act"] isEqual:action[@"act"]] ||
            ![self.visible[candidate][@"pos"] isEqual:action[@"pos"]]) continue;
        if (key) { increment(self.totals, @"ambiguous"); return; }
        key = candidate;
    }
    if (!key) return;
    NSMutableDictionary *entry = self.entries[key];
    increment(entry, @"attempts");
    self.expected = planned ? self.recommendation[@"expected"] : nil;
    if (!executed) {
        [self miss:entry reason:reason];
        increment(self.totals, @"rejected");
        return;
    }
    increment(entry, @"dispatched");
    self.pending = @{@"entry":key, @"sequence":@(self.sequence), @"time":@(time)};
}
- (BOOL)available:(NSDictionary *)entry {
    return entry && ![entry[@"blocked"] boolValue] && [entry[@"until"] doubleValue] <= self.now &&
        (!entry[@"tab"] || [self.tabCooldowns[entry[@"tab"]] doubleValue] <= self.now);
}
- (NSDictionary *)plan {
    if (self.now < self.suspendedUntil) return nil;
    NSMutableDictionary *outgoing = [NSMutableDictionary dictionary];
    for (NSString *eid in [self.edges.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *edge = self.edges[eid], *entry = self.entries[edge[@"entry"]];
        if (![entry[@"safe"] boolValue] || ![self available:entry]) continue;
        NSString *source = edge[@"source"];
        if (!outgoing[source]) outgoing[source] = [NSMutableArray array];
        [outgoing[source] addObject:edge];
    }
    NSMutableDictionary *cost = [@{self.scene:@0} mutableCopy], *paths = [NSMutableDictionary dictionary];
    NSMutableDictionary *confidence = [@{self.scene:@1} mutableCopy];
    NSMutableSet *open = [NSMutableSet setWithObject:self.scene];
    while (open.count) {
        NSString *node = nil;
        for (NSString *key in open) {
            if (!node || [cost[key] compare:cost[node]] == NSOrderedAscending ||
                ([cost[key] isEqual:cost[node]] && [key compare:node] == NSOrderedAscending)) node = key;
        }
        [open removeObject:node];
        for (NSDictionary *edge in outgoing[node]) {
            NSString *key = edge[@"entry"], *target = edge[@"target"];
            if ([node isEqual:self.scene] && !self.visible[key]) continue;
            double successes = [edge[@"success"] doubleValue];
            double probability = (successes + 1) / ([self.entries[key][@"attempts"] doubleValue]+2);
            double seconds = [edge[@"seconds"] doubleValue] / successes / probability;
            double next = [cost[node] doubleValue] + seconds + MAX(0,self.now-[edge[@"last"] doubleValue]-300)/60;
            if (cost[target] && [cost[target] doubleValue] <= next) continue;
            cost[target] = @(next);
            confidence[target] = @([confidence[node] doubleValue]*probability);
            paths[target] = [(paths[node] ?: @[]) arrayByAddingObject:@{@"entry":key,@"target":target}];
            [open addObject:target];
        }
    }
    NSMutableDictionary *areas = [NSMutableDictionary dictionary];
    // Aggregate evidence across exact operations in the same inferred family.
    // This table only affects coverage and target priority; UTG edges stay exact.
    NSMutableDictionary *familyState = [NSMutableDictionary dictionary];
    for (NSDictionary *entry in self.entries.allValues) {
        NSString *family = entry[@"family"];
        NSUInteger flags = [familyState[family] unsignedIntegerValue];
        if ([entry[@"attempts"] unsignedIntegerValue]) flags |= 1;
        if ([entry[@"arrivals"] unsignedIntegerValue] || (entry[@"tab"] && [self.arrivals containsObject:entry[@"tab"]])) flags |= 2;
        familyState[family] = @(flags);
    }
    BOOL adaptive = [self.policy isEqual:@"adaptive"];
    BOOL pressure = adaptive && [self.allocation isEqual:@"pressure"];
    self.reachableUntried = 0;
    BOOL retest = pressure && [self.phase isEqual:@"pressure"] && self.retestSeconds < 60 &&
                  fmod(self.now-self.started,300) >= 30;
    for (NSString *key in [self.entries.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *entry = self.entries[key];
        NSString *source = entry[@"source"], *area = entry[@"tab"] ?: entry[@"area"];
        if (!cost[source] || ![self available:entry] || ([source isEqual:self.scene] && !self.visible[key])) continue;
        NSMutableDictionary *group = areas[area];
        if (!group) areas[area] = group = [NSMutableDictionary dictionary];
        NSString *family = entry[@"family"];
        NSUInteger flags = [familyState[family] unsignedIntegerValue];
        BOOL novel = !(flags & 2);
        NSMutableSet *groupFamilies = group[@"families"];
        if (!groupFamilies) group[@"families"] = groupFamilies = [NSMutableSet set];
        if (![groupFamilies containsObject:family]) {
            [groupFamilies addObject:family];
            increment(group, @"total");
            if (novel) increment(group, @"unreached");
            if (!(flags & 1)) { increment(group, @"untried"); self.reachableUntried++; }
        }
        BOOL anomaly = retest && ([self.liveHints containsObject:key] || [self.history[@"retest"] containsObject:key]) &&
            [entry[@"arrivals"] integerValue] > 0;
        if (pressure ? novel : !novel) continue;
        if (![entry[@"safe"] boolValue] && [self.scene isEqual:source]) continue;
        double historic = [self.history[@"verified"] containsObject:key] && entry[@"arrivals"] ? .1 : 0;
        BOOL newTab = entry[@"tab"] && ![self.arrivals containsObject:entry[@"tab"]];
        double priority = historic + (anomaly ? 1000 : 0) + (novel ? 20 : 0) + (newTab ? 20 : 0) -
            [cost[source] doubleValue] - [entry[@"attempts"] doubleValue];
        if (adaptive) {
            double attempted=[entry[@"attempts"] doubleValue];
            double execution=([entry[@"dispatched"] doubleValue]+1)/(attempted+2);
            double arrival=([entry[@"arrivals"] doubleValue]+1)/([entry[@"dispatched"] doubleValue]+2);
            priority += 4*(execution-.5) + 2*(arrival-.5);
        }
        if (!group[@"target"] || priority > [group[@"priority"] doubleValue]) {
            group[@"priority"] = @(priority);
            group[@"target"] = key;
            group[@"anomaly"] = @(anomaly);
            group[@"newTab"] = @(newTab);
        }
    }
    NSDictionary *best = nil;
    for (NSString *area in [areas.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *g = areas[area], *stats = self.regions[area];
        NSString *target = g[@"target"];
        if (!target) continue;
        NSString *source = self.entries[target][@"source"];
        double n = [stats[@"visits"] doubleValue], q = ratio([stats[@"reward"] doubleValue],n);
        double u = ratio([g[@"unreached"] doubleValue],[g[@"total"] doubleValue]);
        double l = [stats[@"loopRate"] doubleValue], c = MIN(1,[cost[source] doubleValue]/45);
        double bonus = .4 * sqrt(log(1+self.visits)/(1+n));
        double score = q + bonus + .6*u - .5*l - .3*c;
        double tabNoveltyBonus = [g[@"newTab"] boolValue] ? .5 : 0;
        double rank = score + tabNoveltyBonus;
        if ([g[@"anomaly"] boolValue]) rank += 1000;
        if (best && ([best[@"rank"] doubleValue] > rank ||
                     ([best[@"rank"] doubleValue] == rank && tieOrder(best[@"target"]) <= tieOrder(target)))) continue;
        NSArray *route = paths[source] ?: @[];
        NSDictionary *first = route.firstObject;
        NSMutableDictionary *plan = [@{@"target":target, @"path":route, @"step":first[@"entry"] ?: target,
            @"confidence":confidence[source], @"seconds":cost[source], @"rank":@(rank), @"score":@(score),
            @"Q":@(q), @"bonus":@(bonus), @"U":@(u), @"L":@(l), @"C":@(c), @"retest":g[@"anomaly"],
            @"reachableFamilies":g[@"total"] ?: @0, @"unreachedFamilies":g[@"unreached"] ?: @0,
            @"targetArea":area, @"tabNoveltyBonus":@(tabNoveltyBonus)} mutableCopy];
        if (first) plan[@"expected"] = first[@"target"];
        best = plan;
    }
    return best;
}
- (NSArray *)maskForPlanWithAllowedExclusions:(NSArray *)excluded {
    self.selectionReason = @"passive";
    if (![self.policy isEqual:@"frontier"] && ![self.policy isEqual:@"adaptive"]) return nil;
    self.selectionReason = @"reuse_depth";
    if ([self.policy isEqual:@"adaptive"] && [self.allocation isEqual:@"depth"]) return nil;
    NSString *key = self.recommendation[@"step"];
    self.selectionReason = @"missing_or_unsafe_step";
    if (!key || ![self.entries[key][@"safe"] boolValue]) return nil;
    NSDictionary *step = self.entries[key];
    BOOL direct = !self.recommendation[@"expected"] && ![self.recommendation[@"retest"] boolValue];
    if (direct && [step[@"act"] hasPrefix:@"SCROLL_"]) {
        // A new viewport is only a discovery opportunity. Do not replace local
        // Reuse selection when there are still untried, allowed click operations.
        self.selectionReason = @"repeat_scroll";
        if ([step[@"attempts"] unsignedIntegerValue]) return nil;
        self.selectionReason = @"reuse_untried_local";
        for (NSString *visibleKey in self.visible) {
            NSDictionary *candidate = self.entries[visibleKey];
            if ([candidate[@"act"] isEqual:@"CLICK"] && !candidate[@"tab"] &&
                ![candidate[@"attempts"] unsignedIntegerValue] && [self available:candidate] &&
                ![excluded containsObject:self.visible[visibleKey]]) return nil;
        }
    }
    self.selectionReason = @"already_reached_tab";
    if (direct && step[@"tab"] && [self.arrivals containsObject:step[@"tab"]]) return nil;
    self.selectionReason = @"retest_budget";
    if ([self.recommendation[@"retest"] boolValue] &&
        self.retestSeconds + MAX(1,[self.recommendation[@"seconds"] doubleValue]) > 60) return nil;
    NSDictionary *target = self.visible[key];
    self.selectionReason = @"blocked_or_missing_target";
    if (!target || [excluded containsObject:target]) return nil;
    NSMutableOrderedSet *mask = [NSMutableOrderedSet orderedSetWithArray:excluded];
    for (NSDictionary *op in self.allOperations)
        if (![op isEqual:target]) [mask addObject:op];
    [mask addObject:@{@"act":@"BACK"}];
    self.selectionReason = @"applied";
    return mask.array;
}
- (NSDictionary *)summary {
    NSUInteger discovered = 0, reached = 0, untried = 0, rejected = 0, unresolved = 0;
    NSMutableSet *families = [NSMutableSet set], *reachedFamilies = [NSMutableSet set], *recordFamilies = [NSMutableSet set];
    NSUInteger recordOperations = 0;
    for (NSDictionary *e in self.entries.allValues) {
        if ([e[@"blocked"] boolValue] && !e[@"attempts"]) continue;
        [families addObject:e[@"family"]];
        if (e[@"arrivals"] || (e[@"tab"] && [self.arrivals containsObject:e[@"tab"]])) [reachedFamilies addObject:e[@"family"]];
        if ([e[@"recordFamily"] boolValue]) { [recordFamilies addObject:e[@"family"]]; ++recordOperations; }
        ++discovered;
        if (e[@"arrivals"]) ++reached;
        else if (!e[@"attempts"]) ++untried;
        else if (!e[@"dispatched"]) ++rejected;
        else ++unresolved;
    }
    return @{@"scenes":@(self.scenes.count), @"edges":@(self.edges.count), @"entries":@(discovered),
             @"reached":@(reached), @"untried":@(untried), @"onlyRejected":@(rejected),
             @"unconfirmed":@(unresolved), @"outcomes":self.totals, @"phase":self.phase,
             @"tabs":@(self.tabs.count), @"reachedTabs":@(self.arrivals.count), @"moduleAnchors":@(self.moduleAnchors.count),
             @"entryFamilies":@(families.count), @"reachedFamilies":@(reachedFamilies.count),
             @"recordFamilies":@(recordFamilies.count), @"recordOperations":@(recordOperations)};
}
- (NSDictionary *)memory {
    NSMutableSet *verified = [NSMutableSet set];
    for (NSDictionary *edge in self.edges.allValues)
        if ([self.entries[edge[@"entry"]][@"safe"] boolValue]) [verified addObject:edge[@"entry"]];
    return @{@"scenes":self.scenes.allObjects, @"verified":verified.allObjects, @"statistics":self.regions};
}
@end

#import "FBExplorationGuard.h"
#import <math.h>
static NSString *s(id value) { return [value isKindOfClass:NSString.class] ? value : @""; }
static NSString *digest(NSString *value) {
    uint64_t h = 14695981039346656037ULL;
    NSData *d = [value dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *b = d.bytes;
    for (NSUInteger i = 0; i < d.length; i++) {
        h ^= b[i];
        h *= 1099511628211ULL;
    }
    return [NSString stringWithFormat:@"%016llx", (unsigned long long)h];
}
static void field(NSMutableString *out, NSString *value) {
    [out appendFormat:@"%lu:%@;", (unsigned long)value.length, value];
}
static void appendTree(id node, NSMutableString *out) {
    if (![node isKindOfClass:NSDictionary.class])
        return;
    [out appendString:@"("];
    NSString *kind = s(node[@"kind"]);
    field(out, kind);
    if (node[@"inputVisible"]) field(out, [node[@"inputVisible"] boolValue] ? @"input-visible" : @"input-hidden");
    field(out, s(node[@"identifier"]));
    BOOL editable = [@[ @"textField", @"secureTextField", @"textView" ] containsObject:kind];
    NSString *label = editable ? @"" : s(node[@"label"]);
    static NSRegularExpression *dynamic, *clock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dynamic = [NSRegularExpression regularExpressionWithPattern:@"^[\\s\\p{N}:.,%+\\-/]+$"
                                                            options:0
                                                              error:nil];
        clock = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\p{N}{1,2}:\\p{N}{2}(:\\p{N}{2})?\\s*$" options:0 error:nil];
    });
    BOOL nativeAction=[@[@"button",@"cell",@"link",@"switch"] containsObject:kind];
    BOOL clockLabel=label.length && [clock firstMatchInString:label options:0 range:NSMakeRange(0,label.length)];
    if (label.length && (!nativeAction || clockLabel) &&
        [dynamic firstMatchInString:label options:0 range:NSMakeRange(0, label.length)])
        label = @"#dynamic-number";
    field(out, label);
    field(out, [node[@"selected"] boolValue] ? @"selected" : @"unselected");
    field(out, !node[@"enabled"] || [node[@"enabled"] boolValue] ? @"enabled" : @"disabled");
    id frame = node[@"frame"];
    if ([frame isKindOfClass:NSArray.class] && [frame count] == 4) {
        for (id n in frame) {
            double v = [n isKindOfClass:NSNumber.class] ? [n doubleValue] : NAN;
            field(out, isfinite(v) ? [NSString stringWithFormat:@"%.0f", round(v / 2.0)] : @"invalid");
        }
    }
    id children = node[@"children"];
    if ([children isKindOfClass:NSArray.class])
        for (id child in children)
            appendTree(child, out);
    [out appendString:@")"];
}
static NSDictionary *operation(NSDictionary *a) {
    if (![a isKindOfClass:NSDictionary.class])
        return nil;
    NSString *act = s(a[@"act"]);
    if ([act isEqual:@"BACK"])
        return @{@"act" : act};
    if (![@[
            @"CLICK", @"LONG_CLICK", @"SCROLL_TOP_DOWN", @"SCROLL_BOTTOM_UP", @"SCROLL_LEFT_RIGHT",
            @"SCROLL_RIGHT_LEFT", @"SCROLL_BOTTOM_UP_N"
        ] containsObject:act])
        return nil;
    id pos = a[@"pos"];
    if (![pos isKindOfClass:NSArray.class] || [pos count] != 4)
        return nil;
    NSMutableArray *p = [NSMutableArray array];
    for (id n in pos) {
        if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue]))
            return nil;
        [p addObject:@([[NSString stringWithFormat:@"%.0f", [n doubleValue]] longLongValue])];
    }
    if ([p[0] doubleValue] < 0 || [p[1] doubleValue] < 0 || [p[2] doubleValue] <= [p[0] doubleValue] ||
        [p[3] doubleValue] <= [p[1] doubleValue])
        return nil;
    return @{@"act" : act, @"pos" : p};
}
static NSString *operationKey(NSDictionary *a) {
    return [NSString stringWithFormat:@"%@|%@", a[@"act"], a[@"pos"] ?: @[]];
}
@interface FBExplorationGuard ()
@property(nonatomic, copy, readwrite) NSString *fingerprint;
@property(nonatomic, readwrite) NSUInteger noEffectCount, progressCount, observedActionCount, blockedCount, stalledRejectionCount;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary *> *blocked;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *noEffects, *transitions;
@property(nonatomic, strong) NSMutableSet<NSString *> *permanentBlocks, *effectiveRoutes;
@property(nonatomic, strong) NSMutableSet<NSString *> *seenFingerprints;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *transientRejections;
@property(nonatomic) NSUInteger discoveriesSincePass;
@property(nonatomic, strong) NSDictionary *pending, *scrollContinuation;
@property(nonatomic, copy) NSString *activity;
@property(nonatomic, copy) NSString *regionTab, *regionDecision, *regionScene, *rootEntry, *coolingEntry;
@property(nonatomic) NSTimeInterval regionStart, lastNovelty, cooldownUntil, observationTime;
@property(nonatomic, readwrite) NSUInteger exitAttempts, cooldownHits;
@property(nonatomic, copy) NSString *navigationOutcome, *pendingTab, *forkPage;
@property(nonatomic) BOOL protectingArrival;
@property(nonatomic, strong) NSMutableDictionary *branchCooldowns;
@property(nonatomic) NSTimeInterval exitStarted;
@property(nonatomic) NSTimeInterval recentActionSeconds;
@property(nonatomic, copy) NSString *currentEscapeGesture;
@property(nonatomic) BOOL exitLayerAdvanced;
@property(nonatomic) NSTimeInterval nextExitRetry;
@property(nonatomic) NSTimeInterval lastKeyboardExitAt;
@property(nonatomic,copy) NSString *lastKeyboardExitScene;
@property(nonatomic, strong) NSMutableSet *exitSources;
@property(nonatomic) BOOL leavingRegion, rootVisible, actionExecuted;
@property(nonatomic) NSUInteger regionalNoEffectStreak, deferredRetryCount;
@property(nonatomic) NSUInteger regionalExitFailures;
@property(nonatomic, strong) NSMutableSet *regionScenes;
@property(nonatomic, strong) NSMutableArray *sceneHistory;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *parentRoutes;
@property(nonatomic, strong) NSMutableSet<NSString *> *recoveryTransitions;
@property(nonatomic) NSUInteger recoveryFailures, novelArrivalsAfterRecovery;
@property(nonatomic) NSTimeInterval lastRecoveryAt, lastRouteAt;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *routeTimes;
@property(nonatomic, strong) NSMutableArray<NSString *> *routeScenes;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray *> *deferredEntries;
@property(nonatomic, copy) NSString *currentPageKey;
@property(nonatomic) BOOL selectingExhaustedExit;
@property(nonatomic, strong) NSDictionary *awaitingParent;
@property(nonatomic) NSArray *currentCandidates;
@property(nonatomic) NSMutableSet *coveredLocations;
@property(nonatomic,copy) NSString *coveredRole;
@property(nonatomic, strong) NSDictionary *candidateBoundsIndex;
@property(nonatomic) NSMutableDictionary *semanticAttempts, *semanticNoEffects;
@property(nonatomic, copy) NSString *exhaustionFingerprint;
@property(nonatomic) NSTimeInterval exhaustionStarted;
@property(nonatomic) NSUInteger exhaustionChecks;
@property(nonatomic, copy) NSString *selectedNavigationTab;
@property(nonatomic) NSUInteger navigationActions;
@property(nonatomic, strong) NSMutableSet<NSString *> *visitedNavigationTabs;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *navigationAttempts;
@end
@implementation FBExplorationGuard
- (instancetype)init {
    if ((self = [super init])) {
        _fingerprint = @"";
        _branchCooldowns = [NSMutableDictionary dictionary];
        _parentRoutes = [NSMutableArray array];
        _deferredEntries = [NSMutableDictionary dictionary];
        _visitedNavigationTabs = [NSMutableSet set];
        _navigationAttempts = [NSMutableDictionary dictionary];
        _blocked = [NSMutableDictionary dictionary];
        _noEffects = [NSMutableDictionary dictionary];
        _transitions = [NSMutableDictionary dictionary];
        _permanentBlocks = [NSMutableSet set];
        _effectiveRoutes = [NSMutableSet set];
        _semanticAttempts=[NSMutableDictionary dictionary];
        _semanticNoEffects=[NSMutableDictionary dictionary];
        _seenFingerprints = [NSMutableSet set];
        _transientRejections = [NSMutableDictionary dictionary];
    }
    return self;
}
- (NSString *)keyFor:(NSDictionary *)a fingerprint:(NSString *)fp {
    return [NSString stringWithFormat:@"%@|%@", fp, operationKey(a)];
}
- (void)block:(NSDictionary *)a fingerprint:(NSString *)fp {
    NSMutableDictionary *page = self.blocked[fp];
    if (!page) {
        page = [NSMutableDictionary dictionary];
        self.blocked[fp] = page;
    }
    NSString *key = operationKey(a);
    if (!page[key]) {
        page[key] = a;
        self.blockedCount++;
    }
}
- (NSDictionary *)observeSnapshot:(NSDictionary *)normalized {
    NSMutableString *tree = [NSMutableString string];
    appendTree(normalized, tree);
    NSString *fingerprint=digest(tree);
    if (![fingerprint isEqual:self.fingerprint]) self.coveredLocations=nil;
    self.fingerprint = fingerprint;
    if (![self.seenFingerprints containsObject:self.fingerprint]) {
        [self.seenFingerprints addObject:self.fingerprint];
        self.discoveriesSincePass++;
    }
    NSDictionary *pending = self.pending;
    self.pending = nil;
    if (!pending)
        return nil;
    ++self.observedActionCount;
    NSDictionary *a = pending[@"action"];
    NSString *before = pending[@"before"], *pair = [self keyFor:a fingerprint:before];
    BOOL observedChange = ![before isEqual:self.fingerprint];
    if ([normalized[@"localScrollUnchanged"] boolValue] && [a[@"act"] hasPrefix:@"SCROLL_"])
        observedChange = NO;
    NSString *exitOutcome = normalized[@"exitOutcome"];
    BOOL changed = exitOutcome ? [exitOutcome isEqual:@"confirmed"] : observedChange;
    BOOL intermediate = [exitOutcome isEqual:@"intermediate_layer"];
    NSString *semantic=pending[@"semantic"];
    if(semantic.length && !intermediate){
        if(changed)[self.semanticNoEffects removeObjectForKey:semantic];
        else self.semanticNoEffects[semantic]=@([self.semanticNoEffects[semantic] unsignedIntegerValue]+1);
    }
    BOOL block = NO;
    if (intermediate) {
        self.regionalNoEffectStreak = 0;
    } else if (changed) {
        self.regionalNoEffectStreak=0;
        [self.noEffects removeObjectForKey:pair];
        self.progressCount++;
        [self.effectiveRoutes addObject:pair];
        NSString *transition = [pair stringByAppendingFormat:@"|%@", self.fingerprint];
        NSUInteger count = [self.transitions[transition] unsignedIntegerValue] + 1;
        self.transitions[transition] = @(count);
        block = count >= 2;
    } else {
        if(self.regionScenes) ++self.regionalNoEffectStreak;
        self.noEffectCount++;
        NSUInteger count = [self.noEffects[pair] unsignedIntegerValue] + 1;
        self.noEffects[pair] = @(count);
        block = count >= 2;
        if (block) [self.permanentBlocks addObject:pair];
    }
    if (block)
        [self block:a fingerprint:before];
    NSMutableDictionary *effect = [@{
        @"kind" : @"action_effect",
        @"act" : a[@"act"],
        @"effect" : changed ? @"changed" : intermediate ? @"intermediate_layer" : @"no_observable_change",
        @"blocked" : @(self.blocked[before][operationKey(a)] != nil),
        @"beforeFingerprint" : before,
        @"afterFingerprint" : self.fingerprint
    } mutableCopy];
    if (exitOutcome) {
        effect[@"exitOutcome"] = exitOutcome;
        effect[@"observedChange"] = @(observedChange);
    }
    return effect;
}
- (NSDictionary *)observePage:(NSDictionary *)page inputVisible:(BOOL)inputVisible {
    NSMutableArray *nodes=[NSMutableArray array];
    for (NSDictionary *c in page[@"candidates"]) {
        NSArray *b=c[@"bounds"];
        if (![b isKindOfClass:NSArray.class] || b.count!=4) continue;
        BOOL click=[c[@"clickable"] boolValue];
        [nodes addObject:@{@"kind":click?@"button":@"scrollView",
            @"identifier":s(c[@"identifier"]), @"label":click?s(c[@"label"]):@"",
            @"selected":c[@"selected"] ?: @NO,
            @"frame":@[b[0],b[1],@([b[2] doubleValue]-[b[0] doubleValue]),@([b[3] doubleValue]-[b[1] doubleValue])]}];
    }
    NSDictionary *last=self.pending[@"action"];
    NSString *activity=s(page[@"activityKey"]);
    BOOL sameActivity=activity.length && [activity isEqual:self.activity];
    NSString *context=s(page[@"pageKey"]);
    if (page[@"scrollRecords"]) {
        NSMutableArray *viewports=[NSMutableArray array];
        [page[@"scrollRecords"] enumerateKeysAndObjectsUsingBlock:^(NSArray *path, NSSet *records, BOOL *stop) {
            NSString *ids=[[records.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
            [viewports addObject:[NSString stringWithFormat:@"%@:%@",path,ids]];
        }];
        context=[NSString stringWithFormat:@"%@/%@",activity,[viewports sortedArrayUsingSelector:@selector(compare:)]];
    }
    NSMutableDictionary *modelContext=[@{@"kind":@"model_context",@"identifier":context,
        @"inputVisible":@(inputVisible),@"children":nodes,@"localScrollUnchanged":page[@"localScrollUnchanged"] ?: @NO} mutableCopy];
    NSString *exitKind = self.pending[@"exitPostcondition"];
    if (exitKind.length) {
        NSDictionary *expected = self.pending[@"expectedParent"];
        BOOL changedPage = ![s(page[@"pageKey"]) isEqual:self.pending[@"sourcePage"]];
        BOOL arrived = changedPage && !inputVisible && expected &&
            [expected[@"pageKey"] isEqual:page[@"pageKey"]] && [expected[@"activity"] isEqual:activity];
        if ([exitKind isEqual:@"drawer"]) {
            NSString *expectedTab = self.pending[@"expectedTab"];
            NSUInteger selected = 0;
            BOOL sameTab = NO;
            for (NSDictionary *candidate in page[@"candidates"]) {
                if (![candidate[@"navigationSelected"] boolValue] || !candidate[@"navigationTabID"]) continue;
                selected++;
                sameTab |= [candidate[@"navigationTabID"] isEqual:expectedTab];
            }
            arrived = changedPage && !inputVisible && ![page[@"escapeGesture"] hasPrefix:@"drawer_swipe_"] &&
                (arrived || (selected == 1 && sameTab));
        }
        BOOL intermediate = NO;
        if (!arrived && changedPage && !inputVisible && [exitKind isEqual:@"parent"]) {
            for (NSDictionary *ancestor in self.parentRoutes) {
                if ([ancestor[@"pageKey"] isEqual:page[@"pageKey"]] && [ancestor[@"activity"] isEqual:activity]) {
                    intermediate = YES;
                    break;
                }
            }
            if ([self.pending[@"sourceGesture"] isEqual:@"preview_tap"] &&
                ![page[@"escapeGesture"] isEqual:@"preview_tap"]) intermediate = YES;
        }
        modelContext[@"exitOutcome"] = arrived ? @"confirmed" :
            intermediate ? @"intermediate_layer" : !changedPage ? @"no_arrival" :
            (!expected && [exitKind isEqual:@"parent"]) ? @"parent_unverified" : @"unexpected_or_unconfirmed";
        if (intermediate) self.exitLayerAdvanced = YES;
    }
    BOOL enteredEmpty=self.adaptiveEnabled && !inputVisible && !nodes.count &&
        self.currentCandidates.count && [last[@"act"] isEqual:@"CLICK"] && !exitKind.length;
    NSDictionary *effect=[self observeSnapshot:modelContext];
    if (enteredEmpty) {
        // A new visit through a forward click gets a fresh bounded back attempt.
        // Never replenish on a no-op swipe or a loading frame alone.
        NSDictionary *back=@{@"act":@"BACK"};
        NSString *key=[self keyFor:back fingerprint:self.fingerprint];
        if (self.blocked[self.fingerprint][operationKey(back)]) {
            [self.blocked[self.fingerprint] removeObjectForKey:operationKey(back)];
            if (self.blockedCount) --self.blockedCount;
        }
        [self.permanentBlocks removeObject:key];
        [self.noEffects removeObjectForKey:key];
        [self.transientRejections removeObjectForKey:key];
    }
    self.currentEscapeGesture = s(page[@"escapeGesture"]);
    self.scrollContinuation=(sameActivity && [last[@"act"] hasPrefix:@"SCROLL_"] &&
        [effect[@"effect"] isEqual:@"changed"]) ? last : nil;
    NSString *previousPageKey = self.currentPageKey;
    self.currentPageKey = s(page[@"pageKey"]);
    NSString *previousActivity = self.activity;
    NSArray *previousCandidates = self.currentCandidates;
    self.activity=activity;
    self.currentCandidates=page[@"candidates"] ?: @[];
    self.candidateBoundsIndex=nil;
    NSString *selectedTab = nil;
    for (NSDictionary *candidate in self.currentCandidates) {
        if (![candidate[@"navigationSelected"] boolValue]) continue;
        if (selectedTab) { selectedTab = nil; break; }
        selectedTab = candidate[@"navigationTabID"];
    }
    BOOL switchedTab = selectedTab && self.selectedNavigationTab && ![selectedTab isEqual:self.selectedNavigationTab];
    NSDictionary *entry = nil;
    if ([last[@"act"] isEqual:@"CLICK"]) {
        for (NSDictionary *candidate in previousCandidates) {
            if ([candidate[@"clickable"] boolValue] && [candidate[@"bounds"] isEqual:last[@"pos"]]) {
                entry = candidate;
                break;
            }
        }
    }
    BOOL visibleBack = NO;
    for (NSDictionary *candidate in self.currentCandidates)
        if ([self navigationCandidate:candidate]) { visibleBack = YES; break; }
    // A dismissal can skip a transient sheet and return directly to an ancestor.
    if (self.awaitingParent || self.leavingRegion) {
        for (NSInteger i = (NSInteger)self.parentRoutes.count - 1; i >= 0; --i) {
            NSDictionary *route = self.parentRoutes[i];
            if (![route[@"pageKey"] isEqual:self.currentPageKey] || ![route[@"activity"] isEqual:activity]) continue;
            [self.parentRoutes removeObjectsInRange:NSMakeRange(i + 1, self.parentRoutes.count - i - 1)];
            self.awaitingParent = route;
            break;
        }
    }
    NSDictionary *parent = self.parentRoutes.lastObject;
    if (switchedTab) {
        self.awaitingParent = nil;
        [self.parentRoutes removeAllObjects];
        [self.deferredEntries removeAllObjects];
    } else if (parent && [activity isEqual:parent[@"activity"]] &&
               ([self.currentPageKey isEqual:parent[@"pageKey"]] || [self.fingerprint isEqual:parent[@"fingerprint"]] || ![activity isEqual:previousActivity])) {
        [self.deferredEntries removeObjectForKey:previousPageKey];
        if (parent == self.awaitingParent && (!exitKind || [effect[@"exitOutcome"] isEqual:@"confirmed"])) {
            NSMutableArray *entries = self.deferredEntries[self.currentPageKey];
            if (!entries) self.deferredEntries[self.currentPageKey] = entries = [NSMutableArray array];
            if (![entries containsObject:parent[@"entry"]]) [entries addObject:parent[@"entry"]];
        }
        self.awaitingParent = nil;
        [self.parentRoutes removeLastObject];
    } else if (entry && !entry[@"navigationTabID"] && ![self navigationCandidate:entry] &&
               previousActivity.length && !inputVisible && (![previousActivity isEqual:activity] ||
               (![previousPageKey isEqual:self.currentPageKey] && (visibleBack || !self.currentCandidates.count)))) {
        [self.parentRoutes addObject:@{@"activity":previousActivity, @"pageKey":previousPageKey, @"fingerprint":effect[@"beforeFingerprint"],
                                       @"entry":entry}];
    }
    self.selectingExhaustedExit = NO;
    if (selectedTab && ![selectedTab isEqual:self.selectedNavigationTab]) {
        self.selectedNavigationTab = selectedTab;
        self.navigationActions = 0;
        [self.visitedNavigationTabs addObject:selectedTab];
        [self.navigationAttempts removeObjectForKey:selectedTab];
    }
    return effect;
}
- (BOOL)navigationCandidate:(NSDictionary *)c {
    return [c[@"navigationSheetDismiss"] boolValue] || [c[@"navigationHeaderDismiss"] boolValue] || [c[@"recognition"] isEqual:@"inferred_header_back"] ||
        [@[@"返回",@"Back",@"关闭",@"Close",@"取消",@"Cancel"] containsObject:c[@"label"] ?: @""];
}
- (NSDictionary *)uniqueSheetDismissForCandidates:(NSArray *)candidates blocked:(NSArray *)blocked {
    NSDictionary *found=nil;
    for(NSDictionary *c in candidates) {
        if(![c[@"navigationSheetDismiss"] boolValue] || ![c[@"clickable"] boolValue]) continue;
        NSDictionary *op=operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]});
        if(!op || [blocked containsObject:op]) continue;
        if(found) return nil;
        found=op;
    }
    return found;
}
- (NSArray *)candidatesMatchingOperation:(NSDictionary *)action inCandidates:(NSArray *)candidates {
    // The page snapshot is immutable during one decision. Preserve all
    // candidates sharing a position so ambiguous semantic labels remain ambiguous.
    if (candidates != self.currentCandidates) return candidates;
    if (!self.candidateBoundsIndex) {
        NSMutableDictionary *index = [NSMutableDictionary dictionary];
        for (NSDictionary *candidate in candidates) {
            NSArray *bounds = operation(@{@"act":@"CLICK",@"pos":candidate[@"bounds"] ?: @[]})[@"pos"];
            if (!bounds) continue;
            NSMutableArray *matches = index[bounds];
            if (!matches) index[bounds] = matches = [NSMutableArray array];
            [matches addObject:candidate];
        }
        self.candidateBoundsIndex = index;
    }
    NSArray *pos = action[@"pos"];
    return pos ? self.candidateBoundsIndex[pos] ?: @[] : @[];
}
- (NSString *)semanticKey:(NSDictionary *)a candidates:(NSArray *)candidates {
    if(![a[@"act"] isEqual:@"CLICK"] || !self.activity.length)return nil;
    NSMutableSet *labels=[NSMutableSet set];
    for(NSDictionary *c in [self candidatesMatchingOperation:a inCandidates:candidates]) {
        NSDictionary *op=operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]});
        if([c[@"clickable"] boolValue] && [op isEqual:a] && ![self navigationCandidate:c] && s(c[@"label"]).length)
            [labels addObject:s(c[@"label"])];
    }
    if(labels.count!=1)return nil;
    return [NSString stringWithFormat:@"%lu:%@|%@",(unsigned long)self.activity.length,self.activity,labels.anyObject];
}
- (NSString *)semanticOperation:(NSDictionary *)a candidates:(NSArray *)candidates {
    NSString *click=[self semanticKey:a candidates:candidates];if(click)return [@"click:" stringByAppendingString:click];
    if(!self.activity.length || ![a[@"act"] hasPrefix:@"SCROLL_"])return nil;
    NSMutableSet *identities=[NSMutableSet set];
    for(NSDictionary *c in [self candidatesMatchingOperation:a inCandidates:candidates]){
        if(![c[@"scrollable"] boolValue] || ![c[@"nativePath"] isKindOfClass:NSArray.class] || ![c[@"nativePath"] count])continue;
        if([operation(@{@"act":a[@"act"],@"pos":c[@"bounds"] ?: @[]}) isEqual:a])
            [identities addObject:[NSString stringWithFormat:@"%@|%@|%@|%@",self.activity,a[@"act"],c[@"type"] ?: @0,c[@"nativePath"]]];
    }
    return identities.count==1?identities.anyObject:nil;
}
- (NSArray *)selectionExclusionsForCandidates:(NSArray *)candidates {
    NSMutableArray *out=[[self exclusionsForCandidates:candidates] mutableCopy];
    NSArray *ops=[self availableOperations:candidates];
    BOOL untried=NO, untriedClick=NO;
    for (NSDictionary *a in ops) {
        NSString *pair=[self keyFor:a fingerprint:self.fingerprint];
        if (![out containsObject:a] &&
            ![self.effectiveRoutes containsObject:pair] && !self.noEffects[pair] && !self.transientRejections[pair] &&
            ![self.semanticAttempts[[self semanticKey:a candidates:candidates] ?: @""] unsignedIntegerValue]) {
            BOOL navigation=NO;
            for(NSDictionary *c in [self candidatesMatchingOperation:a inCandidates:candidates])if([self navigationCandidate:c] && [operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]}) isEqual:a])navigation=YES;
            if (!navigation) {
                untried=YES;
                if ([a[@"act"] isEqual:@"CLICK"]) untriedClick=YES;
            }
        }
    }
    if (untried) for (NSDictionary *a in ops)
        if ([self.effectiveRoutes containsObject:[self keyFor:a fingerprint:self.fingerprint]] && ![out containsObject:a]) [out addObject:a];
    if(untried){
        for(NSDictionary *a in ops) {
            BOOL defer=[self.semanticAttempts[[self semanticKey:a candidates:candidates] ?: @""] unsignedIntegerValue]>0;
            // New scroll operations can appear after a layout change. Only a
            // fresh non-navigation click may defer the reviewed exit.
            if (untriedClick && [a[@"act"] isEqual:@"CLICK"]) {
                for (NSDictionary *c in [self candidatesMatchingOperation:a inCandidates:candidates])
                    if ([self navigationCandidate:c] &&
                        [operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]}) isEqual:a]) defer=YES;
            }
            if(defer && ![out containsObject:a])[out addObject:a];
        }
        if (untriedClick) [out addObject:@{@"act":@"BACK"}];
    }
    // Preserve a productive native scroll direction for the next model choice.
    // Clicks and back remain available; no-effect or rejection removes this hint.
    if (self.scrollContinuation && ![out containsObject:self.scrollContinuation] && [ops containsObject:self.scrollContinuation]) {
        for (NSDictionary *a in ops)
            if ([a[@"act"] hasPrefix:@"SCROLL_"] && [a[@"pos"] isEqual:self.scrollContinuation[@"pos"]] &&
                ![a[@"act"] isEqual:self.scrollContinuation[@"act"]] && ![out containsObject:a]) [out addObject:a];
    }
    return out;
}
- (NSArray<NSDictionary *> *)navigationExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates {
    return [self tabExclusions:candidates exhausted:NO];
}
- (NSArray *)tabExclusions:(NSArray *)candidates exhausted:(BOOL)exhausted {
    NSUInteger regionActionBudget = 12;
    if (self.adaptiveEnabled && self.rootVisible) {
        regionActionBudget = self.regionalNoEffectStreak>=2 ? 2 : 6;
    }
    if (!self.selectedNavigationTab || (!exhausted && self.navigationActions < regionActionBudget)) return nil;

    NSDictionary *selected = nil;
    for (NSDictionary *candidate in candidates) {
        if (![candidate[@"navigationSelected"] boolValue]) continue;
        if (selected) return nil;
        selected = candidate;
    }
    if (!selected && exhausted && self.adaptiveEnabled) {
        NSUInteger count=0;
        NSString *group=nil;
        for (NSDictionary *c in candidates) {
            if ([self navigationCandidate:c]) return nil;
            if (!c[@"navigationTabID"]) continue;
            if (![c[@"navigationNativeBottomBar"] boolValue] || ![c[@"navigationGroup"] length] ||
                (group && ![group isEqual:c[@"navigationGroup"]])) return nil;
            group=c[@"navigationGroup"];
            ++count;
            // Exclude the previous selection from the probe, never count it as an arrival.
            if ([c[@"navigationTabID"] isEqual:self.selectedNavigationTab]) selected=c;
        }
        if (count<3) return nil;
    }
    NSString *selectedID = selected[@"navigationTabID"];
    if (![selectedID isEqual:self.selectedNavigationTab]) return nil;
    NSString *group = selected[@"navigationGroup"];
    NSArray *blocks = [self exclusionsForCandidates:candidates];
    NSMutableSet *preferred = [NSMutableSet set];
    NSMutableSet *revisits = [NSMutableSet set];
    for (NSDictionary *candidate in candidates) {
        NSString *tab = candidate[@"navigationTabID"];
        if (!tab || ![candidate[@"navigationGroup"] isEqual:group] || [tab isEqual:selectedID] ||
            [self.navigationAttempts[tab] unsignedIntegerValue] >= 2) continue;
        NSDictionary *click = operation(@{@"act":@"CLICK", @"pos":candidate[@"bounds"]});
        if (click && ![blocks containsObject:click]) {
            if (![self.visitedNavigationTabs containsObject:tab]) [preferred addObject:click];
            else if (exhausted) [revisits addObject:click];
        }
    }
    if (!preferred.count) [preferred unionSet:revisits];
    if (!preferred.count) return nil;

    NSMutableOrderedSet *excluded = [NSMutableOrderedSet orderedSetWithArray:blocks];
    for (NSDictionary *action in [self availableOperations:candidates]) {
        if (![preferred containsObject:action]) [excluded addObject:action];
    }
    [excluded addObject:@{@"act":@"BACK"}];
    return excluded.array;
}

- (NSArray<NSDictionary *> *)preferredExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates
                                                        labels:(NSArray<NSString *> *)labels
                                                  reviewedBack:(NSDictionary *)reviewedBack {
    NSMutableSet *preferred = [NSMutableSet set];
    NSDictionary *back = @{@"act":@"BACK"};
    NSDictionary *arrow = reviewedBack ? operation(@{@"act":@"CLICK",@"pos":reviewedBack[@"bounds"] ?: @[]}) : nil;
    if (arrow && ![self.permanentBlocks containsObject:[self keyFor:back fingerprint:self.fingerprint]] &&
        ![self.permanentBlocks containsObject:[self keyFor:arrow fingerprint:self.fingerprint]]) {
        [preferred addObject:back];
        [preferred addObject:arrow];
    }
    for (NSDictionary *candidate in candidates) {
        if (![candidate[@"clickable"] boolValue] || ![labels containsObject:s(candidate[@"label"])]) continue;
        NSDictionary *click = operation(@{@"act":@"CLICK",@"pos":candidate[@"bounds"] ?: @[]});
        if (!click || [self.permanentBlocks containsObject:[self keyFor:click fingerprint:self.fingerprint]]) continue;
        NSString *semantic = [self semanticOperation:click candidates:candidates];
        if ([self.semanticNoEffects[semantic ?: @""] unsignedIntegerValue] < 2) [preferred addObject:click];
    }
    if (!preferred.count) return nil;

    NSMutableOrderedSet *excluded = [NSMutableOrderedSet orderedSetWithArray:[self exclusionsForCandidates:candidates]];
    for (NSDictionary *action in [self availableOperations:candidates]) [excluded addObject:action];
    [excluded addObject:back];
    for (NSDictionary *action in preferred) [excluded removeObject:action];
    return excluded.array;
}

- (NSArray<NSDictionary *> *)scrollExclusionsForCandidates:(NSArray<NSDictionary *> *)candidates {
    NSMutableOrderedSet *excluded = [NSMutableOrderedSet orderedSetWithArray:[self exclusionsForCandidates:candidates]];
    BOOL available = NO;
    for (NSDictionary *action in [self availableOperations:candidates]) {
        if ([action[@"act"] hasPrefix:@"SCROLL_"]) available |= ![excluded containsObject:action];
        else [excluded addObject:action];
    }
    [excluded addObject:@{@"act":@"BACK"}];
    return available ? excluded.array : nil;
}

// Ignore changing record titles, numeric IDs and per-item coordinates. Use coarse
// structural buckets when the adapter has no stable header or selected tab.
static NSString *sceneKey(NSDictionary *page) {
    NSString *activity = s(page[@"activityKey"]);
    if ([activity hasPrefix:@"ios-source-"]) activity = @"layout";
    else activity = [activity stringByReplacingOccurrencesOfString:@"[0-9]+" withString:@"#"
        options:NSRegularExpressionSearch range:NSMakeRange(0, activity.length)];
    NSUInteger count = [page[@"candidates"] count], nodes = [page[@"nodeCount"] unsignedIntegerValue];
    return digest([NSString stringWithFormat:@"%@/%lu/%lu", activity,
        (unsigned long)(count < 6 ? count : count < 12 ? 6 : count < 25 ? 12 : 25),
        (unsigned long)MIN(nodes / 20, 10)]);
}
- (BOOL)repeatingScenes {
    NSUInteger n = self.sceneHistory.count;
    // Repeated data instances may collapse to a single semantic scene.
    if (n >= 6 && [NSSet setWithArray:[self.sceneHistory subarrayWithRange:NSMakeRange(n - 6, 6)]].count == 1)
        return YES;
    for (NSUInteger period = 2; period <= (self.adaptiveEnabled ? 16 : 4) && n >= 3 * period; ++period) {
        BOOL repeats = YES;
        for (NSUInteger i = n - 2 * period; i < n; ++i) {
            if (![self.sceneHistory[i] isEqual:self.sceneHistory[i - period]]) { repeats = NO; break; }
        }
        if (repeats) return YES;
    }
    return NO;
}
- (void)resetRegionAt:(NSTimeInterval)now {
    self.regionStart = self.lastNovelty = now;
    self.regionScenes = [NSMutableSet set];
    self.sceneHistory = [NSMutableArray array];
    self.regionalNoEffectStreak=0;
    self.regionalExitFailures=0;
    self.leavingRegion = NO;
    self.exitAttempts = 0;
    self.rootEntry = nil;
    self.nextExitRetry = 0;
    self.lastKeyboardExitScene = nil;
}
- (NSTimeInterval)regionalExplorationLimit {
    NSTimeInterval step = MAX(4, self.recentActionSeconds + 1);
    NSTimeInterval reserve = 6 + (MIN(self.parentRoutes.count, 8) + 1) * step;
    return MAX(45, MIN(75, 90 - reserve));
}

- (BOOL)regionNeedsExitAtTime:(NSTimeInterval)now {
    return self.regionScenes && now >= self.nextExitRetry &&
        (self.leavingRegion || self.exitLayerAdvanced || now-self.regionStart >= [self regionalExplorationLimit] ||
         (now-self.regionStart >= 45 && now-self.lastNovelty >= 15) ||
         (now-self.lastNovelty >= 15 && [self repeatingScenes]) ||
         (now-self.lastNovelty >= 5 && self.regionalNoEffectStreak >= 4));
}
- (BOOL)keyboardRegionNeedsExitAtTime:(NSTimeInterval)now {
    // Keyboard-obscured controls can require several bounded lookup attempts.
    // Reserve recovery time rather than spending the full normal region window.
    return [self regionNeedsExitAtTime:now] ||
        (self.regionScenes && now >= self.nextExitRetry && now-self.regionStart >= 45);
}
- (NSArray *)keyboardExitExclusionsForPage:(NSDictionary *)page atTime:(NSTimeInterval)now {
    self.regionDecision=nil; self.navigationOutcome=nil; self.cooldownHits=0;
    if (![self keyboardRegionNeedsExitAtTime:now]) return nil;
    NSString *scene = [s(page[@"structureToken"]) length] ? page[@"structureToken"] : sceneKey(page);
    if ([self.lastKeyboardExitScene isEqual:scene] && now-self.lastKeyboardExitAt<15) return nil;
    NSArray *candidates = page[@"candidates"] ?: @[];
    NSArray *blocks = [self exclusionsForCandidates:candidates];
    NSMutableSet *allowed = [NSMutableSet set];
    NSDictionary *sheetDismiss=[self uniqueSheetDismissForCandidates:candidates blocked:blocks];
    for (NSDictionary *candidate in candidates) {
        if (candidate[@"navigationTabID"] || [candidate[@"editable"] boolValue] || ![candidate[@"clickable"] boolValue] ||
            ![self navigationCandidate:candidate] || ![@[@"native_role",@"inferred_header_back"] containsObject:candidate[@"recognition"] ?: @""]) continue;
        NSDictionary *click=operation(@{@"act":@"CLICK",@"pos":candidate[@"bounds"] ?: @[]});
        if (click && ![blocks containsObject:click] && (!sheetDismiss || [sheetDismiss isEqual:click])) [allowed addObject:click];
    }
    if (!allowed.count) return nil;
    NSMutableOrderedSet *mask = [NSMutableOrderedSet orderedSetWithArray:blocks];
    for (NSDictionary *action in [self availableOperations:candidates])
        if (![allowed containsObject:action]) [mask addObject:action];
    [mask addObject:@{@"act":@"BACK"}];
    self.lastKeyboardExitScene=scene; self.lastKeyboardExitAt=now;
    self.regionScene=scene;
    self.regionDecision=@"keyboard_exit";
    self.selectingExhaustedExit=YES;
    return mask.array;
}
- (void)pauseFailedExitAt:(NSTimeInterval)now {
    if (self.visitedNavigationTabs.count > 1 && !self.rootVisible) {
        // A failed backtrack is not a new region arrival. Preserve the original
        // exploration age and allow a brief rediscovery interval before retrying.
        self.leavingRegion = NO;
        self.nextExitRetry = now + 2;
        ++self.regionalExitFailures;
        self.exitAttempts = 0;
    } else {
        [self resetRegionAt:now];
    }
}
- (BOOL)regionalExitBackoffAtTime:(NSTimeInterval)now {
    return self.regionScenes && self.regionalExitFailures && now<self.nextExitRetry;
}
- (BOOL)regionalRecoveryRequiredAtTime:(NSTimeInterval)now {
    // Only after repeated verified exit failures in a multi-region app.
    // This is a last resort, never a confirmed hierarchical escape.
    return self.regionScenes && self.visitedNavigationTabs.count>1 && !self.rootVisible &&
        self.regionalExitFailures>=2 && now-self.regionStart>=85 &&
        ([self regionalExitBackoffAtTime:now] || [@[@"exit_loop",@"exit_limit",@"exit_unavailable"] containsObject:self.regionDecision ?: @""]);
}
- (NSArray *)regionExclusionsForPage:(NSDictionary *)page atTime:(NSTimeInterval)now {
    self.observationTime = now;
    self.cooldownHits = 0;
    self.navigationOutcome = nil;
    self.protectingArrival = NO;
    self.regionDecision = nil;
    self.rootVisible = NO;
    NSArray *candidates = page[@"candidates"];
    for (NSDictionary *candidate in candidates) {
        if ([candidate[@"navigationSelected"] boolValue] &&
            [candidate[@"navigationTabID"] isEqual:self.selectedNavigationTab]) self.rootVisible = YES;
    }
    for (NSDictionary *candidate in candidates) if ([candidate[@"navigationSheetDismiss"] boolValue]) self.rootVisible=NO;
    if (self.pendingTab) {
        self.navigationOutcome = self.rootVisible && [self.pendingTab isEqual:self.selectedNavigationTab] ?
            @"arrived" : @"unconfirmed";
        self.pendingTab = nil;
    }
    if (!self.selectedNavigationTab && !self.forkPage && !self.parentRoutes.count) {
        NSUInteger branches = 0;
        for (NSDictionary *c in candidates)
            if ([c[@"clickable"] boolValue] && ![self navigationCandidate:c]) ++branches;
        if (branches >= 2) self.forkPage = self.currentPageKey;
    }
    BOOL fork = !self.selectedNavigationTab && [self.currentPageKey isEqual:self.forkPage];
    if (!self.regionScenes || (self.rootVisible && ![self.regionTab isEqual:self.selectedNavigationTab])) {
        [self resetRegionAt:now];
        self.regionTab = self.selectedNavigationTab;
    }
    self.regionScene = [s(page[@"structureToken"]) length] ? page[@"structureToken"] : sceneKey(page);
    if (fork) self.rootVisible = YES;
    for (NSString *key in self.branchCooldowns.allKeys)
        if ([self.branchCooldowns[key] doubleValue] <= now) [self.branchCooldowns removeObjectForKey:key];
    if (self.rootVisible) {
        for (NSDictionary *c in candidates)
            if (self.branchCooldowns[[self branchKey:c]]) ++self.cooldownHits;
        self.protectingArrival = !fork && self.visitedNavigationTabs.count > 1 &&
            self.navigationActions < 12 && now - self.regionStart < 15;
    }
    if (![self.regionScenes containsObject:self.regionScene]) {
        [self.regionScenes addObject:self.regionScene];
        self.lastNovelty = now;
    }
    if (self.actionExecuted || !self.sceneHistory.count) {
        [self.sceneHistory addObject:self.regionScene];
        if (self.sceneHistory.count > (self.adaptiveEnabled ? 48 : 12)) [self.sceneHistory removeObjectAtIndex:0];
    }
    self.actionExecuted = NO;
    NSTimeInterval age = now - self.regionStart, stale = now - self.lastNovelty;
    // Four consecutively executed actions with verified unchanged observations
    // are stronger evidence than repeated scene identities alone. Never count
    // rejected, interrupted, or successful navigation actions in this streak.
    BOOL cycle = (self.adaptiveEnabled && stale>=4 && self.regionalNoEffectStreak>=3) ||
        (stale >= 15 && [self repeatingScenes]) ||
        (stale >= 5 && self.regionalNoEffectStreak >= 4);
    BOOL advanced = self.exitLayerAdvanced;
    self.exitLayerAdvanced = NO;
    if (!self.leavingRegion && now >= self.nextExitRetry &&
        (advanced || cycle || age >= [self regionalExplorationLimit] || (age >= 45 && stale >= 15))) {
        self.leavingRegion = YES;
        self.exitStarted = now;
        self.exitSources = [NSMutableSet set];
        self.regionDecision = advanced ? @"intermediate_ascend" : cycle ? @"cycle" : @"region_budget";
        self.coolingEntry = self.rootEntry;
        self.cooldownUntil = now + 90;
        if (self.rootEntry.length) self.branchCooldowns[self.rootEntry] = @(self.cooldownUntil);
    }
    if (advanced && self.leavingRegion && age < 85) self.exitStarted = now;
    if (!self.leavingRegion) return nil;
    if (self.rootVisible) {
        [self.parentRoutes removeAllObjects];
        self.awaitingParent = nil;
    }
    if (fork) {
        [self resetRegionAt:now];
        self.regionDecision = @"fork_arrived";
        return nil;
    }
    if (!self.rootVisible && self.adaptiveEnabled && self.exitAttempts<10) {
        NSArray *probe=[self tabExclusions:candidates exhausted:YES];
        if (probe) {
            ++self.exitAttempts;
            self.regionDecision=@"probe_unselected_bar";
            return probe;
        }
    }
    // A gesture can move a carousel without navigating up. Stop revisiting the
    // same source, even if an animation changes the accessibility fingerprint.
    BOOL repeatedSource = !self.rootVisible && [self.exitSources containsObject:self.currentPageKey];
    // After an ineffective gesture allow one visible navigation button instead.
    if (repeatedSource && ![self.exitSources containsObject:[@"alternate:" stringByAppendingString:self.currentPageKey]] &&
        now - self.exitStarted < 20 && self.exitAttempts < 10) {
        NSMutableArray *mask = [[self exhaustedExitExclusionsForCandidates:candidates] mutableCopy];
        NSDictionary *back = @{@"act":@"BACK"};
        if ([self.exitSources containsObject:[@"native:" stringByAppendingString:self.currentPageKey]] &&
            mask && ![mask containsObject:back]) {
            for (NSDictionary *operation in [self availableOperations:candidates])
                if (![mask containsObject:operation]) [mask addObject:operation];
            ++self.exitAttempts;
            [self.exitSources addObject:[@"alternate:" stringByAppendingString:self.currentPageKey]];
            self.regionDecision = @"alternate_exit";
            return mask;
        }
        [mask addObject:@{@"act":@"BACK"}];
        for (NSDictionary *candidate in candidates) {
            if (![self navigationCandidate:candidate] || ![candidate[@"clickable"] boolValue]) continue;
            NSDictionary *click = operation(@{@"act":@"CLICK", @"pos":candidate[@"bounds"]});
            if (mask && click && ![mask containsObject:click]) {
                ++self.exitAttempts;
                [self.exitSources addObject:[@"alternate:" stringByAppendingString:self.currentPageKey]];
                self.regionDecision = @"alternate_exit";
                return mask;
            }
        }
    }
    if (repeatedSource || self.exitAttempts >= 10 || (!self.rootVisible && now - self.exitStarted >= 20)) {
        [self pauseFailedExitAt:now];
        self.regionDecision = repeatedSource ? @"exit_loop" : @"exit_limit";
        return nil;
    }
    NSArray *allowedExit = self.rootVisible ? [self tabExclusions:candidates exhausted:YES] :
        [self exhaustedExitExclusionsForCandidates:candidates];
    if (!allowedExit) {
        [self pauseFailedExitAt:now];
        self.regionDecision = @"exit_unavailable";
        return nil;
    }
    if (!self.rootVisible) {
        [self.exitSources addObject:self.currentPageKey];
        for (NSDictionary *candidate in candidates) {
            if (![self navigationCandidate:candidate] || ![candidate[@"clickable"] boolValue] ||
                ![@[@"inferred_header_back",@"native_role"] containsObject:candidate[@"recognition"] ?: @""]) continue;
            NSDictionary *click = operation(@{@"act":@"CLICK", @"pos":candidate[@"bounds"] ?: @[]});
            if (click && ![allowedExit containsObject:click]) {
                NSMutableOrderedSet *preferred = [NSMutableOrderedSet orderedSetWithArray:allowedExit];
                [preferred addObject:@{@"act":@"BACK"}];
                allowedExit = preferred.array;
                [self.exitSources addObject:[@"native:" stringByAppendingString:self.currentPageKey]];
                break;
            }
        }
    }
    ++self.exitAttempts;
    if (!self.regionDecision) self.regionDecision = self.rootVisible ? @"rotate" : @"ascend";
    return allowedExit;
}
- (NSString *)branchKey:(NSDictionary *)candidate {
    NSString *identifier = s(candidate[@"identifier"]);
    NSString *anchor = self.regionTab ?: self.forkPage ?: @"";
    NSString *identity = identifier.length ? identifier : s(candidate[@"label"]);
    return digest([NSString stringWithFormat:@"%@|%@|%@|%@", anchor, identity,
                   candidate[@"type"] ?: @0, candidate[@"nativePath"] ?: candidate[@"path"] ?: @""]);

}
- (BOOL)isDeferredCandidate:(NSDictionary *)candidate {
    for (NSDictionary *entry in self.deferredEntries[self.currentPageKey ?: @""]) {
        if (![s(entry[@"identifier"]) isEqual:s(candidate[@"identifier"])] ||
            ![s(entry[@"label"]) isEqual:s(candidate[@"label"])]) continue;
        if ([entry[@"bounds"] isEqual:candidate[@"bounds"]] ||
            (s(entry[@"identifier"]).length && [entry[@"nativePath"] isEqual:candidate[@"nativePath"]])) return YES;
    }
    return NO;
}
- (BOOL)hasForwardActionForCandidates:(NSArray *)candidates {
    NSArray *blocked = [self exclusionsForCandidates:candidates];
    for (NSDictionary *candidate in candidates) {
        if (candidate[@"navigationTabID"] || [self navigationCandidate:candidate]) continue;
        for (NSDictionary *action in [self availableOperations:@[candidate]])
            if (![blocked containsObject:action]) return YES;
    }
    return NO;
}
- (BOOL)hasObservedParent {
    return self.parentRoutes.count > 0;
}
- (NSArray *)forwardSelectionExclusionsForCandidates:(NSArray *)candidates {
    NSMutableArray *excluded = [[self selectionExclusionsForCandidates:candidates] mutableCopy];
    if(self.nativePriorityEnabled) {
    NSMutableSet *nativeOperations=[NSMutableSet set];
    BOOL untriedNative=NO;
    for(NSDictionary *c in candidates) {
        if (![c[@"clickable"] boolValue] || ![c[@"recognition"] isEqual:@"native_role"] ||
            [c[@"editable"] boolValue] || [c[@"secure"] boolValue] || c[@"navigationTabID"] || [self navigationCandidate:c]) continue;
        NSDictionary *op=operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]});
        if(!op) continue;
        [nativeOperations addObject:op];
        NSString *pair=[self keyFor:op fingerprint:self.fingerprint];
        if(![excluded containsObject:op] && ![self.effectiveRoutes containsObject:pair] && !self.noEffects[pair] &&
            !self.transientRejections[pair] && ![self.semanticAttempts[[self semanticKey:op candidates:candidates] ?: @""] unsignedIntegerValue]) untriedNative=YES;
    }
    // Favor actual native controls over heuristic text targets while evidence
    // is still available. Reuse still chooses among the native operations;
    // after they have been tried, inferred entries become eligible again.
    if (self.adaptiveEnabled && untriedNative && !self.scrollContinuation) {
        NSSet *original=[NSSet setWithArray:excluded];
        for (NSDictionary *op in [self availableOperations:candidates])
            if ([op[@"act"] hasPrefix:@"SCROLL_"] && ![original containsObject:op]) [excluded addObject:op];
    }
    if(untriedNative) for(NSDictionary *c in candidates) {
        if(![c[@"recognition"] isEqual:@"inferred_label"] || ![c[@"clickable"] boolValue]) continue;
        NSDictionary *op=operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]});
        if(op && ![nativeOperations containsObject:op] && ![excluded containsObject:op]) [excluded addObject:op];
    }
    }
    BOOL otherActions = NO, hasAlternative = NO;
    if (self.adaptiveEnabled) {
        // Apply weak geometry hints only among otherwise eligible forward
        // operations. A sibling with the same bounds may still be actionable.
        NSMutableSet *weak=[NSMutableSet set], *strong=[NSMutableSet set];
        NSSet *blocked=[NSSet setWithArray:excluded];
        for (NSDictionary *c in candidates) {
            if (c[@"navigationTabID"] || [self navigationCandidate:c]) continue;
            for (NSDictionary *op in [self availableOperations:@[c]]) {
                if ([blocked containsObject:op]) continue;
                BOOL scroll=[op[@"act"] hasPrefix:@"SCROLL_"];
                BOOL defer=scroll ? [c[@"overflowDirections"] count] &&
                    ![c[@"overflowDirections"] containsObject:op[@"act"]] : [c[@"staticHeader"] boolValue];
                if (defer) [weak addObject:op]; else [strong addObject:op];
            }
        }
        [weak minusSet:strong];
        if (strong.count) [excluded addObjectsFromArray:weak.allObjects];
    }
    NSSet *masked = [NSSet setWithArray:excluded];
    NSMutableOrderedSet *retry = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *c in candidates) {
        if (c[@"navigationTabID"] || [self navigationCandidate:c]) continue;
        for (NSDictionary *op in [self availableOperations:@[c]]) {
            if ([masked containsObject:op]) continue;
            otherActions = YES;
            if (!self.nativePriorityEnabled) continue;
            NSString *pair = [self keyFor:op fingerprint:self.fingerprint];
            if (self.noEffects[pair] || self.transientRejections[pair])
                [retry addObject:op];
            else
                hasAlternative = YES;
        }
    }
    // Only adjust the forward model mask. Never mark the page exhausted
    // because of a first miss, and never use BACK or tabs as alternatives.
    self.deferredRetryCount = hasAlternative ? retry.count : 0;
    if (hasAlternative) [excluded addObjectsFromArray:retry.array];
    [excluded addObject:@{@"act":@"BACK"}];
    for (NSDictionary *candidate in candidates)
        if ([self navigationCandidate:candidate] || ((self.parentRoutes.count || (otherActions && self.protectingArrival)) && candidate[@"navigationTabID"]))
            [excluded addObjectsFromArray:[self availableOperations:@[candidate]]];
    return excluded;
}
- (NSArray *)exhaustedExitExclusionsForCandidates:(NSArray *)candidates {
    NSArray *initialBlocks=[self exclusionsForCandidates:candidates];
    NSDictionary *sheetDismiss=[self uniqueSheetDismissForCandidates:candidates blocked:initialBlocks];
    if(sheetDismiss) {
        NSMutableOrderedSet *mask=[NSMutableOrderedSet orderedSetWithArray:initialBlocks];
        for(NSDictionary *action in [self availableOperations:candidates]) if(![action isEqual:sheetDismiss]) [mask addObject:action];
        [mask addObject:@{@"act":@"BACK"}];
        self.selectingExhaustedExit=YES;
        return mask.array;
    }
    if (!self.parentRoutes.count) {
        NSArray *tabs = [self tabExclusions:candidates exhausted:YES];
        if (tabs) return tabs;
        for (NSDictionary *candidate in candidates)
            if ([candidate[@"navigationSelected"] boolValue]) return nil;
    }
    NSDictionary *back = @{@"act":@"BACK"};
    NSArray *blocks = initialBlocks;
    NSMutableArray *excluded = [blocks mutableCopy];
    BOOL hasExit = ![blocks containsObject:back];
    for (NSDictionary *candidate in candidates) {
        for (NSDictionary *action in [self availableOperations:@[candidate]]) {
            if ([self navigationCandidate:candidate] && [action[@"act"] isEqual:@"CLICK"])
                hasExit |= ![blocks containsObject:action];
            else [excluded addObject:action];
        }
    }
    self.selectingExhaustedExit = hasExit;
    return hasExit ? excluded : nil;
}
- (NSString *)exhaustionContextForCandidates:(NSArray *)candidates canGoBack:(BOOL)canGoBack {
    NSMutableSet *keys=[NSMutableSet set];
    for (NSDictionary *action in [self availableOperations:candidates]) [keys addObject:operationKey(action)];
    if (canGoBack) [keys addObject:operationKey(@{@"act":@"BACK"})];
    NSMutableString *context=[NSMutableString string];
    field(context,self.fingerprint);
    for (NSString *key in [[keys allObjects] sortedArrayUsingSelector:@selector(compare:)]) field(context,key);
    return digest(context);
}
- (BOOL)confirmExhaustion:(BOOL)exhausted atTime:(NSTimeInterval)time {
    return [self confirmExhaustion:exhausted atTime:time context:self.fingerprint];
}
- (BOOL)confirmExhaustion:(BOOL)exhausted atTime:(NSTimeInterval)time context:(NSString *)context {
    if (!exhausted) {
        self.exhaustionFingerprint = nil;
        self.exhaustionChecks = 0;
        return NO;
    }
    if (![self.exhaustionFingerprint isEqualToString:context]) {
        self.exhaustionFingerprint = context;
        self.exhaustionStarted = time;
        self.exhaustionChecks = 1;
        return NO;
    }
    return ++self.exhaustionChecks >= 3 && time - self.exhaustionStarted >= 2;
}
- (void)recordAction:(NSDictionary *)action executed:(BOOL)executed reason:(NSString *)reason {
    double elapsed = [action[@"elapsedSeconds"] doubleValue];
    if (isfinite(elapsed) && elapsed > 0 && ![action[@"act"] isEqual:@"NOP"]) {
        elapsed = MIN(elapsed, 20);
        self.recentActionSeconds = self.recentActionSeconds > 0 ? .75 * self.recentActionSeconds + .25 * elapsed : elapsed;
    }
    if (!executed || self.pending) self.regionalNoEffectStreak=0;
    self.pending = nil;
    self.actionExecuted = executed;
    self.scrollContinuation=nil;
    self.stalledRejectionCount = executed ? 0 : self.stalledRejectionCount + 1;
    NSDictionary *a = operation(action);
    if (!a)
        return;
    NSString *role=action[@"coveredRole"];
    if (self.adaptiveEnabled && !executed && !action[@"exitPostcondition"] &&
        [a[@"act"] isEqual:@"CLICK"] && ( [role isEqual:@"native_role"] || [role isEqual:@"inferred_label"])) {
        if (![role isEqual:self.coveredRole] || !self.coveredLocations) {
            self.coveredRole=role;
            self.coveredLocations=[NSMutableSet set];
        }
        [self.coveredLocations addObject:a];
    } else self.coveredLocations=nil;
    self.awaitingParent = self.selectingExhaustedExit && executed ? self.parentRoutes.lastObject : nil;
    if (self.selectedNavigationTab) ++self.navigationActions;
    if ([a[@"act"] isEqual:@"CLICK"]) {
        for (NSDictionary *candidate in self.currentCandidates) {
            NSString *tab = candidate[@"navigationTabID"];
            if (executed && self.rootVisible && !tab && [candidate[@"clickable"] boolValue] &&
                [operation(@{@"act":@"CLICK", @"pos":candidate[@"bounds"]}) isEqual:a])
                self.rootEntry = [self branchKey:candidate];
            if (tab && ![tab isEqual:self.selectedNavigationTab] &&
                [operation(@{@"act":@"CLICK", @"pos":candidate[@"bounds"]}) isEqual:a]) {
                if (self.regionScenes && executed) self.pendingTab = tab;
                self.navigationAttempts[tab] = @([self.navigationAttempts[tab] unsignedIntegerValue] + 1);
            }
        }
    }
    NSString *semantic=[self semanticKey:a candidates:self.currentCandidates];
    if(semantic)self.semanticAttempts[semantic]=@([self.semanticAttempts[semantic] unsignedIntegerValue]+1);
    NSString *pair = [self keyFor:a fingerprint:self.fingerprint];
    if (executed) {
        [self.transientRejections removeObjectForKey:pair];
        NSMutableDictionary *pending = [@{@"action" : a, @"before" : self.fingerprint,
            @"semantic":[self semanticOperation:a candidates:self.currentCandidates] ?: @""} mutableCopy];
        if (action[@"exitPostcondition"]) {
            pending[@"exitPostcondition"] = action[@"exitPostcondition"];
            pending[@"sourcePage"] = self.currentPageKey ?: @"";
            pending[@"expectedParent"] = self.parentRoutes.lastObject;
            pending[@"expectedTab"] = self.selectedNavigationTab;
            pending[@"sourceGesture"] = self.currentEscapeGesture ?: @"";
        }
        self.pending = pending;
    } else {
        // A rejected unblocked operation spends a finite attempt or removes a
        // candidate. Only repeated blocked/unsupported selections are a stall.
        if ([self.permanentBlocks containsObject:pair]) return;
        self.stalledRejectionCount = 0;
        if ([@[@"target_stale_or_not_hittable",@"no_hittable_target",@"query_timeout",@"group_timeout",@"snapshot_failed",@"lookup_incomplete",@"no_live_match"] containsObject:reason]) {
            NSUInteger failures = [self.transientRejections[pair] unsignedIntegerValue] + 1;
            self.transientRejections[pair] = @(failures);
            if (failures < 2) return;
        }
        [self.permanentBlocks addObject:[self keyFor:a fingerprint:self.fingerprint]];
        [self block:a fingerprint:self.fingerprint];
    }
}
- (NSArray *)availableOperations:(NSArray *)candidates {
    NSMutableArray *ops = [NSMutableArray array];
    for (id c in candidates) {
        if (![c isKindOfClass:NSDictionary.class])
            continue;
        NSMutableArray *directions = [NSMutableArray array];
        if ([c[@"scrollable"] boolValue]) {
            id declared = c[@"scrollDirections"];
            NSArray *requested = [declared isKindOfClass:NSArray.class]
                                     ? declared
                                     : @[ @"SCROLL_TOP_DOWN", @"SCROLL_BOTTOM_UP" ];
            for (id direction in requested)
                if ([@[ @"SCROLL_TOP_DOWN", @"SCROLL_BOTTOM_UP", @"SCROLL_LEFT_RIGHT", @"SCROLL_RIGHT_LEFT" ]
                        containsObject:direction])
                    [directions addObject:direction];
        }
        NSArray *acts = directions;
        if ([c[@"clickable"] boolValue])
            acts = [acts arrayByAddingObject:@"CLICK"];
        for (NSString *act in acts) {
            NSDictionary *a = operation(@{@"act" : act, @"pos" : c[@"bounds"] ?: @[]});
            if (a)
                [ops addObject:a];
        }
    }
    return ops;
}
- (NSArray<NSDictionary *> *)exclusionsForCandidates:(NSArray<NSDictionary *> *)candidates {
    NSDictionary *page = self.blocked[self.fingerprint];
    NSMutableArray *out = [NSMutableArray array];
    // Temporary only. A covered sibling is not a permanent rejection.
    if (self.adaptiveEnabled && self.coveredLocations.count>=3) {
        NSMutableSet *covered=[NSMutableSet set], *protected=[NSMutableSet set];
        for (NSDictionary *c in candidates) {
            if (![c[@"clickable"] boolValue]) continue;
            NSDictionary *op=operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]});
            if (!op) continue;
            if (c[@"navigationTabID"] || [self navigationCandidate:c] || ![c[@"recognition"] isEqual:self.coveredRole])
                [protected addObject:op];
            else [covered addObject:op];
        }
        [covered minusSet:protected];
        [out addObjectsFromArray:covered.allObjects];
    }
    for (NSString *key in [[page allKeys] sortedArrayUsingSelector:@selector(compare:)])
        [out addObject:page[key]];
    for(NSDictionary *a in [self availableOperations:candidates])
        if([self.semanticNoEffects[[self semanticOperation:a candidates:candidates] ?: @""] unsignedIntegerValue]>=2 && ![out containsObject:a])[out addObject:a];
    for (NSDictionary *candidate in candidates) {
        BOOL cooling = self.rootVisible && !candidate[@"navigationTabID"] &&
            [self.branchCooldowns[[self branchKey:candidate]] doubleValue] > self.observationTime;
        if (!cooling && ![self isDeferredCandidate:candidate]) continue;
        NSDictionary *click = operation(@{@"act":@"CLICK", @"pos":candidate[@"bounds"] ?: @[]});
        if (click) [out addObject:click];
    }
    if (self.adaptiveEnabled) {
        NSMutableSet *weak=[NSMutableSet set], *strong=[NSMutableSet set];
        for (NSDictionary *c in candidates) {
            if (![c[@"clickable"] boolValue]) continue;
            NSDictionary *tap=operation(@{@"act":@"CLICK",@"pos":c[@"bounds"] ?: @[]});
            if (!tap) continue;
            if ([c[@"recognition"] isEqual:@"inferred_label"] && !c[@"navigationTabID"] &&
                ![self navigationCandidate:c] && ![c[@"editable"] boolValue]) {
                NSString *pair=[self keyFor:tap fingerprint:self.fingerprint];
                if (self.noEffects[pair] || self.transientRejections[pair] || [c[@"staticHeader"] boolValue])
                    [weak addObject:tap];
            } else [strong addObject:tap];
        }
        [weak minusSet:strong];
        for (NSDictionary *op in weak) if (![out containsObject:op]) [out addObject:op];
    }
    // On a stable viewport, one unsuccessful exploratory swipe is enough
    // to stop probing unsupported axes. Keep any direction with geometric
    // evidence and every previously productive direction eligible.
    if (self.adaptiveEnabled) {
        NSMutableSet *missed=[NSMutableSet set], *supported=[NSMutableSet set];
        for (NSDictionary *c in candidates) {
            if (![c[@"scrollable"] boolValue]) continue;
            for (NSDictionary *op in [self availableOperations:@[c]]) {
                if (![op[@"act"] hasPrefix:@"SCROLL_"]) continue;
                NSString *key=[self keyFor:op fingerprint:self.fingerprint];
                if (self.noEffects[key]) [missed addObject:op[@"pos"]];
                if ([c[@"overflowDirections"] containsObject:op[@"act"]] || [self.effectiveRoutes containsObject:key])
                    [supported addObject:op];
            }
        }
        if (missed.count) for (NSDictionary *op in [self availableOperations:candidates]) {
            if (![op[@"act"] hasPrefix:@"SCROLL_"] || ![missed containsObject:op[@"pos"]]) continue;
            if (![supported containsObject:op] && ![out containsObject:op]) [out addObject:op];
        }
    }
    // XML class controls the core action pool; enforce the declared native axes
    // again here so unsupported directions cannot consume real gestures.
    NSMutableSet *keys = [NSMutableSet set];
    for (NSDictionary *entry in out) [keys addObject:operationKey(entry)];
    for (NSDictionary *candidate in candidates) {
        if (![candidate[@"scrollable"] boolValue] ||
            ![candidate[@"scrollDirections"] isKindOfClass:NSArray.class]) continue;
        for (NSString *direction in @[@"SCROLL_TOP_DOWN",@"SCROLL_BOTTOM_UP",@"SCROLL_LEFT_RIGHT",@"SCROLL_RIGHT_LEFT"]) {
            if ([candidate[@"scrollDirections"] containsObject:direction]) continue;
            NSDictionary *entry=operation(@{@"act":direction,@"pos":candidate[@"bounds"] ?: @[]});
            if (entry && ![keys containsObject:operationKey(entry)]) {
                [out addObject:entry]; [keys addObject:operationKey(entry)];
            }
        }
    }
    return out;
}
- (BOOL)hasAvailableActionForCandidates:(NSArray *)candidates canGoBack:(BOOL)canGoBack {
    NSMutableArray *ops = [[self availableOperations:candidates] mutableCopy];
    if (canGoBack)
        [ops addObject:@{@"act" : @"BACK"}];
    for (NSDictionary *a in ops)
        if (!self.blocked[self.fingerprint][operationKey(a)])
            return YES;
    return NO;
}
- (NSUInteger)beginNextPassForCandidates:(NSArray *)candidates canGoBack:(BOOL)canGoBack {
    if (!self.discoveriesSincePass) return 0;
    BOOL currentExit = NO;
    NSMutableArray *current=[[self availableOperations:candidates] mutableCopy];
    if (canGoBack) [current addObject:@{@"act":@"BACK"}];
    for (NSDictionary *action in current)
        if (self.blocked[self.fingerprint][operationKey(action)] &&
            ![self.permanentBlocks containsObject:[self keyFor:action fingerprint:self.fingerprint]]) currentExit = YES;
    if (!currentExit) return 0; // Reopening another page cannot escape this context.
    NSUInteger reopened = 0;
    for (NSString *fp in self.blocked.allKeys) {
        NSMutableDictionary *page = self.blocked[fp];
        for (NSString *key in page.allKeys) {
            if (![self.permanentBlocks containsObject:[self keyFor:page[key] fingerprint:fp]]) {
                [page removeObjectForKey:key];
                reopened++;
            }
        }
    }
    if (reopened) {
        self.discoveriesSincePass = 0;
        [self.transitions removeAllObjects];
        [self confirmExhaustion:NO atTime:0];
    }
    return reopened;
}
- (void)observeRecoveryProgress:(NSString *)transition atTime:(NSTimeInterval)now {
    if (!transition.length) return;
    if (!self.recoveryTransitions) self.recoveryTransitions = [NSMutableSet set];
    if (self.recoveryTransitions.count < 4096 && ![self.recoveryTransitions containsObject:transition]) {
        [self.recoveryTransitions addObject:transition];
        if (self.recoveryFailures) ++self.novelArrivalsAfterRecovery;
    }
    [self recoveryFailuresAtTime:now];
}
- (BOOL)observeConfirmedRoute:(NSString *)transition scene:(NSString *)scene atTime:(NSTimeInterval)now {
    if (!transition.length || !scene.length) return NO;
    [self observeRecoveryProgress:transition atTime:now];
    if (!self.recoveryFailures || now < self.lastRecoveryAt) return NO;
    // Coverage can saturate. Keep a bounded sample of actual destinations,
    // excluding returns, idle time, and interruptions between arrivals.
    if (!self.routeScenes.count || now <= self.lastRouteAt || now-self.lastRouteAt > 45) {
        self.routeScenes = [NSMutableArray arrayWithCapacity:32];
        self.routeTimes = [NSMutableArray arrayWithCapacity:32];
    }
    self.lastRouteAt = now;
    if (self.routeScenes.count == 32) {
        [self.routeScenes removeObjectAtIndex:0];
        [self.routeTimes removeObjectAtIndex:0];
    }
    [self.routeTimes addObject:@(now)];
    [self.routeScenes addObject:scene];
    NSUInteger n = self.routeScenes.count;
    if (n < 16 || now-self.routeTimes.firstObject.doubleValue < 90) return NO;
    NSArray *recent = [self.routeScenes subarrayWithRange:NSMakeRange(n-8,8)];
    if ([NSSet setWithArray:recent].count < 6) return NO;
    // Replaying a fixed tour must not buy another relaunch.
    for (NSUInteger period=2; period<=MIN(16,n/2); ++period) {
        NSUInteger j=n-MAX(period,8);
        while (j<n && [self.routeScenes[j] isEqual:self.routeScenes[j-period]]) ++j;
        if (j==n) return NO;
    }
    self.recoveryFailures = 0;
    return YES;
}
- (void)recordRecoveryAtTime:(NSTimeInterval)now {
    [self.routeScenes removeAllObjects];
    [self.routeTimes removeAllObjects];
    ++self.recoveryFailures;
    self.novelArrivalsAfterRecovery = 0;
    self.lastRecoveryAt = now;
}
- (NSUInteger)recoveryFailuresAtTime:(NSTimeInterval)now {
    // Novel arrivals have a separate fast path. Time alone never qualifies.
    if (self.recoveryFailures && self.novelArrivalsAfterRecovery >= 2 && now - self.lastRecoveryAt >= 30)
        self.recoveryFailures = 0;
    return self.recoveryFailures;
}
- (void)discardInterruptedAction {
    self.coveredLocations=nil;
    self.pending=nil;
    self.pendingTab=nil;
    self.actionExecuted=NO;
    self.awaitingParent=nil;
    self.selectingExhaustedExit=NO;
    self.scrollContinuation=nil;
    self.regionalNoEffectStreak=0;
    [self confirmExhaustion:NO atTime:0];
}
- (void)clearPending {
    [self discardInterruptedAction];
    self.exitLayerAdvanced = NO;
    self.pendingTab = nil;
    self.protectingArrival = NO;
    self.regionScenes = nil;
    self.actionExecuted = NO;
    self.regionalNoEffectStreak=0;
    self.regionalExitFailures=0;
    self.leavingRegion = NO;
    self.awaitingParent = nil;
    [self.parentRoutes removeAllObjects];
    [self.deferredEntries removeAllObjects];
    self.selectingExhaustedExit = NO;
    self.pending = nil;
    self.stalledRejectionCount = 0;
    // Recovery starts a fresh observation window even when launch returns to
    // exactly the same tree. Keep action blocks to avoid replaying dead ends.
    [self confirmExhaustion:NO atTime:0];
}
@end

// Replay observed graph destinations with novelty disabled. No device actions.
#import "FBExplorationGuard.h"
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        NSISO8601DateFormatter *format = [NSISO8601DateFormatter new];
        for (int i=1; i<argc; i++) @autoreleasepool {
            FBExplorationGuard *guard = [FBExplorationGuard new];
            NSString *log = [NSString stringWithContentsOfFile:@(argv[i]) encoding:NSUTF8StringEncoding error:nil];
            if (!log.length) return 2;
            int resets=0, recoveries=0, arrivals=0;
            [guard observeRecoveryProgress:@"known" atTime:0];
            for (NSString *line in [log componentsSeparatedByString:@"\n"]) @autoreleasepool {
                if (!line.length) continue;
                NSDictionary *event = [NSJSONSerialization JSONObjectWithData:[line dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                if (!event) return 2;
                BOOL restart = [event[@"kind"] isEqual:@"recovery"];
                if (!restart && ![event[@"confirmedEntry"] length]) continue;
                NSDate *date = [format dateFromString:event[@"timestamp"]];
                if (!date) return 2;
                if (restart) {
                    [guard recordRecoveryAtTime:date.timeIntervalSince1970];
                    recoveries++;
                } else {
                    arrivals++;
                    resets += [guard observeConfirmedRoute:@"known" scene:event[@"scene"] atTime:date.timeIntervalSince1970];
                }
            }
            printf("%s arrivals=%d recoveries=%d sustained=%d\n",argv[i],arrivals,recoveries,resets);
        }
    }
    return 0;
}

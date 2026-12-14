#import <Cocoa/Cocoa.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>

// MARK: - Data Models

@interface CompactionEvent : NSObject
@property (nonatomic, strong) NSDate *timestamp;
@property (nonatomic, assign) NSInteger windowNumber;
@property (nonatomic, assign) NSInteger preInputTokens;
@end
@implementation CompactionEvent
@end

@interface TurnSpeed : NSObject
@property (nonatomic, strong) NSDate *timestamp;
@property (nonatomic, assign) NSInteger outputTokens;
@property (nonatomic, assign) NSInteger reasoningTokens;
@property (nonatomic, assign) double durationSec;
@property (nonatomic, assign) double waitSec;
@property (nonatomic, assign) BOOL isPureWriteSegment;
- (double)tokensPerSec;
@end
@implementation TurnSpeed
- (double)tokensPerSec {
    return (self.durationSec > 0.0) ? ((double)self.outputTokens / self.durationSec) : 0.0;
}
@end

typedef NS_ENUM(NSInteger, CodexTaskState) {
    CodexTaskStateIdle = 0,
    CodexTaskStateRunning = 1,
    CodexTaskStateCompleted = 2,
};

@interface SessionSummary : NSObject
@property (nonatomic, copy) NSString *sessionId;
@property (nonatomic, copy) NSString *threadName;
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic, strong) NSDate *modifiedAt;
@property (nonatomic, copy) NSString *projectName;
@property (nonatomic, copy) NSString *modelName;
@property (nonatomic, assign) NSInteger contextWindow;
@property (nonatomic, assign) NSInteger inputTokens;
@property (nonatomic, assign) NSInteger cachedInputTokens;
@property (nonatomic, assign) NSInteger totalTokens;
@property (nonatomic, strong) NSArray<CompactionEvent *> *compactions;
@property (nonatomic, assign) NSInteger maxWindowNumber;
@property (nonatomic, strong) NSArray<TurnSpeed *> *speeds;
@property (nonatomic, strong) NSNumber *rateLimitUsedPercent;
@property (nonatomic, assign) CodexTaskState taskState;
@property (nonatomic, assign) BOOL isInternalSubagent;
@property (nonatomic, assign) unsigned long long fileSize;

- (NSString *)shortId;
- (NSString *)displayTitle;
- (NSInteger)compactionCount;
- (NSNumber *)contextPercent;
- (NSNumber *)cacheHitPercent;
- (TurnSpeed *)latestSpeed;
- (NSNumber *)avgRecentPureSpeed;
- (NSNumber *)avgRecentEndToEndSpeed;
@end

@implementation SessionSummary
- (NSString *)shortId {
    if (self.sessionId.length >= 8) {
        return [self.sessionId substringToIndex:8];
    }
    return self.sessionId.length > 0 ? self.sessionId : @"unknown";
}
- (NSString *)displayTitle {
    if (self.threadName.length > 0) return self.threadName;
    return [NSString stringWithFormat:@"#%@", [self shortId]];
}
- (NSInteger)compactionCount {
    return MAX((NSInteger)self.compactions.count, self.maxWindowNumber);
}
- (NSNumber *)contextPercent {
    if (self.contextWindow <= 0 || self.inputTokens <= 0) return nil;
    double pct = MIN(100.0, (double)self.inputTokens / (double)self.contextWindow * 100.0);
    return @(pct);
}
- (NSNumber *)cacheHitPercent {
    if (self.inputTokens <= 0) return nil;
    double pct = MIN(100.0, (double)self.cachedInputTokens / (double)self.inputTokens * 100.0);
    return @(pct);
}
- (TurnSpeed *)latestSpeed {
    // Prefer the latest pure-write turn if available, otherwise fallback to latest turn
    for (NSInteger i = (NSInteger)self.speeds.count - 1; i >= 0; i--) {
        if (self.speeds[(NSUInteger)i].isPureWriteSegment) {
            return self.speeds[(NSUInteger)i];
        }
    }
    return self.speeds.lastObject;
}
- (NSNumber *)avgRecentPureSpeed {
    NSInteger totalOut = 0;
    double totalSec = 0.0;
    NSInteger count = 0;
    for (NSInteger i = (NSInteger)self.speeds.count - 1; i >= 0 && count < 5; i--) {
        TurnSpeed *t = self.speeds[(NSUInteger)i];
        if (!t.isPureWriteSegment) continue;
        totalOut += t.outputTokens;
        totalSec += t.durationSec;
        count++;
    }
    if (count == 0 || totalSec <= 0.0) return nil;
    return @((double)totalOut / totalSec);
}
- (NSNumber *)avgRecentEndToEndSpeed {
    NSInteger totalOut = 0;
    double totalSec = 0.0;
    NSInteger count = 0;
    for (NSInteger i = (NSInteger)self.speeds.count - 1; i >= 0 && count < 5; i--) {
        TurnSpeed *t = self.speeds[(NSUInteger)i];
        if (t.isPureWriteSegment) continue;
        totalOut += t.outputTokens;
        totalSec += t.durationSec;
        count++;
    }
    if (count == 0 || totalSec <= 0.0) return nil;
    return @((double)totalOut / totalSec);
}
@end

// MARK: - Formatting Helpers

static NSISO8601DateFormatter *IsoFracFormatter(void) {
    static NSISO8601DateFormatter *f = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        f = [[NSISO8601DateFormatter alloc] init];
        f.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    });
    return f;
}

static NSISO8601DateFormatter *IsoPlainFormatter(void) {
    static NSISO8601DateFormatter *f = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        f = [[NSISO8601DateFormatter alloc] init];
        f.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    });
    return f;
}

static NSDateFormatter *LocalTimeFormatter(void) {
    static NSDateFormatter *f = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        f = [[NSDateFormatter alloc] init];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        f.dateFormat = @"HH:mm:ss";
    });
    return f;
}

static NSDateFormatter *LocalShortDateTimeFormatter(void) {
    static NSDateFormatter *f = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        f = [[NSDateFormatter alloc] init];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
        f.dateFormat = @"MM-dd HH:mm";
    });
    return f;
}

static NSDate *ParseISODate(id val) {
    if (![val isKindOfClass:[NSString class]]) return nil;
    NSString *s = (NSString *)val;
    if (s.length == 0) return nil;
    NSDate *d = [IsoFracFormatter() dateFromString:s];
    if (!d) d = [IsoPlainFormatter() dateFromString:s];
    return d;
}

static NSString *FormatTokens(NSInteger count) {
    if (count >= 1000000) {
        return [NSString stringWithFormat:@"%.2fM", (double)count / 1000000.0];
    } else if (count >= 1000) {
        return [NSString stringWithFormat:@"%.1fk", (double)count / 1000.0];
    }
    return [NSString stringWithFormat:@"%ld", (long)count];
}

static NSInteger DictInt(NSDictionary *dict, NSString *key) {
    id val = dict[key];
    return [val isKindOfClass:[NSNumber class]] ? [(NSNumber *)val integerValue] : 0;
}

static NSString *TruncateTitle(NSString *str, NSUInteger maxLen) {
    if (str.length <= maxLen) return str;
    return [[str substringToIndex:maxLen] stringByAppendingString:@"…"];
}

// MARK: - Codex Log Parser

@interface CodexLogParser : NSObject
@property (nonatomic, strong) NSURL *sessionsDir;
@property (nonatomic, strong) NSURL *sessionIndexURL;
@property (nonatomic, strong) NSDate *indexMtime;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *threadNamesById;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SessionSummary *> *cache;
- (NSArray<SessionSummary *> *)loadRecentSessions:(NSUInteger)limit;
@end

@implementation CodexLogParser

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURL *home = [NSFileManager defaultManager].homeDirectoryForCurrentUser;
        _sessionsDir = [home URLByAppendingPathComponent:@".codex/sessions" isDirectory:YES];
        _sessionIndexURL = [home URLByAppendingPathComponent:@".codex/session_index.jsonl"];
        _threadNamesById = @{};
        _cache = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)reloadSessionIndexIfNeeded {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:self.sessionIndexURL.path error:nil];
    NSDate *mtime = attrs[NSFileModificationDate];
    if (!mtime) return;
    if (self.indexMtime && [self.indexMtime isEqualToDate:mtime]) return;

    NSString *content = [NSString stringWithContentsOfURL:self.sessionIndexURL encoding:NSUTF8StringEncoding error:nil];
    if (!content) return;

    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *line in lines) {
        if (line.length == 0) continue;
        @autoreleasepool {
            NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
            if (!d) continue;
            id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
            if (![obj isKindOfClass:[NSDictionary class]]) continue;
            NSString *sid = [obj[@"id"] isKindOfClass:[NSString class]] ? obj[@"id"] : nil;
            NSString *tname = [obj[@"thread_name"] isKindOfClass:[NSString class]] ? obj[@"thread_name"] : nil;
            if (sid.length > 0 && tname.length > 0) {
                map[sid] = tname;
            }
        }
    }
    self.threadNamesById = map;
    self.indexMtime = mtime;
}

- (NSArray<SessionSummary *> *)loadRecentSessions:(NSUInteger)limit {
    [self reloadSessionIndexIfNeeded];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:self.sessionsDir.path]) {
        return @[];
    }

    NSArray<NSURLResourceKey> *keys = @[NSURLContentModificationDateKey, NSURLFileSizeKey, NSURLIsRegularFileKey];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtURL:self.sessionsDir
                                 includingPropertiesForKeys:keys
                                                    options:NSDirectoryEnumerationSkipsHiddenFiles
                                               errorHandler:nil];

    NSMutableArray<NSDictionary *> *files = [NSMutableArray array];
    for (NSURL *fileURL in enumerator) {
        if (![fileURL.pathExtension isEqualToString:@"jsonl"]) continue;
        NSDictionary *vals = [fileURL resourceValuesForKeys:keys error:nil];
        if (![vals[NSURLIsRegularFileKey] boolValue]) continue;
        NSDate *mtime = vals[NSURLContentModificationDateKey];
        NSNumber *sizeNum = vals[NSURLFileSizeKey];
        if (!mtime) continue;
        [files addObject:@{
            @"url": fileURL,
            @"mtime": mtime,
            @"size": sizeNum ?: @(0)
        }];
    }

    [files sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(NSDate *)b[@"mtime"] compare:(NSDate *)a[@"mtime"]];
    }];

    NSUInteger scanLimit = MIN((NSUInteger)30, files.count);
    NSMutableArray<SessionSummary *> *summaries = [NSMutableArray arrayWithCapacity:limit];
    for (NSUInteger i = 0; i < scanLimit && summaries.count < limit; i++) {
        NSDictionary *entry = files[i];
        SessionSummary *s = [self parseFileURL:entry[@"url"]
                                         mtime:entry[@"mtime"]
                                          size:[entry[@"size"] unsignedLongLongValue]];
        if (s && !s.isInternalSubagent) {
            [summaries addObject:s];
        }
    }
    return summaries;
}

- (SessionSummary *)parseFileURL:(NSURL *)url mtime:(NSDate *)mtime size:(unsigned long long)size {
    NSString *path = url.path;
    SessionSummary *cached = self.cache[path];
    if (cached && [cached.modifiedAt isEqualToDate:mtime] && cached.fileSize == size) {
        // Refresh thread name if session_index.jsonl updated
        if (cached.sessionId.length > 0 && self.threadNamesById[cached.sessionId]) {
            cached.threadName = self.threadNamesById[cached.sessionId];
        }
        if (cached.taskState == CodexTaskStateRunning && [[NSDate date] timeIntervalSinceDate:mtime] > 600.0) {
            cached.taskState = CodexTaskStateCompleted;
        }
        return cached;
    }

    NSString *sessionId = @"";
    NSString *projectName = @"未知项目";
    NSString *modelName = @"Codex";
    NSInteger contextWindow = 0;
    NSInteger inputTokens = 0;
    NSInteger cachedInputTokens = 0;
    NSInteger totalTokens = 0;
    NSMutableArray<CompactionEvent *> *compactions = [NSMutableArray array];
    NSInteger maxWindowNumber = 0;
    NSMutableArray<TurnSpeed *> *speeds = [NSMutableArray array];
    NSNumber *rateLimitUsedPercent = nil;

    NSDate *pendingStartTime = nil;
    NSDate *firstReasoningEndTime = nil;
    NSDate *lastModelOutputTime = nil;
    BOOL inAssistantGeneration = NO;
    CodexTaskState taskState = CodexTaskStateIdle;
    BOOL isInternalSubagent = NO;

    NSString *content = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    if (content) {
        NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        for (NSString *line in lines) {
            if (line.length == 0) continue;
            @autoreleasepool {
                NSData *lineData = [line dataUsingEncoding:NSUTF8StringEncoding];
                if (!lineData) continue;
                id rawObj = [NSJSONSerialization JSONObjectWithData:lineData options:0 error:nil];
                if (![rawObj isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *obj = (NSDictionary *)rawObj;

                NSString *type = [obj[@"type"] isKindOfClass:[NSString class]] ? obj[@"type"] : nil;
                if (!type) continue;

                NSDate *ts = ParseISODate(obj[@"timestamp"]);
                NSDictionary *payload = [obj[@"payload"] isKindOfClass:[NSDictionary class]] ? obj[@"payload"] : nil;
                NSString *payloadType = [payload[@"type"] isKindOfClass:[NSString class]] ? payload[@"type"] : nil;

                if ([type isEqualToString:@"session_meta"]) {
                    NSString *sid = [payload[@"id"] isKindOfClass:[NSString class]] ? payload[@"id"] : nil;
                    if (sid.length == 0 && [payload[@"session_id"] isKindOfClass:[NSString class]]) {
                        sid = payload[@"session_id"];
                    }
                    if (sid.length > 0) sessionId = sid;
                    id srcObj = payload[@"source"];
                    if ([srcObj isKindOfClass:[NSDictionary class]] && [(NSDictionary *)srcObj objectForKey:@"subagent"] != nil) {
                        isInternalSubagent = YES;
                    }
                    NSString *cwd = [payload[@"cwd"] isKindOfClass:[NSString class]] ? payload[@"cwd"] : nil;
                    if (cwd.length > 0) projectName = cwd.lastPathComponent;
                    NSInteger cw = DictInt(payload, @"context_window");
                    if (cw > 0) contextWindow = cw;

                } else if ([type isEqualToString:@"compacted"]) {
                    NSInteger winNum = DictInt(payload, @"window_number");
                    if (winNum > maxWindowNumber) maxWindowNumber = winNum;
                    NSInteger preIn = 0;
                    NSDictionary *latestRec = [payload[@"latest_token_usage_record"] isKindOfClass:[NSDictionary class]] ? payload[@"latest_token_usage_record"] : nil;
                    NSDictionary *usage = [latestRec[@"usage"] isKindOfClass:[NSDictionary class]] ? latestRec[@"usage"] : nil;
                    if (usage) preIn = DictInt(usage, @"input_tokens");
                    if (ts) {
                        CompactionEvent *ev = [[CompactionEvent alloc] init];
                        ev.timestamp = ts;
                        ev.windowNumber = winNum;
                        ev.preInputTokens = preIn;
                        [compactions addObject:ev];
                        pendingStartTime = ts;
                        firstReasoningEndTime = nil;
                        lastModelOutputTime = nil;
                        inAssistantGeneration = NO;
                    }

                } else if ([type isEqualToString:@"world_state"]) {
                    if (!inAssistantGeneration && ts) pendingStartTime = ts;

                } else if ([type isEqualToString:@"response_item"]) {
                    if ([payloadType isEqualToString:@"message"]) {
                        NSString *role = [payload[@"role"] isKindOfClass:[NSString class]] ? payload[@"role"] : nil;
                        if ([role isEqualToString:@"user"]) {
                            if (ts) {
                                pendingStartTime = ts;
                                firstReasoningEndTime = nil;
                                lastModelOutputTime = nil;
                                inAssistantGeneration = NO;
                            }
                        } else if ([role isEqualToString:@"assistant"]) {
                            inAssistantGeneration = YES;
                            if (ts) lastModelOutputTime = ts;
                        }
                    } else if ([payloadType isEqualToString:@"custom_tool_call_output"] ||
                               [payloadType isEqualToString:@"function_call_output"]) {
                        if (ts) {
                            pendingStartTime = ts;
                            firstReasoningEndTime = nil;
                            lastModelOutputTime = nil;
                            inAssistantGeneration = NO;
                        }
                    } else if ([payloadType isEqualToString:@"reasoning"]) {
                        inAssistantGeneration = YES;
                        if (ts) {
                            if (!firstReasoningEndTime) firstReasoningEndTime = ts;
                            lastModelOutputTime = ts;
                        }
                    } else if ([payloadType isEqualToString:@"custom_tool_call"] ||
                               [payloadType isEqualToString:@"function_call"]) {
                        inAssistantGeneration = YES;
                        if (ts) lastModelOutputTime = ts;
                    }

                } else if ([type isEqualToString:@"event_msg"]) {
                    if ([payloadType isEqualToString:@"task_started"]) {
                        taskState = CodexTaskStateRunning;
                        if (ts) {
                            pendingStartTime = ts;
                            firstReasoningEndTime = nil;
                            lastModelOutputTime = nil;
                            inAssistantGeneration = NO;
                        }
                    } else if ([payloadType isEqualToString:@"task_complete"] ||
                               [payloadType isEqualToString:@"turn_aborted"]) {
                        taskState = CodexTaskStateCompleted;
                    } else if ([payloadType isEqualToString:@"token_count"]) {
                        NSDictionary *info = [payload[@"info"] isKindOfClass:[NSDictionary class]] ? payload[@"info"] : nil;
                        if (info) {
                            NSInteger cw = DictInt(info, @"model_context_window");
                            if (cw > 0) contextWindow = cw;
                            NSDictionary *lastUsage = [info[@"last_token_usage"] isKindOfClass:[NSDictionary class]] ? info[@"last_token_usage"] : nil;
                            if (lastUsage) {
                                NSInteger inp = DictInt(lastUsage, @"input_tokens");
                                if (inp > 0) inputTokens = inp;
                                cachedInputTokens = DictInt(lastUsage, @"cached_input_tokens");
                            }
                            NSDictionary *totUsage = [info[@"total_token_usage"] isKindOfClass:[NSDictionary class]] ? info[@"total_token_usage"] : nil;
                            if (totUsage) totalTokens = DictInt(totUsage, @"total_tokens");
                        }
                        NSDictionary *rl = [payload[@"rate_limits"] isKindOfClass:[NSDictionary class]] ? payload[@"rate_limits"] : nil;
                        NSDictionary *primary = [rl[@"primary"] isKindOfClass:[NSDictionary class]] ? rl[@"primary"] : nil;
                        if ([primary[@"used_percent"] isKindOfClass:[NSNumber class]]) {
                            rateLimitUsedPercent = primary[@"used_percent"];
                        }
                    }

                } else if ([type isEqualToString:@"token_usage_record"]) {
                    NSString *m = [payload[@"model"] isKindOfClass:[NSString class]] ? payload[@"model"] : nil;
                    if (m.length > 0) modelName = m;
                    NSDictionary *usage = [payload[@"usage"] isKindOfClass:[NSDictionary class]] ? payload[@"usage"] : nil;
                    if (usage) {
                        NSInteger outTok = DictInt(usage, @"output_tokens");
                        NSInteger reasonTok = DictInt(usage, @"reasoning_output_tokens");
                        NSInteger inp = DictInt(usage, @"input_tokens");
                        if (inp > 0) inputTokens = inp;
                        cachedInputTokens = DictInt(usage, @"cached_input_tokens");

                        // 1) Skip tiny housekeeping tool-call turns (< 40 output tokens)
                        // 2) End timer at last model output event (excluding post-call local command execution)
                        // 3) If reasoning was tiny (< 20% of output) and followed by a clear write phase,
                        //    isolate the pure writing phase to exclude server queue / TTFT wait
                        if (ts && outTok >= 40 && pendingStartTime) {
                            NSDate *endTime = (lastModelOutputTime && [lastModelOutputTime timeIntervalSinceDate:pendingStartTime] > 0.05)
                                ? lastModelOutputTime
                                : ts;
                            double totalDur = [endTime timeIntervalSinceDate:pendingStartTime];
                            if (totalDur >= 0.05 && totalDur <= 600.0) {
                                NSInteger effectiveTokens = outTok;
                                double effectiveDur = totalDur;
                                double waitSec = 0.0;
                                BOOL pureWrite = NO;

                                if (firstReasoningEndTime &&
                                    [endTime timeIntervalSinceDate:firstReasoningEndTime] >= 0.5 &&
                                    reasonTok >= 0 &&
                                    (outTok - reasonTok) >= 40 &&
                                    ((double)reasonTok / (double)outTok) < 0.20) {
                                    double writeDur = [endTime timeIntervalSinceDate:firstReasoningEndTime];
                                    double preWait = [firstReasoningEndTime timeIntervalSinceDate:pendingStartTime];
                                    if (preWait > 1.0 && writeDur >= 0.5) {
                                        effectiveTokens = outTok - reasonTok;
                                        effectiveDur = writeDur;
                                        waitSec = preWait;
                                        pureWrite = YES;
                                    }
                                }

                                TurnSpeed *sp = [[TurnSpeed alloc] init];
                                sp.timestamp = endTime;
                                sp.outputTokens = effectiveTokens;
                                sp.reasoningTokens = reasonTok;
                                sp.durationSec = effectiveDur;
                                sp.waitSec = waitSec;
                                sp.isPureWriteSegment = pureWrite;
                                [speeds addObject:sp];
                            }
                        }
                    }
                    if (ts) pendingStartTime = ts;
                    firstReasoningEndTime = nil;
                    lastModelOutputTime = nil;
                    inAssistantGeneration = NO;
                }
            }
        }
    }

    // Guard against stale crashed sessions that never wrote task_complete (> 10 min idle)
    if (taskState == CodexTaskStateRunning && [[NSDate date] timeIntervalSinceDate:mtime] > 600.0) {
        taskState = CodexTaskStateCompleted;
    }

    NSString *resolvedThreadName = (sessionId.length > 0) ? (self.threadNamesById[sessionId] ?: @"") : @"";
    if ([resolvedThreadName isEqualToString:@"Guardian review"]) {
        isInternalSubagent = YES;
    }

    SessionSummary *summary = [[SessionSummary alloc] init];
    summary.sessionId = sessionId;
    summary.threadName = resolvedThreadName;
    summary.filePath = path;
    summary.fileName = url.lastPathComponent;
    summary.modifiedAt = mtime;
    summary.fileSize = size;
    summary.projectName = projectName;
    summary.modelName = modelName;
    summary.contextWindow = contextWindow;
    summary.inputTokens = inputTokens;
    summary.cachedInputTokens = cachedInputTokens;
    summary.totalTokens = totalTokens;
    summary.compactions = compactions;
    summary.maxWindowNumber = maxWindowNumber;
    summary.speeds = speeds;
    summary.rateLimitUsedPercent = rateLimitUsedPercent;
    summary.taskState = taskState;
    summary.isInternalSubagent = isInternalSubagent;

    self.cache[path] = summary;
    return summary;
}

@end

// MARK: - Custom Notch Panel & Views

@interface NotchPanel : NSPanel
@end
@implementation NotchPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface ProgressBarView : NSView
@property (nonatomic, assign) double progress;
@property (nonatomic, strong) NSColor *fillColor;
@end

@implementation ProgressBarView
- (void)drawRect:(NSRect)dirtyRect {
    NSRect bounds = self.bounds;
    CGFloat radius = bounds.size.height / 2.0;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius];
    [[NSColor colorWithWhite:1.0 alpha:0.14] setFill];
    [bg fill];

    double clamped = MAX(0.0, MIN(1.0, self.progress));
    if (clamped > 0.005) {
        NSRect fillRect = NSMakeRect(0, 0, MAX(bounds.size.height, bounds.size.width * clamped), bounds.size.height);
        NSBezierPath *fg = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:radius yRadius:radius];
        [(self.fillColor ?: [NSColor systemGreenColor]) setFill];
        [fg fill];
    }
}
@end

@interface NotchContainerView : NSView
@property (nonatomic, assign) BOOL expanded;
@end

@implementation NotchContainerView

- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    CGFloat r = self.expanded ? 18.0 : 12.0;

    // Draw a clean black pill hugging the screen top (notch style)
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:NSMakePoint(0, b.size.height)];
    [path lineToPoint:NSMakePoint(0, r)];
    [path appendBezierPathWithArcFromPoint:NSMakePoint(0, 0) toPoint:NSMakePoint(r, 0) radius:r];
    [path lineToPoint:NSMakePoint(b.size.width - r, 0)];
    [path appendBezierPathWithArcFromPoint:NSMakePoint(b.size.width, 0) toPoint:NSMakePoint(b.size.width, r) radius:r];
    [path lineToPoint:NSMakePoint(b.size.width, b.size.height)];
    [path closePath];

    [[NSColor colorWithCalibratedRed:0.04 green:0.04 blue:0.05 alpha:0.98] setFill];
    [path fill];

    if (self.expanded) {
        [[NSColor colorWithWhite:1.0 alpha:0.12] setStroke];
        path.lineWidth = 1.0;
        [path stroke];
    }
}
@end

// MARK: - App Delegate

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NotchPanel *panel;
@property (nonatomic, strong) NotchContainerView *containerView;
@property (nonatomic, strong) NSView *collapsedBar;
@property (nonatomic, strong) NSView *statusDotView;
@property (nonatomic, strong) NSTextField *wingSpeedLabel;
@property (nonatomic, strong) NSTextField *wingSepLabel;
@property (nonatomic, strong) NSTextField *wingCompactLabel;
@property (nonatomic, strong) NSView *contentStack;

// Labels
@property (nonatomic, strong) NSTextField *headerTitleLabel;
@property (nonatomic, strong) NSTextField *headerSubLabel;
@property (nonatomic, strong) NSTextField *ctxMetricLabel;
@property (nonatomic, strong) NSTextField *compactMetricLabel;
@property (nonatomic, strong) NSTextField *speedMetricLabel;
@property (nonatomic, strong) ProgressBarView *progressBar;
@property (nonatomic, strong) NSTextField *cacheDetailLabel;
@property (nonatomic, strong) NSTextField *compactionListLabel;
@property (nonatomic, strong) NSTextField *speedListLabel;
@property (nonatomic, strong) NSButton *sessionButton;
@property (nonatomic, strong) NSButton *pinButton;

@property (nonatomic, strong) CodexLogParser *parser;
@property (nonatomic, strong) NSTimer *dataTimer;
@property (nonatomic, strong) NSTimer *hoverTimer;
@property (nonatomic, copy) NSString *pinnedSessionPath;
@property (nonatomic, strong) SessionSummary *currentSummary;
@property (nonatomic, strong) NSArray<SessionSummary *> *recentSummaries;

@property (nonatomic, assign) BOOL isExpanded;
@property (nonatomic, assign) BOOL isPinnedOpen;
@property (nonatomic, assign) BOOL isMenuOpen;
@property (nonatomic, strong) NSDate *mouseLeftAt;
@end

@implementation AppDelegate

static const CGFloat kLeftWingWidth = 148.0;
static const CGFloat kFallbackCollapsedWidth = 148.0;
static const CGFloat kFallbackCollapsedHeight = 30.0;
static const CGFloat kExpandedWidth = 420.0;
static const CGFloat kExpandedHeight = 356.0;

- (NSTextField *)makeLabel:(CGFloat)size weight:(NSFontWeight)weight color:(NSColor *)color mono:(BOOL)mono {
    NSTextField *tf = [NSTextField labelWithString:@""];
    tf.font = mono
        ? [NSFont monospacedDigitSystemFontOfSize:size weight:weight]
        : [NSFont systemFontOfSize:size weight:weight];
    tf.textColor = color;
    tf.backgroundColor = [NSColor clearColor];
    tf.drawsBackground = NO;
    tf.editable = NO;
    tf.selectable = NO;
    tf.lineBreakMode = NSLineBreakByTruncatingTail;
    return tf;
}

- (NSButton *)makeActionButton:(NSString *)title action:(SEL)action {
    NSButton *btn = [NSButton buttonWithTitle:title target:self action:action];
    btn.bordered = NO;
    btn.wantsLayer = YES;
    btn.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.10].CGColor;
    btn.layer.cornerRadius = 6.0;
    btn.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    btn.contentTintColor = [NSColor colorWithWhite:0.92 alpha:1.0];
    return btn;
}

- (NSScreen *)targetScreen {
    // Prefer the screen with a physical notch, otherwise primary screen
    for (NSScreen *s in [NSScreen screens]) {
        if (@available(macOS 12.0, *)) {
            if (s.safeAreaInsets.top > 0) return s;
        }
    }
    return [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
}

- (CGFloat)physicalNotchWidthForScreen:(NSScreen *)screen {
    if (@available(macOS 12.0, *)) {
        if (screen.safeAreaInsets.top > 0) {
            NSRect leftArea = screen.auxiliaryTopLeftArea;
            NSRect rightArea = screen.auxiliaryTopRightArea;
            if (leftArea.size.width > 0 && rightArea.size.width > 0) {
                CGFloat gap = NSMinX(rightArea) - NSMaxX(leftArea);
                if (gap > 80.0 && gap < 360.0) {
                    return gap;
                }
            }
            return 184.0;
        }
    }
    return kFallbackCollapsedWidth;
}

- (CGFloat)collapsedHeightForScreen:(NSScreen *)screen {
    if (@available(macOS 12.0, *)) {
        if (screen.safeAreaInsets.top > 0) {
            return screen.safeAreaInsets.top;
        }
    }
    return kFallbackCollapsedHeight;
}

- (NSRect)frameForExpanded:(BOOL)expanded {
    NSScreen *screen = [self targetScreen];
    NSRect sf = screen.frame;
    if (expanded) {
        CGFloat w = kExpandedWidth;
        CGFloat h = kExpandedHeight;
        CGFloat x = sf.origin.x + (sf.size.width - w) / 2.0;
        CGFloat y = sf.origin.y + sf.size.height - h;
        return NSMakeRect(x, y, w, h);
    }

    // Collapsed: extend ONLY to the left of physical notch, strictly flush with notch bottom & right
    CGFloat h = [self collapsedHeightForScreen:screen];
    CGFloat y = sf.origin.y + sf.size.height - h;
    if (@available(macOS 12.0, *)) {
        if (screen.safeAreaInsets.top > 0) {
            NSRect leftArea = screen.auxiliaryTopLeftArea;
            NSRect rightArea = screen.auxiliaryTopRightArea;
            if (leftArea.size.width > 0 && rightArea.size.width > 0) {
                CGFloat notchLeft = NSMaxX(leftArea);
                CGFloat notchRight = NSMinX(rightArea);
                CGFloat x = notchLeft - kLeftWingWidth;
                CGFloat w = notchRight - x;
                return NSMakeRect(x, y, w, h);
            }
            CGFloat notchW = [self physicalNotchWidthForScreen:screen];
            CGFloat notchLeft = sf.origin.x + (sf.size.width - notchW) / 2.0;
            return NSMakeRect(notchLeft - kLeftWingWidth, y, notchW + kLeftWingWidth, h);
        }
    }
    CGFloat x = sf.origin.x + (sf.size.width - kFallbackCollapsedWidth) / 2.0;
    return NSMakeRect(x, y, kFallbackCollapsedWidth, h);
}

- (void)layoutCollapsedBar {
    NSRect cf = [self frameForExpanded:NO];
    self.collapsedBar.frame = NSMakeRect(0, 0, cf.size.width, cf.size.height);
    CGFloat dotSize = 7.0;
    CGFloat dotY = floor((cf.size.height - dotSize) / 2.0);
    self.statusDotView.frame = NSMakeRect(13.0, dotY, dotSize, dotSize);

    CGFloat labelH = 16.0;
    CGFloat labelY = MAX(5.0, (cf.size.height - labelH) / 2.0 - 1.0);
    self.wingSpeedLabel.frame = NSMakeRect(24.0, labelY, 64.0, labelH);
    self.wingSepLabel.frame = NSMakeRect(89.0, labelY, 10.0, labelH);
    self.wingCompactLabel.frame = NSMakeRect(99.0, labelY, 44.0, labelH);
}

- (void)setupWindow {
    NSRect initialFrame = [self frameForExpanded:NO];
    self.panel = [[NotchPanel alloc] initWithContentRect:initialFrame
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    self.panel.opaque = NO;
    self.panel.backgroundColor = [NSColor clearColor];
    self.panel.hasShadow = YES;
    // NSStatusWindowLevel (25): 1 level above menu bar (24) so left wing stays visible
    // and seamless with notch, while staying below screenshot overlay layers (101+)
    self.panel.level = NSStatusWindowLevel;
    self.panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                    NSWindowCollectionBehaviorFullScreenAuxiliary |
                                    NSWindowCollectionBehaviorStationary |
                                    NSWindowCollectionBehaviorIgnoresCycle;
    self.panel.hidesOnDeactivate = NO;
    self.panel.ignoresMouseEvents = NO;

    self.containerView = [[NotchContainerView alloc] initWithFrame:NSMakeRect(0, 0, initialFrame.size.width, initialFrame.size.height)];
    self.containerView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.containerView.expanded = NO;
    self.panel.contentView = self.containerView;

    // Collapsed left-wing bar (status dot + speed + compaction count)
    self.collapsedBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, initialFrame.size.width, initialFrame.size.height)];
    self.collapsedBar.alphaValue = 1.0;
    [self.containerView addSubview:self.collapsedBar];

    self.statusDotView = [[NSView alloc] initWithFrame:NSMakeRect(13.0, 12.0, 7.0, 7.0)];
    self.statusDotView.wantsLayer = YES;
    self.statusDotView.layer.cornerRadius = 3.5;
    self.statusDotView.layer.backgroundColor = [NSColor colorWithWhite:0.45 alpha:1.0].CGColor;
    self.statusDotView.hidden = YES;
    [self.collapsedBar addSubview:self.statusDotView];

    self.wingSpeedLabel = [self makeLabel:11.5 weight:NSFontWeightSemibold color:[NSColor colorWithCalibratedRed:0.32 green:0.93 blue:0.58 alpha:1.0] mono:YES];
    self.wingSpeedLabel.alignment = NSTextAlignmentRight;
    self.wingSpeedLabel.stringValue = @"-- t/s";
    [self.collapsedBar addSubview:self.wingSpeedLabel];

    self.wingSepLabel = [self makeLabel:11.5 weight:NSFontWeightRegular color:[NSColor colorWithWhite:0.45 alpha:1.0] mono:YES];
    self.wingSepLabel.alignment = NSTextAlignmentCenter;
    self.wingSepLabel.stringValue = @"·";
    [self.collapsedBar addSubview:self.wingSepLabel];

    self.wingCompactLabel = [self makeLabel:11.5 weight:NSFontWeightSemibold color:[NSColor colorWithCalibratedRed:0.45 green:0.86 blue:1.0 alpha:1.0] mono:YES];
    self.wingCompactLabel.alignment = NSTextAlignmentLeft;
    self.wingCompactLabel.stringValue = @"压 0";
    [self.collapsedBar addSubview:self.wingCompactLabel];

    [self layoutCollapsedBar];

    // Expanded content layout (420x356, fixed origin at (0, 0))
    self.contentStack = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kExpandedWidth, kExpandedHeight)];
    self.contentStack.alphaValue = 0.0;
    self.contentStack.hidden = YES;
    [self.containerView addSubview:self.contentStack];

    CGFloat topY = kExpandedHeight - 40.0; // leave space for physical notch area

    // Header row (session title + subtitle)
    self.headerTitleLabel = [self makeLabel:13 weight:NSFontWeightSemibold color:[NSColor whiteColor] mono:NO];
    self.headerTitleLabel.frame = NSMakeRect(16, topY - 20, kExpandedWidth - 32, 18);
    [self.contentStack addSubview:self.headerTitleLabel];

    self.headerSubLabel = [self makeLabel:11 weight:NSFontWeightRegular color:[NSColor colorWithWhite:0.65 alpha:1.0] mono:YES];
    self.headerSubLabel.frame = NSMakeRect(16, topY - 38, kExpandedWidth - 32, 15);
    [self.contentStack addSubview:self.headerSubLabel];

    // 3 Highlight metric cards
    CGFloat cardY = topY - 90.0;
    CGFloat gap = 10.0;
    CGFloat cardW = (kExpandedWidth - 32.0 - gap * 2.0) / 3.0;
    CGFloat cardH = 44.0;

    NSArray *cardTitles = @[@"上下文占用", @"上下文压缩", @"最近生成速度"];
    NSMutableArray<NSTextField *> *valueLabels = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        CGFloat cx = 16.0 + i * (cardW + gap);
        NSView *card = [[NSView alloc] initWithFrame:NSMakeRect(cx, cardY, cardW, cardH)];
        card.wantsLayer = YES;
        card.layer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.07].CGColor;
        card.layer.cornerRadius = 8.0;
        [self.contentStack addSubview:card];

        NSTextField *t = [self makeLabel:10 weight:NSFontWeightRegular color:[NSColor colorWithWhite:0.62 alpha:1.0] mono:NO];
        t.stringValue = cardTitles[i];
        t.frame = NSMakeRect(8, 25, cardW - 16, 13);
        [card addSubview:t];

        NSColor *valColor = (i == 0) ? [NSColor systemCyanColor] : ((i == 1) ? [NSColor systemOrangeColor] : [NSColor systemGreenColor]);
        NSTextField *v = [self makeLabel:14 weight:NSFontWeightBold color:valColor mono:YES];
        v.frame = NSMakeRect(8, 6, cardW - 16, 18);
        [card addSubview:v];
        [valueLabels addObject:v];
    }
    self.ctxMetricLabel = valueLabels[0];
    self.compactMetricLabel = valueLabels[1];
    self.speedMetricLabel = valueLabels[2];

    // Progress bar + cache line
    self.progressBar = [[ProgressBarView alloc] initWithFrame:NSMakeRect(16, cardY - 14, kExpandedWidth - 32, 6)];
    [self.contentStack addSubview:self.progressBar];

    self.cacheDetailLabel = [self makeLabel:11 weight:NSFontWeightRegular color:[NSColor colorWithWhite:0.75 alpha:1.0] mono:YES];
    self.cacheDetailLabel.frame = NSMakeRect(16, cardY - 34, kExpandedWidth - 32, 16);
    [self.contentStack addSubview:self.cacheDetailLabel];

    // Compaction history box
    NSTextField *compHeader = [self makeLabel:11 weight:NSFontWeightSemibold color:[NSColor colorWithWhite:0.88 alpha:1.0] mono:NO];
    compHeader.stringValue = @"压缩记录";
    compHeader.frame = NSMakeRect(16, cardY - 56, 160, 15);
    [self.contentStack addSubview:compHeader];

    self.compactionListLabel = [self makeLabel:11 weight:NSFontWeightRegular color:[NSColor colorWithWhite:0.72 alpha:1.0] mono:YES];
    self.compactionListLabel.maximumNumberOfLines = 3;
    self.compactionListLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.compactionListLabel.frame = NSMakeRect(16, cardY - 104, kExpandedWidth - 32, 46);
    [self.contentStack addSubview:self.compactionListLabel];

    // Speed history box (well above bottom buttons)
    NSTextField *spdHeader = [self makeLabel:11 weight:NSFontWeightSemibold color:[NSColor colorWithWhite:0.88 alpha:1.0] mono:NO];
    spdHeader.stringValue = @"最近生成速度";
    spdHeader.frame = NSMakeRect(16, cardY - 124, 180, 15);
    [self.contentStack addSubview:spdHeader];

    self.speedListLabel = [self makeLabel:11 weight:NSFontWeightRegular color:[NSColor colorWithWhite:0.72 alpha:1.0] mono:YES];
    self.speedListLabel.maximumNumberOfLines = 4;
    self.speedListLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.speedListLabel.frame = NSMakeRect(16, 44, kExpandedWidth - 32, cardY - 170);
    [self.contentStack addSubview:self.speedListLabel];

    // Bottom action bar (y = 10, height = 24 -> top at 34, 10px clear gap below speedListLabel)
    self.sessionButton = [self makeActionButton:@"切换会话 ▾" action:@selector(showSessionMenu:)];
    self.sessionButton.frame = NSMakeRect(16, 10, 112, 24);
    [self.contentStack addSubview:self.sessionButton];

    self.pinButton = [self makeActionButton:@"固定展开" action:@selector(togglePinOpen:)];
    self.pinButton.frame = NSMakeRect(136, 10, 74, 24);
    [self.contentStack addSubview:self.pinButton];

    NSButton *refreshBtn = [self makeActionButton:@"刷新" action:@selector(refreshNow)];
    refreshBtn.frame = NSMakeRect(218, 10, 52, 24);
    [self.contentStack addSubview:refreshBtn];

    NSButton *quitBtn = [self makeActionButton:@"退出" action:@selector(quitApp)];
    quitBtn.frame = NSMakeRect(kExpandedWidth - 68, 10, 52, 24);
    quitBtn.contentTintColor = [NSColor colorWithCalibratedRed:1.0 green:0.45 blue:0.45 alpha:1.0];
    [self.contentStack addSubview:quitBtn];

    [self.panel orderFrontRegardless];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.parser = [[CodexLogParser alloc] init];
    [self setupWindow];
    [self refreshNow];

    self.dataTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                      target:self
                                                    selector:@selector(refreshNow)
                                                    userInfo:nil
                                                     repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.dataTimer forMode:NSRunLoopCommonModes];

    self.hoverTimer = [NSTimer scheduledTimerWithTimeInterval:0.12
                                                       target:self
                                                     selector:@selector(pollMouseHover)
                                                     userInfo:nil
                                                      repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.hoverTimer forMode:NSRunLoopCommonModes];

    // Watch display reconfiguration (plug/unplug external monitor)
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(repositionWindow)
                                                 name:NSApplicationDidChangeScreenParametersNotification
                                               object:nil];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    // Clicking Dock icon toggles pinned expansion
    self.isPinnedOpen = !self.isPinnedOpen;
    [self updatePinButtonTitle];
    [self setExpanded:self.isPinnedOpen animated:YES];
    return YES;
}

- (void)repositionWindow {
    [self layoutCollapsedBar];
    NSRect target = [self frameForExpanded:self.isExpanded];
    [self.panel setFrame:target display:YES];
}

- (void)pollMouseHover {
    if (self.isPinnedOpen || self.isMenuOpen) return;

    NSPoint mouse = [NSEvent mouseLocation];
    NSRect hitRect;
    if (self.isExpanded) {
        // Generous padding while expanded so slight jitter does not close it
        hitRect = NSInsetRect(self.panel.frame, -14.0, -14.0);
    } else {
        // Do not auto-expand while dragging (e.g. drawing a screenshot selection box)
        if ([NSEvent pressedMouseButtons] != 0) return;
        // Trigger zone around the notch / top-center edge
        hitRect = NSInsetRect([self frameForExpanded:NO], -12.0, -6.0);
    }

    BOOL inside = NSPointInRect(mouse, hitRect);
    if (inside) {
        self.mouseLeftAt = nil;
        if (!self.isExpanded) {
            [self refreshNow];
            [self setExpanded:YES animated:YES];
        }
    } else if (self.isExpanded) {
        if (!self.mouseLeftAt) {
            self.mouseLeftAt = [NSDate date];
        } else if ([[NSDate date] timeIntervalSinceDate:self.mouseLeftAt] >= 0.35) {
            self.mouseLeftAt = nil;
            [self setExpanded:NO animated:YES];
        }
    }
}

- (void)setExpanded:(BOOL)expand animated:(BOOL)animated {
    if (self.isExpanded == expand) return;
    self.isExpanded = expand;
    self.containerView.expanded = expand;
    [self.containerView setNeedsDisplay:YES];

    NSRect targetFrame = [self frameForExpanded:expand];
    if (expand) {
        self.contentStack.frame = NSMakeRect(0, 0, kExpandedWidth, kExpandedHeight);
        self.contentStack.hidden = NO;
    } else {
        [self layoutCollapsedBar];
        self.collapsedBar.hidden = NO;
    }

    if (animated) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = expand ? 0.22 : 0.18;
            context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [self.panel.animator setFrame:targetFrame display:YES];
            self.contentStack.animator.alphaValue = expand ? 1.0 : 0.0;
            self.collapsedBar.animator.alphaValue = expand ? 0.0 : 1.0;
        } completionHandler:^{
            if (!self.isExpanded) {
                self.contentStack.hidden = YES;
            } else {
                self.collapsedBar.hidden = YES;
            }
        }];
    } else {
        [self.panel setFrame:targetFrame display:YES];
        self.contentStack.alphaValue = expand ? 1.0 : 0.0;
        self.contentStack.hidden = !expand;
        self.collapsedBar.alphaValue = expand ? 0.0 : 1.0;
        self.collapsedBar.hidden = expand;
    }
}

- (void)refreshNow {
    self.recentSummaries = [self.parser loadRecentSessions:5];
    if (self.pinnedSessionPath) {
        SessionSummary *matched = nil;
        for (SessionSummary *s in self.recentSummaries) {
            if ([s.filePath isEqualToString:self.pinnedSessionPath]) {
                matched = s;
                break;
            }
        }
        if (matched) {
            self.currentSummary = matched;
        } else {
            self.pinnedSessionPath = nil;
            self.currentSummary = self.recentSummaries.firstObject;
        }
    } else {
        self.currentSummary = self.recentSummaries.firstObject;
    }
    [self updateUI];
}

- (void)updateStatusDotForState:(CodexTaskState)state {
    if (state == CodexTaskStateIdle) {
        self.statusDotView.hidden = YES;
        [self.statusDotView.layer removeAllAnimations];
        return;
    }
    self.statusDotView.hidden = NO;
    if (state == CodexTaskStateRunning) {
        // Green dot = task running
        self.statusDotView.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.22 green:0.92 blue:0.48 alpha:1.0].CGColor;
        if (![self.statusDotView.layer animationForKey:@"dotPulse"]) {
            CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
            pulse.fromValue = @(1.0);
            pulse.toValue = @(0.40);
            pulse.duration = 1.2;
            pulse.autoreverses = YES;
            pulse.repeatCount = HUGE_VALF;
            pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            pulse.removedOnCompletion = NO;
            [self.statusDotView.layer addAnimation:pulse forKey:@"dotPulse"];
        }
    } else {
        // Red dot = task completed
        [self.statusDotView.layer removeAnimationForKey:@"dotPulse"];
        self.statusDotView.layer.opacity = 1.0;
        self.statusDotView.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.98 green:0.30 blue:0.30 alpha:1.0].CGColor;
    }
}

- (void)updateUI {
    SessionSummary *s = self.currentSummary;
    if (!s) {
        [self updateStatusDotForState:CodexTaskStateIdle];
        self.wingSpeedLabel.stringValue = @"-- t/s";
        self.wingCompactLabel.stringValue = @"压 0";
        self.wingCompactLabel.textColor = [NSColor colorWithWhite:0.75 alpha:1.0];
        self.headerTitleLabel.stringValue = @"CodexTool · 暂无会话";
        self.headerSubLabel.stringValue = @"~/.codex/sessions";
        self.ctxMetricLabel.stringValue = @"--%";
        self.compactMetricLabel.stringValue = @"0 次";
        self.speedMetricLabel.stringValue = @"-- t/s";
        self.progressBar.progress = 0;
        [self.progressBar setNeedsDisplay:YES];
        self.cacheDetailLabel.stringValue = @"未找到本地 Codex 会话日志";
        self.compactionListLabel.stringValue = @"暂无压缩记录";
        self.speedListLabel.stringValue = @"暂无速度记录";
        return;
    }

    [self updateStatusDotForState:s.taskState];

    NSString *modeTag = (self.pinnedSessionPath == nil) ? @"自动" : @"固定";
    NSString *stateTag = (s.taskState == CodexTaskStateRunning) ? @" · 运行中" : ((s.taskState == CodexTaskStateCompleted) ? @" · 已完成" : @"");
    self.headerTitleLabel.stringValue = [NSString stringWithFormat:@"%@（%@）", TruncateTitle([s displayTitle], 26), modeTag];
    self.headerSubLabel.stringValue = [NSString stringWithFormat:@"%@ · %@ · 更新 %@%@",
                                       s.projectName, s.modelName, [LocalTimeFormatter() stringFromDate:s.modifiedAt], stateTag];

    NSNumber *pct = [s contextPercent];
    if (pct) {
        self.ctxMetricLabel.stringValue = [NSString stringWithFormat:@"%.1f%%", pct.doubleValue];
        self.progressBar.progress = pct.doubleValue / 100.0;
        if (pct.doubleValue >= 85.0) {
            self.progressBar.fillColor = [NSColor systemRedColor];
            self.ctxMetricLabel.textColor = [NSColor systemRedColor];
        } else if (pct.doubleValue >= 65.0) {
            self.progressBar.fillColor = [NSColor systemOrangeColor];
            self.ctxMetricLabel.textColor = [NSColor systemOrangeColor];
        } else {
            self.progressBar.fillColor = [NSColor systemCyanColor];
            self.ctxMetricLabel.textColor = [NSColor systemCyanColor];
        }
    } else {
        self.ctxMetricLabel.stringValue = @"--%";
        self.progressBar.progress = 0;
    }
    [self.progressBar setNeedsDisplay:YES];

    NSInteger compCount = [s compactionCount];
    self.compactMetricLabel.stringValue = [NSString stringWithFormat:@"%ld 次", (long)compCount];
    self.wingCompactLabel.stringValue = [NSString stringWithFormat:@"压 %ld", (long)compCount];
    self.wingCompactLabel.textColor = (compCount > 0)
        ? [NSColor colorWithCalibratedRed:1.0 green:0.68 blue:0.25 alpha:1.0]
        : [NSColor colorWithCalibratedRed:0.45 green:0.86 blue:1.0 alpha:1.0];

    TurnSpeed *latest = [s latestSpeed];
    NSString *speedText = latest ? [NSString stringWithFormat:@"%.1f t/s", [latest tokensPerSec]] : @"-- t/s";
    self.speedMetricLabel.stringValue = speedText;
    self.wingSpeedLabel.stringValue = speedText;

    // Cache & context detail line
    NSNumber *hit = [s cacheHitPercent];
    NSString *ctxTok = [NSString stringWithFormat:@"%@/%@", FormatTokens(s.inputTokens), FormatTokens(s.contextWindow)];
    NSString *hitStr = hit ? [NSString stringWithFormat:@"缓存 %.1f%%", hit.doubleValue] : @"缓存 --";
    NSString *rlStr = s.rateLimitUsedPercent ? [NSString stringWithFormat:@" · 限额已用 %.0f%%", s.rateLimitUsedPercent.doubleValue] : @"";
    self.cacheDetailLabel.stringValue = [NSString stringWithFormat:@"上下文 %@ · %@%@", ctxTok, hitStr, rlStr];

    // Compaction lines (up to 3 most recent)
    if (s.compactions.count == 0) {
        self.compactionListLabel.stringValue = @"本会话尚未触发上下文压缩";
    } else {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        NSInteger end = (NSInteger)s.compactions.count - 1;
        NSInteger begin = MAX(0, end - 2);
        for (NSInteger i = end; i >= begin; i--) {
            CompactionEvent *c = s.compactions[(NSUInteger)i];
            NSInteger num = (c.windowNumber > 0) ? c.windowNumber : (i + 1);
            NSString *tStr = [LocalTimeFormatter() stringFromDate:c.timestamp];
            NSString *preStr = (c.preInputTokens > 0) ? [NSString stringWithFormat:@"（压前 %@）", FormatTokens(c.preInputTokens)] : @"";
            [lines addObject:[NSString stringWithFormat:@"#%ld  %@  %@", (long)num, tStr, preStr]];
        }
        self.compactionListLabel.stringValue = [lines componentsJoinedByString:@"\n"];
    }

    // Speed lines (strictly separated metrics: never mix pure-write and end-to-end averages)
    if (s.speeds.count == 0) {
        self.speedListLabel.stringValue = @"本会话暂无可统计轮次";
    } else {
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        NSNumber *pureAvg = [s avgRecentPureSpeed];
        NSNumber *e2eAvg = [s avgRecentEndToEndSpeed];
        if (pureAvg) {
            [lines addObject:[NSString stringWithFormat:@"近 5 轮净写均速：%.1f t/s", pureAvg.doubleValue]];
        } else if (e2eAvg) {
            [lines addObject:[NSString stringWithFormat:@"近 5 轮含等待均速：%.1f t/s", e2eAvg.doubleValue]];
        }
        NSInteger end = (NSInteger)s.speeds.count - 1;
        NSInteger begin = MAX(0, end - 2);
        for (NSInteger i = end; i >= begin; i--) {
            TurnSpeed *turn = s.speeds[(NSUInteger)i];
            NSString *tStr = [LocalTimeFormatter() stringFromDate:turn.timestamp];
            if (turn.isPureWriteSegment && turn.waitSec >= 1.0) {
                [lines addObject:[NSString stringWithFormat:@"%@  净写 %@ tok/%.1fs → %.1f t/s (等%.0fs)",
                                  tStr, FormatTokens(turn.outputTokens), turn.durationSec, [turn tokensPerSec], turn.waitSec]];
            } else {
                [lines addObject:[NSString stringWithFormat:@"%@  含等 %@ tok/%.1fs → %.1f t/s",
                                  tStr, FormatTokens(turn.outputTokens), turn.durationSec, [turn tokensPerSec]]];
            }
        }
        self.speedListLabel.stringValue = [lines componentsJoinedByString:@"\n"];
    }
}

- (void)showSessionMenu:(NSButton *)sender {
    self.isMenuOpen = YES;
    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *autoItem = [[NSMenuItem alloc] initWithTitle:@"自动跟随最新活跃会话" action:@selector(selectAutoFollow) keyEquivalent:@""];
    autoItem.target = self;
    autoItem.state = (self.pinnedSessionPath == nil) ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:autoItem];
    [menu addItem:[NSMenuItem separatorItem]];

    for (SessionSummary *sess in self.recentSummaries) {
        NSNumber *spct = [sess contextPercent];
        NSString *pctTxt = spct ? [NSString stringWithFormat:@"%.0f%%", spct.doubleValue] : @"--%";
        NSString *title = TruncateTitle([sess displayTitle], 26);
        NSString *label = [NSString stringWithFormat:@"%@ · %@ · 压%ld",
                           title, pctTxt, (long)[sess compactionCount]];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:label action:@selector(selectPinnedSession:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = sess.filePath;
        item.state = [self.pinnedSessionPath isEqualToString:sess.filePath] ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }

    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, sender.bounds.size.height + 4) inView:sender];
    self.isMenuOpen = NO;
}

- (void)selectAutoFollow {
    self.pinnedSessionPath = nil;
    [self refreshNow];
}

- (void)selectPinnedSession:(NSMenuItem *)sender {
    if ([sender.representedObject isKindOfClass:[NSString class]]) {
        self.pinnedSessionPath = sender.representedObject;
        [self refreshNow];
    }
}

- (void)updatePinButtonTitle {
    self.pinButton.title = self.isPinnedOpen ? @"取消固定" : @"固定展开";
}

- (void)togglePinOpen:(NSButton *)sender {
    self.isPinnedOpen = !self.isPinnedOpen;
    [self updatePinButtonTitle];
    if (!self.isPinnedOpen) {
        self.mouseLeftAt = [NSDate date];
    }
}

- (void)quitApp {
    [NSApp terminate:nil];
}

@end

// MARK: - Main

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--dump") == 0) {
                CodexLogParser *parser = [[CodexLogParser alloc] init];
                NSArray<SessionSummary *> *sessions = [parser loadRecentSessions:5];
                printf("Found %lu recent session(s):\n", (unsigned long)sessions.count);
                for (SessionSummary *s in sessions) {
                    NSNumber *pct = [s contextPercent];
                    NSNumber *hit = [s cacheHitPercent];
                    TurnSpeed *sp = [s latestSpeed];
                    NSNumber *pureAvg = [s avgRecentPureSpeed];
                    NSNumber *e2eAvg = [s avgRecentEndToEndSpeed];
                    NSString *avgDesc = pureAvg
                        ? [NSString stringWithFormat:@"pure5=%.1f t/s", pureAvg.doubleValue]
                        : (e2eAvg ? [NSString stringWithFormat:@"e2e5=%.1f t/s", e2eAvg.doubleValue] : @"avg=--");
                    NSString *line = [NSString stringWithFormat:@"  [%@] %@ | ctx=%@/%@ (%@) | cache=%@ | compact=%ld | latest=%@ | %@ | file=%@",
                                      s.projectName,
                                      s.modelName,
                                      FormatTokens(s.inputTokens),
                                      FormatTokens(s.contextWindow),
                                      pct ? [NSString stringWithFormat:@"%.1f%%", pct.doubleValue] : @"--%",
                                      hit ? [NSString stringWithFormat:@"%.1f%%", hit.doubleValue] : @"--%",
                                      (long)[s compactionCount],
                                      sp ? [NSString stringWithFormat:@"%.1f t/s", [sp tokensPerSec]] : @"-- t/s",
                                      avgDesc,
                                      s.fileName];
                    printf("%s\n", line.UTF8String);
                }
                return 0;
            }
        }

        NSApplication *app = [NSApplication sharedApplication];
        // Regular policy so it appears in Dock and can be clicked to toggle notch panel
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}

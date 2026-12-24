//
//  YouTubeZHSub.m
//  Standalone sideload-safe real-time Chinese / Bilingual subtitle tweak
//  for YouTube iOS / iPadOS (19.x - 20.x+).
//
//  Zero jailbreak / CydiaSubstrate / ElleKit dependencies.
//  Uses pure Objective-C runtime swizzling via __attribute__((constructor)).
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <os/lock.h>

#pragma mark - Minimal Forward Declarations (YouTube iOS 19.x-20.x)

@protocol YZH_YTIntervalTree <NSObject>
@optional
- (void)enumerateAllIntervalsWithBlock:(void (^)(id interval))block;
- (NSUInteger)count;
@end

@protocol YZH_MLFormat3Captions <NSObject>
@optional
- (id<YZH_YTIntervalTree>)captions;
@end

@protocol YZH_MLCaption <NSObject>
@optional
- (CGFloat)startTime;
- (CGFloat)endTime;
- (CGFloat)start;
- (CGFloat)stop;
- (NSArray *)segments;
@end

@protocol YZH_MLCaptionSegment <NSObject>
@optional
- (NSString *)text;
@end

@protocol YZH_YTCaptionViewController <NSObject>
@optional
- (UIView *)captionView;
@end

#pragma mark - Configuration

static NSString * const kYZHPrefEnabled      = @"YZH_Enabled";
static NSString * const kYZHPrefDisplayMode  = @"YZH_DisplayMode";   // 0 = Bilingual, 1 = Chinese Only
static NSString * const kYZHPrefEngine       = @"YZH_Engine";        // 0 = Google Free, 1 = OpenAI-Compatible LLM
static NSString * const kYZHPrefLLMEndpoint  = @"YZH_LLMEndpoint";
static NSString * const kYZHPrefLLMAPIKey    = @"YZH_LLMAPIKey";
static NSString * const kYZHPrefLLMModel     = @"YZH_LLMModel";
static NSString * const kYZHPrefFontSize     = @"YZH_FontSize";

static const NSInteger kYZHOverlayTag = 0x595A4853; // 'YZHS'

@interface YZHConfig : NSObject
+ (instancetype)shared;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) NSInteger displayMode;
@property (nonatomic, assign) NSInteger engine;
@property (nonatomic, copy) NSString *llmEndpoint;
@property (nonatomic, copy) NSString *llmAPIKey;
@property (nonatomic, copy) NSString *llmModel;
@property (nonatomic, assign) CGFloat fontSize;
@end

@implementation YZHConfig

+ (instancetype)shared {
    static YZHConfig *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[YZHConfig alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [self loadDefaultsIfNeeded];
    }
    return self;
}

- (void)loadDefaultsIfNeeded {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *defaults = [@{
        kYZHPrefEnabled: @YES,
        kYZHPrefDisplayMode: @0,
        kYZHPrefEngine: @0,
        kYZHPrefLLMEndpoint: @"https://zenmux.ai/api/v1/chat/completions",
        kYZHPrefLLMAPIKey: @"",
        kYZHPrefLLMModel: @"gpt-4o-mini",
        kYZHPrefFontSize: @19.0
    } mutableCopy];

    // Optional plist override in Documents or main bundle
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *docPlist = paths.firstObject ? [paths.firstObject stringByAppendingPathComponent:@"YouTubeZHSubConfig.plist"] : nil;
    NSString *bundlePlist = [[NSBundle mainBundle] pathForResource:@"YouTubeZHSubConfig" ofType:@"plist"];
    NSString *plistPath = (docPlist && [[NSFileManager defaultManager] fileExistsAtPath:docPlist]) ? docPlist : bundlePlist;
    if (plistPath) {
        NSDictionary *fileDict = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        if ([fileDict isKindOfClass:[NSDictionary class]]) {
            if (fileDict[@"Enabled"]) defaults[kYZHPrefEnabled] = fileDict[@"Enabled"];
            if (fileDict[@"DisplayMode"]) defaults[kYZHPrefDisplayMode] = fileDict[@"DisplayMode"];
            if (fileDict[@"Engine"]) defaults[kYZHPrefEngine] = fileDict[@"Engine"];
            if (fileDict[@"LLMEndpoint"]) defaults[kYZHPrefLLMEndpoint] = fileDict[@"LLMEndpoint"];
            if (fileDict[@"LLMAPIKey"]) defaults[kYZHPrefLLMAPIKey] = fileDict[@"LLMAPIKey"];
            if (fileDict[@"LLMModel"]) defaults[kYZHPrefLLMModel] = fileDict[@"LLMModel"];
            if (fileDict[@"FontSize"]) defaults[kYZHPrefFontSize] = fileDict[@"FontSize"];
        }
    }
    [ud registerDefaults:defaults];
}

- (BOOL)enabled { return [[NSUserDefaults standardUserDefaults] boolForKey:kYZHPrefEnabled]; }
- (void)setEnabled:(BOOL)enabled { [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kYZHPrefEnabled]; }

- (NSInteger)displayMode { return [[NSUserDefaults standardUserDefaults] integerForKey:kYZHPrefDisplayMode]; }
- (void)setDisplayMode:(NSInteger)displayMode { [[NSUserDefaults standardUserDefaults] setInteger:displayMode forKey:kYZHPrefDisplayMode]; }

- (NSInteger)engine { return [[NSUserDefaults standardUserDefaults] integerForKey:kYZHPrefEngine]; }
- (void)setEngine:(NSInteger)engine { [[NSUserDefaults standardUserDefaults] setInteger:engine forKey:kYZHPrefEngine]; }

- (NSString *)llmEndpoint { return [[NSUserDefaults standardUserDefaults] stringForKey:kYZHPrefLLMEndpoint] ?: @""; }
- (void)setLlmEndpoint:(NSString *)llmEndpoint { [[NSUserDefaults standardUserDefaults] setObject:llmEndpoint ?: @"" forKey:kYZHPrefLLMEndpoint]; }

- (NSString *)llmAPIKey { return [[NSUserDefaults standardUserDefaults] stringForKey:kYZHPrefLLMAPIKey] ?: @""; }
- (void)setLlmAPIKey:(NSString *)llmAPIKey { [[NSUserDefaults standardUserDefaults] setObject:llmAPIKey ?: @"" forKey:kYZHPrefLLMAPIKey]; }

- (NSString *)llmModel { return [[NSUserDefaults standardUserDefaults] stringForKey:kYZHPrefLLMModel] ?: @"gpt-4o-mini"; }
- (void)setLlmModel:(NSString *)llmModel { [[NSUserDefaults standardUserDefaults] setObject:llmModel ?: @"gpt-4o-mini" forKey:kYZHPrefLLMModel]; }

- (CGFloat)fontSize {
    CGFloat v = (CGFloat)[[NSUserDefaults standardUserDefaults] doubleForKey:kYZHPrefFontSize];
    return (v >= 12.0 && v <= 36.0) ? v : 19.0;
}
- (void)setFontSize:(CGFloat)fontSize {
    [[NSUserDefaults standardUserDefaults] setDouble:(double)fontSize forKey:kYZHPrefFontSize];
}

@end

#pragma mark - Helpers

static NSString *YZHNormalizeText(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) return @"";
    NSString *s = [raw stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    while ([s containsString:@"  "]) {
        s = [s stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    }
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL YZHIsPredominantlyChinese(NSString *text) {
    if (text.length == 0) return YES;
    NSUInteger cjk = 0;
    NSUInteger letters = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c >= 0x4E00 && c <= 0x9FFF) {
            cjk++;
            letters++;
        } else if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) {
            letters++;
        }
    }
    if (letters == 0) return YES; // punctuation / numbers only
    return ((double)cjk / (double)letters) >= 0.45;
}

#pragma mark - Translation Engine (Google Translate Free + OpenAI-Compatible LLM)

typedef void (^YZHTranslateCompletion)(NSString * _Nullable translated);

@interface YZHTranslator : NSObject
+ (instancetype)shared;
- (nullable NSString *)cachedTranslationForText:(NSString *)text;
- (void)translateText:(NSString *)text completion:(YZHTranslateCompletion)completion;
- (void)pretranslateBatch:(NSArray<NSString *> *)texts;
- (void)clearCache;
@end

@implementation YZHTranslator {
    NSCache<NSString *, NSString *> *_cache;
    NSMutableDictionary<NSString *, NSMutableArray<YZHTranslateCompletion> *> *_inFlight;
    dispatch_queue_t _syncQueue;
    NSURLSession *_session;
}

+ (instancetype)shared {
    static YZHTranslator *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[YZHTranslator alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [[NSCache alloc] init];
        _cache.countLimit = 4000;
        _inFlight = [NSMutableDictionary dictionary];
        _syncQueue = dispatch_queue_create("com.yzhsub.translator.sync", DISPATCH_QUEUE_SERIAL);
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 10.0;
        cfg.timeoutIntervalForResource = 15.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _session = [NSURLSession sessionWithConfiguration:cfg];
    }
    return self;
}

- (void)clearCache {
    dispatch_async(_syncQueue, ^{
        [self->_cache removeAllObjects];
    });
}

- (nullable NSString *)cachedTranslationForText:(NSString *)text {
    NSString *norm = YZHNormalizeText(text);
    if (norm.length == 0) return nil;
    return [_cache objectForKey:norm];
}

- (void)finishKey:(NSString *)key result:(nullable NSString *)result {
    dispatch_async(_syncQueue, ^{
        if (result.length > 0) {
            [self->_cache setObject:result forKey:key];
        }
        NSArray<YZHTranslateCompletion> *callbacks = [self->_inFlight[key] copy];
        [self->_inFlight removeObjectForKey:key];
        if (callbacks.count > 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                for (YZHTranslateCompletion cb in callbacks) {
                    cb(result);
                }
            });
        }
    });
}

- (void)translateText:(NSString *)text completion:(YZHTranslateCompletion)completion {
    NSString *norm = YZHNormalizeText(text);
    if (norm.length == 0 || YZHIsPredominantlyChinese(norm)) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
        }
        return;
    }

    NSString *cached = [_cache objectForKey:norm];
    if (cached.length > 0) {
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
        }
        return;
    }

    dispatch_async(_syncQueue, ^{
        NSMutableArray *list = self->_inFlight[norm];
        if (list) {
            if (completion) [list addObject:[completion copy]];
            return;
        }
        list = [NSMutableArray array];
        if (completion) [list addObject:[completion copy]];
        self->_inFlight[norm] = list;

        YZHConfig *cfg = [YZHConfig shared];
        if (cfg.engine == 1 && cfg.llmAPIKey.length > 0 && cfg.llmEndpoint.length > 0) {
            [self requestLLMForSingleText:norm];
        } else {
            [self requestGoogleForSingleText:norm];
        }
    });
}

- (void)requestGoogleForSingleText:(NSString *)norm {
    NSCharacterSet *allowed = [NSCharacterSet URLQueryAllowedCharacterSet];
    NSMutableCharacterSet *strict = [allowed mutableCopy];
    [strict removeCharactersInString:@"&+=?#/"];
    NSString *encoded = [norm stringByAddingPercentEncodingWithAllowedCharacters:strict];
    if (!encoded) {
        [self finishKey:norm result:nil];
        return;
    }
    NSString *urlStr = [NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=%@", encoded];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        [self finishKey:norm result:nil];
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"GET";
    [req setValue:@"Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];

    __weak typeof(self) weakSelf = self;
    [[_session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (err || !data) {
            [strongSelf finishKey:norm result:nil];
            return;
        }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSString *translated = [strongSelf parseGoogleTranslateJSON:json];
        [strongSelf finishKey:norm result:translated];
    }] resume];
}

- (nullable NSString *)parseGoogleTranslateJSON:(id)json {
    if (![json isKindOfClass:[NSArray class]]) return nil;
    NSArray *root = (NSArray *)json;
    if (root.count == 0 || ![root[0] isKindOfClass:[NSArray class]]) return nil;
    NSMutableString *out = [NSMutableString string];
    for (id item in (NSArray *)root[0]) {
        if ([item isKindOfClass:[NSArray class]] && [(NSArray *)item count] > 0) {
            id piece = [(NSArray *)item objectAtIndex:0];
            if ([piece isKindOfClass:[NSString class]]) {
                [out appendString:(NSString *)piece];
            }
        }
    }
    NSString *trimmed = [out stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : nil;
}

- (void)requestLLMForSingleText:(NSString *)norm {
    YZHConfig *cfg = [YZHConfig shared];
    NSURL *url = [NSURL URLWithString:cfg.llmEndpoint];
    if (!url) {
        [self requestGoogleForSingleText:norm];
        return;
    }

    NSDictionary *body = @{
        @"model": cfg.llmModel,
        @"temperature": @0.2,
        @"messages": @[
            @{@"role": @"system", @"content": @"You are a professional YouTube subtitle translator. Translate the user's English subtitle line into concise, natural Simplified Chinese. Output ONLY the Chinese translation with no explanations or quotes."},
            @{@"role": @"user", @"content": norm}
        ]
    };
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    if (!jsonData) {
        [self requestGoogleForSingleText:norm];
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.HTTPBody = jsonData;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[NSString stringWithFormat:@"Bearer %@", cfg.llmAPIKey] forHTTPHeaderField:@"Authorization"];

    __weak typeof(self) weakSelf = self;
    [[_session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        NSHTTPURLResponse *http = [resp isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)resp : nil;
        if (err || !data || (http && (http.statusCode < 200 || http.statusCode >= 300))) {
            // Fallback to Google Translate so subtitles never stay blank
            [strongSelf requestGoogleForSingleText:norm];
            return;
        }
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSString *translated = nil;
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSArray *choices = json[@"choices"];
            if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
                NSDictionary *first = choices[0];
                if ([first isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *msg = first[@"message"];
                    if ([msg isKindOfClass:[NSDictionary class]] && [msg[@"content"] isKindOfClass:[NSString class]]) {
                        translated = [msg[@"content"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    }
                }
            }
        }
        if (translated.length > 0) {
            [strongSelf finishKey:norm result:translated];
        } else {
            [strongSelf requestGoogleForSingleText:norm];
        }
    }] resume];
}

- (void)pretranslateBatch:(NSArray<NSString *> *)texts {
    if (texts.count == 0) return;
    dispatch_async(_syncQueue, ^{
        NSMutableArray<NSString *> *todo = [NSMutableArray array];
        NSUInteger totalLen = 0;
        for (NSString *raw in texts) {
            NSString *norm = YZHNormalizeText(raw);
            if (norm.length == 0 || YZHIsPredominantlyChinese(norm)) continue;
            if ([self->_cache objectForKey:norm] != nil) continue;
            if (self->_inFlight[norm] != nil) continue;
            if (todo.count >= 8 || (totalLen + norm.length) > 900) break;
            [todo addObject:norm];
            totalLen += norm.length + 4;
        }
        if (todo.count == 0) return;
        for (NSString *k in todo) {
            self->_inFlight[k] = [NSMutableArray array];
        }

        // Batch via Google Translate using a rare delimiter; LLM mode translates individually for high quality
        YZHConfig *cfg = [YZHConfig shared];
        if (cfg.engine == 1 && cfg.llmAPIKey.length > 0 && cfg.llmEndpoint.length > 0) {
            for (NSString *k in todo) {
                [self requestLLMForSingleText:k];
            }
            return;
        }

        NSString *sep = @"\n|||\n";
        NSString *joined = [todo componentsJoinedByString:sep];
        NSMutableCharacterSet *strict = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
        [strict removeCharactersInString:@"&+=?#/"];
        NSString *encoded = [joined stringByAddingPercentEncodingWithAllowedCharacters:strict];
        if (!encoded) {
            for (NSString *k in todo) [self finishKey:k result:nil];
            return;
        }

        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=zh-CN&dt=t&q=%@", encoded]];
        if (!url) {
            for (NSString *k in todo) [self finishKey:k result:nil];
            return;
        }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
        req.HTTPMethod = @"GET";
        [req setValue:@"Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X)" forHTTPHeaderField:@"User-Agent"];

        __weak typeof(self) weakSelf = self;
        [[self->_session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (err || !data) {
                for (NSString *k in todo) [strongSelf finishKey:k result:nil];
                return;
            }
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSString *full = [strongSelf parseGoogleTranslateJSON:json];
            NSArray<NSString *> *parts = full ? [full componentsSeparatedByString:@"|||"] : nil;
            if (parts.count == todo.count) {
                for (NSUInteger i = 0; i < todo.count; i++) {
                    NSString *piece = [parts[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    [strongSelf finishKey:todo[i] result:(piece.length > 0 ? piece : nil)];
                }
            } else {
                // Delimiter mismatch: release inFlight so on-demand single requests handle them cleanly
                for (NSString *k in todo) [strongSelf finishKey:k result:nil];
            }
        }] resume];
    });
}

@end

#pragma mark - Cue Index & Segment-to-Cue Weak Map

@interface YZHCue : NSObject
@property (nonatomic, assign) CGFloat startTime;
@property (nonatomic, assign) CGFloat endTime;
@property (nonatomic, copy) NSString *text;
@end

@implementation YZHCue
@end

static os_unfair_lock gSegmentMapLock = OS_UNFAIR_LOCK_INIT;
static NSMapTable<id, YZHCue *> *gSegmentToCueMap = nil;
static YZHCue *gLastRenderedCue = nil;
static CFAbsoluteTime gLastRenderedTime = 0;

static void YZHRecordSegmentRead(id segment, NSString *fallbackText) {
    os_unfair_lock_lock(&gSegmentMapLock);
    YZHCue *cue = gSegmentToCueMap ? [gSegmentToCueMap objectForKey:segment] : nil;
    if (!cue && fallbackText.length > 0) {
        NSString *norm = YZHNormalizeText(fallbackText);
        if (norm.length > 0) {
            cue = [[YZHCue alloc] init];
            cue.startTime = 0;
            cue.endTime = 3.5;
            cue.text = norm;
        }
    }
    if (cue) {
        gLastRenderedCue = cue;
        gLastRenderedTime = CFAbsoluteTimeGetCurrent();
    }
    os_unfair_lock_unlock(&gSegmentMapLock);
}

#pragma mark - Native-Styled Subtitle Pill Overlay

@interface YZHSubtitlePillView : UIView
@property (nonatomic, strong) UILabel *zhLabel;
@property (nonatomic, strong) UILabel *enLabel;
- (void)updateWithChinese:(nullable NSString *)zh english:(nullable NSString *)en;
@end

@implementation YZHSubtitlePillView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = kYZHOverlayTag;
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.78];
        self.layer.cornerRadius = 7.0;
        self.layer.masksToBounds = YES;
        self.hidden = YES;

        _zhLabel = [[UILabel alloc] init];
        _zhLabel.numberOfLines = 0;
        _zhLabel.textAlignment = NSTextAlignmentCenter;
        _zhLabel.textColor = [UIColor whiteColor];
        _zhLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        _zhLabel.shadowOffset = CGSizeMake(0, 1);

        _enLabel = [[UILabel alloc] init];
        _enLabel.numberOfLines = 0;
        _enLabel.textAlignment = NSTextAlignmentCenter;
        _enLabel.textColor = [UIColor colorWithWhite:0.88 alpha:0.95];
        _enLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        _enLabel.shadowOffset = CGSizeMake(0, 1);

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_zhLabel, _enLabel]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 3.0;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:stack];

        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:6.0],
            [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6.0],
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12.0],
            [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12.0]
        ]];
    }
    return self;
}

- (void)updateWithChinese:(nullable NSString *)zh english:(nullable NSString *)en {
    YZHConfig *cfg = [YZHConfig shared];
    CGFloat sz = cfg.fontSize;
    _zhLabel.font = [UIFont systemFontOfSize:sz weight:UIFontWeightMedium];
    _enLabel.font = [UIFont systemFontOfSize:MAX(12.0, sz - 3.5) weight:UIFontWeightRegular];

    BOOL showZH = (zh.length > 0);
    BOOL showEN = (cfg.displayMode == 0 && en.length > 0);

    _zhLabel.text = zh;
    _zhLabel.hidden = !showZH;
    _enLabel.text = en;
    _enLabel.hidden = !showEN;

    self.hidden = (!showZH && !showEN);
}

@end

#pragma mark - Per-CaptionViewController Coordinator

static const void *kYZHCoordinatorKey = &kYZHCoordinatorKey;

@interface YZHCaptionCoordinator : NSObject
@property (nonatomic, weak) UIViewController *captionVC;
@property (nonatomic, weak) id lastCaptionsObj;
@property (nonatomic, strong) NSArray<YZHCue *> *sortedCues;
@property (nonatomic, assign) NSUInteger pretranslateCursor;
@property (nonatomic, copy) NSString *activeEnglish;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, weak) YZHSubtitlePillView *pillView;
- (instancetype)initWithCaptionVC:(UIViewController *)vc;
- (void)ensureOverlayAttached;
- (void)refreshNow;
@end

@implementation YZHCaptionCoordinator

- (instancetype)initWithCaptionVC:(UIViewController *)vc {
    self = [super init];
    if (self) {
        _captionVC = vc;
        _sortedCues = @[];
        __weak typeof(self) weakSelf = self;
        _pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer * _Nonnull timer) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.captionVC) {
                [timer invalidate];
                return;
            }
            [strongSelf tick];
        }];
    }
    return self;
}

- (void)dealloc {
    [_pollTimer invalidate];
}

- (nullable UIView *)targetCaptionView {
    UIViewController *vc = _captionVC;
    if (!vc) return nil;
    if ([vc respondsToSelector:@selector(captionView)]) {
        UIView *cv = [(id<YZH_YTCaptionViewController>)vc captionView];
        if ([cv isKindOfClass:[UIView class]]) return cv;
    }
    return vc.isViewLoaded ? vc.view : nil;
}

- (void)ensureOverlayAttached {
    UIView *cv = [self targetCaptionView];
    if (!cv) return;
    YZHSubtitlePillView *pill = _pillView;
    if (!pill || pill.superview != cv) {
        UIView *existing = [cv viewWithTag:kYZHOverlayTag];
        if ([existing isKindOfClass:[YZHSubtitlePillView class]]) {
            pill = (YZHSubtitlePillView *)existing;
        } else {
            pill = [[YZHSubtitlePillView alloc] initWithFrame:CGRectZero];
            pill.translatesAutoresizingMaskIntoConstraints = NO;
            [cv addSubview:pill];
            [NSLayoutConstraint activateConstraints:@[
                [pill.centerXAnchor constraintEqualToAnchor:cv.centerXAnchor],
                [pill.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-18.0],
                [pill.widthAnchor constraintLessThanOrEqualToAnchor:cv.widthAnchor multiplier:0.90]
            ]];
        }
        _pillView = pill;
    }
    [cv bringSubviewToFront:pill];
}

- (void)setNativeSubviewsHidden:(BOOL)hidden inCaptionView:(UIView *)cv {
    for (UIView *sub in cv.subviews) {
        if (sub.tag == kYZHOverlayTag) continue;
        sub.alpha = hidden ? 0.0 : 1.0;
    }
}

- (void)inspectFormat3CaptionsIfChanged {
    UIViewController *vc = _captionVC;
    if (!vc) return;
    id currentCaptions = nil;
    @try {
        currentCaptions = [vc valueForKey:@"_currentCaptions"];
    } @catch (__unused NSException *e) {
        return;
    }
    if (!currentCaptions || currentCaptions == _lastCaptionsObj) return;
    _lastCaptionsObj = currentCaptions;
    _pretranslateCursor = 0;

    if (![currentCaptions respondsToSelector:@selector(captions)]) return;
    id<YZH_YTIntervalTree> tree = [(id<YZH_MLFormat3Captions>)currentCaptions captions];
    if (!tree || ![tree respondsToSelector:@selector(enumerateAllIntervalsWithBlock:)]) return;

    NSMutableArray<YZHCue *> *cues = [NSMutableArray array];
    os_unfair_lock_lock(&gSegmentMapLock);
    if (!gSegmentToCueMap) {
        gSegmentToCueMap = [NSMapTable weakToStrongObjectsMapTable];
    }
    os_unfair_lock_unlock(&gSegmentMapLock);

    [tree enumerateAllIntervalsWithBlock:^(id interval) {
        if (![interval respondsToSelector:@selector(segments)]) return;
        NSArray *segments = [(id<YZH_MLCaption>)interval segments];
        if (![segments isKindOfClass:[NSArray class]] || segments.count == 0) return;

        NSMutableString *joined = [NSMutableString string];
        for (id seg in segments) {
            if ([seg respondsToSelector:@selector(text)]) {
                NSString *t = [(id<YZH_MLCaptionSegment>)seg text];
                if ([t isKindOfClass:[NSString class]]) {
                    [joined appendString:t];
                }
            }
        }
        NSString *norm = YZHNormalizeText(joined);
        if (norm.length == 0) return;

        YZHCue *cue = [[YZHCue alloc] init];
        cue.text = norm;
        if ([interval respondsToSelector:@selector(startTime)]) {
            cue.startTime = [(id<YZH_MLCaption>)interval startTime];
        } else if ([interval respondsToSelector:@selector(start)]) {
            cue.startTime = [(id<YZH_MLCaption>)interval start];
        }
        if ([interval respondsToSelector:@selector(endTime)]) {
            cue.endTime = [(id<YZH_MLCaption>)interval endTime];
        } else if ([interval respondsToSelector:@selector(stop)]) {
            cue.endTime = [(id<YZH_MLCaption>)interval stop];
        }
        [cues addObject:cue];

        os_unfair_lock_lock(&gSegmentMapLock);
        for (id seg in segments) {
            [gSegmentToCueMap setObject:cue forKey:seg];
        }
        os_unfair_lock_unlock(&gSegmentMapLock);
    }];

    [cues sortUsingComparator:^NSComparisonResult(YZHCue *a, YZHCue *b) {
        if (a.startTime < b.startTime) return NSOrderedAscending;
        if (a.startTime > b.startTime) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    _sortedCues = [cues copy];
    [self pretranslateNextChunk];
}

- (void)pretranslateNextChunk {
    if (_sortedCues.count == 0 || _pretranslateCursor >= _sortedCues.count) return;
    NSMutableArray<NSString *> *batch = [NSMutableArray array];
    NSUInteger end = MIN(_sortedCues.count, _pretranslateCursor + 8);
    for (NSUInteger i = _pretranslateCursor; i < end; i++) {
        [batch addObject:_sortedCues[i].text];
    }
    _pretranslateCursor = end;
    [[YZHTranslator shared] pretranslateBatch:batch];
}

- (nullable NSString *)extractVisibleTextFromView:(UIView *)view {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [self collectTextInView:view into:parts];
    if (parts.count == 0) return nil;
    return YZHNormalizeText([parts componentsJoinedByString:@" "]);
}

- (void)collectTextInView:(UIView *)view into:(NSMutableArray<NSString *> *)parts {
    if (view.tag == kYZHOverlayTag || view.hidden) return;
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        NSString *t = lbl.text ?: lbl.attributedText.string;
        if (t.length > 0) [parts addObject:t];
    } else if ([view isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)view;
        NSString *t = tv.text ?: tv.attributedText.string;
        if (t.length > 0) [parts addObject:t];
    }
    for (CALayer *sublayer in view.layer.sublayers) {
        if ([sublayer isKindOfClass:[CATextLayer class]] && !sublayer.hidden) {
            id str = [(CATextLayer *)sublayer string];
            if ([str isKindOfClass:[NSString class]] && [(NSString *)str length] > 0) {
                [parts addObject:(NSString *)str];
            } else if ([str isKindOfClass:[NSAttributedString class]] && [(NSAttributedString *)str length] > 0) {
                [parts addObject:[(NSAttributedString *)str string]];
            }
        }
    }
    for (UIView *sub in view.subviews) {
        [self collectTextInView:sub into:parts];
    }
}

- (void)tick {
    UIView *cv = [self targetCaptionView];
    if (!cv || !cv.window || cv.hidden) return;

    [self ensureOverlayAttached];

    if (![YZHConfig shared].enabled) {
        _pillView.hidden = YES;
        [self setNativeSubviewsHidden:NO inCaptionView:cv];
        return;
    }

    [self inspectFormat3CaptionsIfChanged];

    // Source 1: Subview text scan (UILabel / UITextView / CATextLayer)
    NSString *detected = [self extractVisibleTextFromView:cv];

    // Source 2: Recent MLCaptionSegment read (handles CoreText drawRect renderers)
    if (detected.length == 0) {
        os_unfair_lock_lock(&gSegmentMapLock);
        YZHCue *cue = gLastRenderedCue;
        CFAbsoluteTime age = CFAbsoluteTimeGetCurrent() - gLastRenderedTime;
        os_unfair_lock_unlock(&gSegmentMapLock);

        if (cue && cue.text.length > 0) {
            CGFloat maxHold = 4.5;
            if (cue.endTime > cue.startTime) {
                CGFloat dur = cue.endTime - cue.startTime;
                maxHold = MIN(8.0, MAX(2.2, dur + 0.6));
            }
            if (age <= maxHold) {
                detected = cue.text;
            }
        }
    }

    if (detected.length == 0 || YZHIsPredominantlyChinese(detected)) {
        _activeEnglish = nil;
        _pillView.hidden = YES;
        [self setNativeSubviewsHidden:NO inCaptionView:cv];
        return;
    }

    if ([detected isEqualToString:_activeEnglish] && !_pillView.hidden) {
        // Keep pre-translating upcoming cues gently
        if (_pretranslateCursor < _sortedCues.count) {
            [self pretranslateNextChunk];
        }
        return;
    }

    _activeEnglish = [detected copy];
    NSString *cached = [[YZHTranslator shared] cachedTranslationForText:detected];
    if (cached.length > 0) {
        [_pillView updateWithChinese:cached english:detected];
        [self setNativeSubviewsHidden:YES inCaptionView:cv];
        return;
    }

    // Show English cleanly until translation arrives (~200-400ms), then swap in Chinese
    __weak typeof(self) weakSelf = self;
    NSString *requested = [detected copy];
    [[YZHTranslator shared] translateText:requested completion:^(NSString * _Nullable translated) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf.activeEnglish isEqualToString:requested]) return;
        UIView *curCV = [strongSelf targetCaptionView];
        if (!curCV || ![YZHConfig shared].enabled) return;
        if (translated.length > 0) {
            [strongSelf.pillView updateWithChinese:translated english:requested];
            [strongSelf setNativeSubviewsHidden:YES inCaptionView:curCV];
        }
    }];
}

- (void)refreshNow {
    _activeEnglish = nil;
    [self tick];
}

@end

#pragma mark - In-App Settings UI (3-Finger Double-Tap)

static UIViewController *YZHTopViewController(void) {
    UIWindow *keyWindow = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] && scene.activationState == UISceneActivationStateForegroundActive) {
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) { keyWindow = w; break; }
            }
        }
        if (keyWindow) break;
    }
    UIViewController *top = keyWindow.rootViewController;
    while (top.presentedViewController) {
        top = top.presentedViewController;
    }
    return top;
}

static void YZHShowLLMConfigAlert(UIViewController *presenter) {
    YZHConfig *cfg = [YZHConfig shared];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"配置 AI 大模型翻译 (OpenAI 兼容)"
                                                                message:@"支持 ZenMux / 硅基流动 / DeepSeek / OpenAI 等接口"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"API Endpoint (如 https://zenmux.ai/api/v1/chat/completions)";
        tf.text = cfg.llmEndpoint;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"API Key (sk-...)";
        tf.text = cfg.llmAPIKey;
        tf.secureTextEntry = YES;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"模型名 (如 gpt-4o-mini / deepseek-chat)";
        tf.text = cfg.llmModel;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"保存并启用 AI 翻译" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        cfg.llmEndpoint = [ac.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        cfg.llmAPIKey = [ac.textFields[1].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        cfg.llmModel = [ac.textFields[2].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        cfg.engine = 1;
        [[YZHTranslator shared] clearCache];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:ac animated:YES completion:nil];
}

static void YZHShowSettingsMenu(void) {
    UIViewController *top = YZHTopViewController();
    if (!top || [top isKindOfClass:[UIAlertController class]]) return;

    YZHConfig *cfg = [YZHConfig shared];
    NSString *status = [NSString stringWithFormat:@"状态：%@ | 模式：%@ | 引擎：%@ | 字号：%.0fpt",
                        cfg.enabled ? @"已开启" : @"已暂停",
                        cfg.displayMode == 0 ? @"中英双语" : @"纯中文",
                        cfg.engine == 0 ? @"Google 免费翻译" : [NSString stringWithFormat:@"AI (%@)", cfg.llmModel],
                        cfg.fontSize];

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"YouTube 中文字幕设置"
                                                                message:status
                                                         preferredStyle:UIAlertControllerStyleAlert];

    [ac addAction:[UIAlertAction actionWithTitle:(cfg.enabled ? @"暂停中文字幕翻译" : @"开启中文字幕翻译")
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        cfg.enabled = !cfg.enabled;
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:(cfg.displayMode == 0 ? @"切换为：纯中文模式" : @"切换为：中英双语模式")
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        cfg.displayMode = (cfg.displayMode == 0) ? 1 : 0;
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:(cfg.engine == 0 ? @"切换引擎：自定义 AI 大模型" : @"切换引擎：Google 免费翻译")
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        if (cfg.engine == 0) {
            if (cfg.llmAPIKey.length == 0) {
                YZHShowLLMConfigAlert(top);
            } else {
                cfg.engine = 1;
                [[YZHTranslator shared] clearCache];
            }
        } else {
            cfg.engine = 0;
            [[YZHTranslator shared] clearCache];
        }
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"配置 AI 大模型 API Key"
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        YZHShowLLMConfigAlert(top);
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"调整字号 (16 → 19 → 23 → 27pt)"
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        if (cfg.fontSize < 18.0) cfg.fontSize = 19.0;
        else if (cfg.fontSize < 22.0) cfg.fontSize = 23.0;
        else if (cfg.fontSize < 26.0) cfg.fontSize = 27.0;
        else cfg.fontSize = 16.0;
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"清空翻译缓存"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(__unused UIAlertAction *a) {
        [[YZHTranslator shared] clearCache];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:ac animated:YES completion:nil];
}

@interface YZHGestureHandler : NSObject
+ (instancetype)shared;
- (void)attachToKeyWindow;
- (void)handleThreeFingerDoubleTap:(UITapGestureRecognizer *)gr;
@end

@implementation YZHGestureHandler

+ (instancetype)shared {
    static YZHGestureHandler *h = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        h = [[YZHGestureHandler alloc] init];
    });
    return h;
}

- (void)attachToKeyWindow {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            BOOL already = NO;
            for (UIGestureRecognizer *gr in w.gestureRecognizers) {
                if ([gr.name isEqualToString:@"YZHThreeFingerDoubleTap"]) {
                    already = YES;
                    break;
                }
            }
            if (!already) {
                UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleThreeFingerDoubleTap:)];
                tap.numberOfTouchesRequired = 3;
                tap.numberOfTapsRequired = 2;
                tap.cancelsTouchesInView = NO;
                tap.name = @"YZHThreeFingerDoubleTap";
                [w addGestureRecognizer:tap];
            }
        }
    }
}

- (void)handleThreeFingerDoubleTap:(UITapGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateRecognized) {
        YZHShowSettingsMenu();
    }
}

@end

#pragma mark - Dynamic Runtime Swizzling (Zero Substrate Dependency)

static BOOL YZHSwizzleInstanceMethod(Class cls, SEL origSel, IMP newImp, IMP *outOrigImp) {
    if (!cls) return NO;
    Method m = class_getInstanceMethod(cls, origSel);
    if (!m) return NO;
    IMP oldImp = method_getImplementation(m);
    if (outOrigImp) *outOrigImp = oldImp;
    const char *types = method_getTypeEncoding(m);
    if (class_addMethod(cls, origSel, newImp, types)) {
        // Method was inherited; newly added override on cls
        return YES;
    }
    method_setImplementation(m, newImp);
    return YES;
}

// Hook 1: MLCaptionSegment -text
typedef NSString *(*YZHSegmentTextIMP)(id, SEL);
static YZHSegmentTextIMP gOrigSegmentTextIMP = NULL;

static NSString *YZH_MLCaptionSegment_text(id self, SEL _cmd) {
    NSString *result = gOrigSegmentTextIMP ? gOrigSegmentTextIMP(self, _cmd) : nil;
    if ([result isKindOfClass:[NSString class]] && result.length > 0) {
        YZHRecordSegmentRead(self, result);
    }
    return result;
}

// Hook 2: YTCaptionViewController / YTFormat3CaptionViewController -viewDidLayoutSubviews
typedef void (*YZHViewDidLayoutIMP)(id, SEL);
static YZHViewDidLayoutIMP gOrigCaptionVCLayoutIMP = NULL;

static void YZH_CaptionVC_viewDidLayoutSubviews(id self, SEL _cmd) {
    if (gOrigCaptionVCLayoutIMP) {
        gOrigCaptionVCLayoutIMP(self, _cmd);
    }
    if (![self isKindOfClass:[UIViewController class]]) return;
    YZHCaptionCoordinator *coord = objc_getAssociatedObject(self, kYZHCoordinatorKey);
    if (!coord) {
        coord = [[YZHCaptionCoordinator alloc] initWithCaptionVC:(UIViewController *)self];
        objc_setAssociatedObject(self, kYZHCoordinatorKey, coord, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [coord ensureOverlayAttached];
}

static void YZHInstallHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class segCls = NSClassFromString(@"MLCaptionSegment");
        if (segCls) {
            YZHSwizzleInstanceMethod(segCls, @selector(text), (IMP)YZH_MLCaptionSegment_text, (IMP *)&gOrigSegmentTextIMP);
        }

        Class cvcCls = NSClassFromString(@"YTFormat3CaptionViewController");
        if (!cvcCls) {
            cvcCls = NSClassFromString(@"YTCaptionViewController");
        }
        if (cvcCls) {
            YZHSwizzleInstanceMethod(cvcCls, @selector(viewDidLayoutSubviews), (IMP)YZH_CaptionVC_viewDidLayoutSubviews, (IMP *)&gOrigCaptionVCLayoutIMP);
        }

        [[YZHGestureHandler shared] attachToKeyWindow];
    });
}

__attribute__((constructor))
static void YZHInit(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(__unused NSNotification *note) {
        YZHInstallHooks();
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(__unused NSNotification *note) {
        [[YZHGestureHandler shared] attachToKeyWindow];
    }];
}

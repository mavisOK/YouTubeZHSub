//
//  YouTubeZHSub.m
//  Standalone sideload-safe real-time Chinese / Bilingual subtitle tweak
//  for YouTube iOS / iPadOS (19.x - 21.x+).
//
//  Zero jailbreak / CydiaSubstrate / ElleKit dependencies.
//  Uses pure Objective-C runtime swizzling via __attribute__((constructor)).
//  Caption text is read only from public UIKit / CoreAnimation APIs.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <os/lock.h>

#pragma mark - Configuration

static NSString * const kYZHPrefEnabled      = @"YZH_Enabled";
static NSString * const kYZHPrefDisplayMode  = @"YZH_DisplayMode";   // 0 = Bilingual, 1 = Chinese Only
static NSString * const kYZHPrefEngine       = @"YZH_Engine";        // 0 = Google Free, 1 = OpenAI-Compatible LLM
static NSString * const kYZHPrefLLMEndpoint  = @"YZH_LLMEndpoint";
static NSString * const kYZHPrefLLMAPIKey    = @"YZH_LLMAPIKey";
static NSString * const kYZHPrefLLMModel     = @"YZH_LLMModel";
static NSString * const kYZHPrefFontSize     = @"YZH_FontSize";
static NSString * const kYZHPrefShowFloatButton = @"YZH_ShowFloatButton";

static const NSInteger kYZHOverlayTag = 0x595A4853; // 'YZHS'
static const NSInteger kYZHFloatTag = 0x595A4846; // 'YZHF'

@interface YZHConfig : NSObject
+ (instancetype)shared;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) NSInteger displayMode;
@property (nonatomic, assign) NSInteger engine;
@property (nonatomic, copy) NSString *llmEndpoint;
@property (nonatomic, copy) NSString *llmAPIKey;
@property (nonatomic, copy) NSString *llmModel;
@property (nonatomic, assign) CGFloat fontSize;
@property (nonatomic, assign) BOOL showFloatButton;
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
        kYZHPrefFontSize: @19.0,
        kYZHPrefShowFloatButton: @YES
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

- (BOOL)showFloatButton { return [[NSUserDefaults standardUserDefaults] boolForKey:kYZHPrefShowFloatButton]; }
- (void)setShowFloatButton:(BOOL)showFloatButton { [[NSUserDefaults standardUserDefaults] setBool:showFloatButton forKey:kYZHPrefShowFloatButton]; }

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

static NSString *YZHTruncate(NSString *text, NSUInteger maxLen) {
    if (![text isKindOfClass:[NSString class]] || text.length == 0) return @"（无）";
    if (text.length <= maxLen) return text;
    return [[text substringToIndex:maxLen] stringByAppendingString:@"…"];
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

#pragma mark - Diagnostics

static BOOL gYZHCaptionViewFound = NO;
static NSString *gYZHLastDetectedCaption = nil;
static NSString *gYZHCaptionSource = @"无";
static NSString *gYZHTranslationStatus = @"空闲";

static void YZHSetDiagnostics(BOOL found, NSString * _Nullable text) {
    gYZHCaptionViewFound = found;
    if (text.length > 0) gYZHLastDetectedCaption = [text copy];
}

static os_unfair_lock gYZHSegmentLock = OS_UNFAIR_LOCK_INIT;
static NSString *gYZHSegmentCaption = nil;
static CFTimeInterval gYZHSegmentCaptionTime = 0;

static void YZHRecordSegmentCaption(NSString *copied) {
    if (copied.length == 0) return;
    CFTimeInterval now = CACurrentMediaTime();
    os_unfair_lock_lock(&gYZHSegmentLock);
    if (gYZHSegmentCaption.length > 0 && (now - gYZHSegmentCaptionTime) <= 0.35) {
        if ([gYZHSegmentCaption containsString:copied]) {
            // Keep the existing combined line.
        } else if ([copied containsString:gYZHSegmentCaption]) {
            gYZHSegmentCaption = copied;
        } else {
            gYZHSegmentCaption = [[NSString stringWithFormat:@"%@ %@", gYZHSegmentCaption, copied] copy];
        }
    } else {
        gYZHSegmentCaption = copied;
    }
    gYZHSegmentCaptionTime = now;
    os_unfair_lock_unlock(&gYZHSegmentLock);
}

static NSString *YZHFreshSegmentCaption(void) {
    os_unfair_lock_lock(&gYZHSegmentLock);
    NSString *text = gYZHSegmentCaption;
    CFTimeInterval age = CACurrentMediaTime() - gYZHSegmentCaptionTime;
    os_unfair_lock_unlock(&gYZHSegmentLock);
    if (text.length == 0 || age > 6.0) return nil;
    return text;
}

#pragma mark - Safe Text Extraction

static BOOL YZHMethodReturnsObjectNoArgs(id obj, SEL sel) {
    if (!obj || !sel) return NO;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m) return NO;
    if (method_getNumberOfArguments(m) != 2) return NO;
    const char *types = method_getTypeEncoding(m);
    return (types && types[0] == '@');
}

static NSString *YZHStringFromUnknownTextValue(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        return (NSString *)value;
    }
    if ([value isKindOfClass:[NSAttributedString class]]) {
        return [(NSAttributedString *)value string];
    }
    return nil;
}

static NSString *YZHSafeCallObjectGetter(id obj, SEL sel) {
    if (!YZHMethodReturnsObjectNoArgs(obj, sel)) return nil;
    @try {
        id value = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
        return YZHStringFromUnknownTextValue(value);
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static void YZHCollectSafeTextInLayer(CALayer *layer, NSMutableArray<NSString *> *parts, NSInteger depth) {
    if (!layer || depth > 8 || layer.hidden) return;
    @try {
        if ([layer isKindOfClass:[CATextLayer class]]) {
            NSString *layerText = YZHStringFromUnknownTextValue([(CATextLayer *)layer string]);
            if (layerText.length > 0) [parts addObject:layerText];
        }
        for (CALayer *sublayer in layer.sublayers) {
            YZHCollectSafeTextInLayer(sublayer, parts, depth + 1);
        }
    } @catch (__unused NSException *e) {
        return;
    }
}

static void YZHCollectSafeTextInView(UIView *view, NSMutableArray<NSString *> *parts) {
    if (!view || view.tag == kYZHOverlayTag) return;
    @try {
        if (view.hidden) return;

        if ([view isKindOfClass:[UILabel class]]) {
            UILabel *lbl = (UILabel *)view;
            NSString *t = lbl.text;
            if (t.length == 0) t = lbl.attributedText.string;
            if (t.length > 0) [parts addObject:t];
        } else if ([view isKindOfClass:[UITextView class]]) {
            UITextView *tv = (UITextView *)view;
            NSString *t = tv.text;
            if (t.length == 0) t = tv.attributedText.string;
            if (t.length > 0) [parts addObject:t];
        } else {
            NSString *acc = view.accessibilityLabel;
            if ([acc isKindOfClass:[NSString class]] && acc.length > 0) {
                [parts addObject:acc];
            }
            NSString *attr = YZHSafeCallObjectGetter(view, @selector(attributedText));
            if (attr.length > 0) {
                [parts addObject:attr];
            } else {
                NSString *plain = YZHSafeCallObjectGetter(view, @selector(text));
                if (plain.length > 0) [parts addObject:plain];
            }
        }

        YZHCollectSafeTextInLayer(view.layer, parts, 0);

        for (UIView *sub in view.subviews) {
            YZHCollectSafeTextInView(sub, parts);
        }
    } @catch (__unused NSException *e) {
        return;
    }
}

static NSString *YZHExtractVisibleTextFromView(UIView *view) {
    if (!view) return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    YZHCollectSafeTextInView(view, parts);
    if (parts.count == 0) return nil;
    NSString *joined = YZHNormalizeText([parts componentsJoinedByString:@" "]);
    return joined.length > 0 ? joined : nil;
}

static void YZHCollectCaptionViews(UIView *view, NSMutableArray<UIView *> *out);
@class YZHSubtitlePillView;
@class YZHFloatingSettingsButton;
static void YZHPresentSubtitleLookup(YZHSubtitlePillView *pill);
static void YZHShowSettingsMenu(void);
static void YZHEnsureGlobalOverlay(void);

#pragma mark - Native-Styled Subtitle Pill Overlay

static const NSInteger kYZHPassthroughTag = 0x595A4850; // 'YZHP'

@interface YZHPassthroughOverlayView : UIView
@property (nonatomic, weak) YZHSubtitlePillView *pillView;
@property (nonatomic, weak) YZHFloatingSettingsButton *floatButton;
- (void)ensureFloatingButton;
@end

@interface YZHSubtitlePillView : UIView
@property (nonatomic, strong) UILabel *zhLabel;
@property (nonatomic, strong) UILabel *enLabel;
@property (nonatomic, copy) NSString *currentEnglish;
@property (nonatomic, copy) NSString *currentChinese;
- (void)updateWithChinese:(nullable NSString *)zh english:(nullable NSString *)en;
- (CGSize)preferredSizeForMaxWidth:(CGFloat)maxWidth;
- (void)handleLookupTap:(UITapGestureRecognizer *)gr;
@end

@implementation YZHSubtitlePillView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = kYZHOverlayTag;
        self.userInteractionEnabled = YES;
        self.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.78];
        self.layer.cornerRadius = 7.0;
        self.layer.masksToBounds = YES;
        self.hidden = YES;
        self.translatesAutoresizingMaskIntoConstraints = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleLookupTap:)];
        tap.cancelsTouchesInView = YES;
        [self addGestureRecognizer:tap];

        _zhLabel = [[UILabel alloc] init];
        _zhLabel.numberOfLines = 0;
        _zhLabel.textAlignment = NSTextAlignmentCenter;
        _zhLabel.textColor = [UIColor colorWithRed:1.0 green:0.95 blue:0.78 alpha:0.96];
        _zhLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        _zhLabel.shadowOffset = CGSizeMake(0, 1);

        _enLabel = [[UILabel alloc] init];
        _enLabel.numberOfLines = 0;
        _enLabel.textAlignment = NSTextAlignmentCenter;
        _enLabel.textColor = [UIColor whiteColor];
        _enLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        _enLabel.shadowOffset = CGSizeMake(0, 1);

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[_enLabel, _zhLabel]];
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
    _enLabel.font = [UIFont systemFontOfSize:sz weight:UIFontWeightSemibold];
    _zhLabel.font = [UIFont systemFontOfSize:MAX(12.0, sz - 2.0) weight:UIFontWeightMedium];
    _enLabel.textColor = [UIColor whiteColor];
    _zhLabel.textColor = [UIColor colorWithRed:1.0 green:0.95 blue:0.78 alpha:0.96];

    BOOL showZH = (zh.length > 0);
    BOOL showEN = (cfg.displayMode == 0 && en.length > 0);

    self.currentEnglish = en ?: @"";
    self.currentChinese = zh ?: @"";
    _zhLabel.text = zh;
    _zhLabel.hidden = !showZH;
    _enLabel.text = en;
    _enLabel.hidden = !showEN;

    self.hidden = (!showZH && !showEN);
}

- (CGSize)preferredSizeForMaxWidth:(CGFloat)maxWidth {
    CGFloat inner = MAX(40.0, maxWidth - 24.0);
    _zhLabel.preferredMaxLayoutWidth = inner;
    _enLabel.preferredMaxLayoutWidth = inner;
    CGSize fit = [self systemLayoutSizeFittingSize:CGSizeMake(maxWidth, UILayoutFittingCompressedSize.height)
                     withHorizontalFittingPriority:UILayoutPriorityRequired
                           verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    if (fit.width < 1.0 || fit.height < 1.0) {
        fit = [self sizeThatFits:CGSizeMake(maxWidth, CGFLOAT_MAX)];
    }
    fit.width = MIN(maxWidth, MAX(fit.width, 80.0));
    fit.height = MAX(fit.height, 28.0);
    return fit;
}

- (void)handleLookupTap:(UITapGestureRecognizer *)gr {
    @try {
        if (gr.state == UIGestureRecognizerStateRecognized) {
            YZHPresentSubtitleLookup(self);
        }
    } @catch (__unused NSException *e) {
        return;
    }
}

@end

@interface YZHFloatingSettingsButton : UIButton
- (void)handleTap:(UITapGestureRecognizer *)gr;
- (void)handlePan:(UIPanGestureRecognizer *)gr;
@end

@implementation YZHFloatingSettingsButton {
    BOOL _dragged;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.tag = kYZHFloatTag;
        self.userInteractionEnabled = YES;
        self.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.62];
        self.layer.cornerRadius = 19.0;
        self.layer.masksToBounds = YES;
        self.layer.borderWidth = 0.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
        [self setTitle:@"译" forState:UIControlStateNormal];
        [self setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        self.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
        self.hidden = ![YZHConfig shared].showFloatButton;

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        [self addGestureRecognizer:tap];
        [self addGestureRecognizer:pan];
    }
    return self;
}

- (void)handleTap:(UITapGestureRecognizer *)gr {
    @try {
        if (gr.state == UIGestureRecognizerStateRecognized && !_dragged) {
            YZHShowSettingsMenu();
        }
        _dragged = NO;
    } @catch (__unused NSException *e) {
        return;
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)gr {
    @try {
        UIView *host = self.superview;
        if (!host) return;
        CGPoint translation = [gr translationInView:host];
        if (gr.state == UIGestureRecognizerStateBegan) {
            _dragged = NO;
        }
        if (fabs(translation.x) > 3.0 || fabs(translation.y) > 3.0) {
            _dragged = YES;
        }
        CGPoint center = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);
        CGFloat half = self.bounds.size.width / 2.0;
        center.x = MIN(MAX(center.x, half + 6.0), host.bounds.size.width - half - 6.0);
        center.y = MIN(MAX(center.y, half + 18.0), host.bounds.size.height - half - 18.0);
        self.center = center;
        [gr setTranslation:CGPointZero inView:host];
    } @catch (__unused NSException *e) {
        return;
    }
}

@end

@implementation YZHPassthroughOverlayView

- (void)ensureFloatingButton {
    YZHFloatingSettingsButton *button = self.floatButton;
    if (!button || button.superview != self) {
        UIView *existing = [self viewWithTag:kYZHFloatTag];
        if ([existing isKindOfClass:[YZHFloatingSettingsButton class]]) {
            button = (YZHFloatingSettingsButton *)existing;
        } else {
            button = [[YZHFloatingSettingsButton alloc] initWithFrame:CGRectMake(0, 0, 38.0, 38.0)];
            CGFloat x = self.bounds.size.width - 38.0 - 12.0;
            CGFloat y = MAX(72.0, self.bounds.size.height * 0.38);
            button.frame = CGRectMake(x, y, 38.0, 38.0);
            [self addSubview:button];
        }
        self.floatButton = button;
    }
    button.hidden = ![YZHConfig shared].showFloatButton;
    [self bringSubviewToFront:button];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    YZHFloatingSettingsButton *button = self.floatButton;
    if (button && !button.hidden && button.alpha > 0.01 && button.userInteractionEnabled) {
        CGPoint buttonPoint = [self convertPoint:point toView:button];
        if ([button pointInside:buttonPoint withEvent:event]) {
            UIView *hit = [button hitTest:buttonPoint withEvent:event];
            return hit ?: button;
        }
    }

    YZHSubtitlePillView *pill = self.pillView;
    if (pill && !pill.hidden && pill.alpha > 0.01 && pill.userInteractionEnabled) {
        CGPoint pillPoint = [self convertPoint:point toView:pill];
        if ([pill pointInside:pillPoint withEvent:event]) {
            UIView *hit = [pill hitTest:pillPoint withEvent:event];
            return hit ?: pill;
        }
    }
    return nil;
}

@end

static UIWindow *YZHKeyWindow(void) {
    UIWindow *keyWindow = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) return window;
            if (!keyWindow) keyWindow = window;
        }
    }
    return keyWindow;
}

static void YZHEnsureGlobalOverlay(void) {
    @try {
        UIWindow *window = YZHKeyWindow();
        if (!window) return;
        UIView *existing = [window viewWithTag:kYZHPassthroughTag];
        YZHPassthroughOverlayView *overlay = nil;
        if ([existing isKindOfClass:[YZHPassthroughOverlayView class]]) {
            overlay = (YZHPassthroughOverlayView *)existing;
        } else {
            overlay = [[YZHPassthroughOverlayView alloc] initWithFrame:window.bounds];
            overlay.tag = kYZHPassthroughTag;
            overlay.backgroundColor = [UIColor clearColor];
            overlay.opaque = NO;
            overlay.userInteractionEnabled = YES;
            overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [window addSubview:overlay];
        }
        overlay.frame = window.bounds;
        [overlay ensureFloatingButton];
        [window bringSubviewToFront:overlay];
    } @catch (__unused NSException *e) {
        return;
    }
}

#pragma mark - Caption Overlay Coordinator

static const void *kYZHCoordinatorKey = &kYZHCoordinatorKey;

@interface YZHCaptionCoordinator : NSObject
@property (nonatomic, weak) UIViewController *captionVC;
@property (nonatomic, weak) UIView *scannedCaptionView;
@property (nonatomic, copy) NSString *activeEnglish;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, weak) YZHSubtitlePillView *pillView;
- (instancetype)initWithCaptionVC:(UIViewController * _Nullable)vc captionView:(UIView * _Nullable)captionView;
- (void)ensureOverlayAttached;
- (void)tick;
@end

@implementation YZHCaptionCoordinator

- (instancetype)initWithCaptionVC:(UIViewController *)vc captionView:(UIView *)captionView {
    self = [super init];
    if (self) {
        _captionVC = vc;
        _scannedCaptionView = captionView;
        __weak typeof(self) weakSelf = self;
        _pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer * _Nonnull timer) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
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

- (nullable UIView *)findCaptionViewInTree:(UIView *)root {
    if (!root) return nil;
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    YZHCollectCaptionViews(root, found);
    for (UIView *view in found) {
        if (!view.hidden && view.bounds.size.width > 8.0) return view;
    }
    return found.firstObject;
}

- (nullable UIView *)targetCaptionView {
    @try {
        UIView *scanned = _scannedCaptionView;
        if (scanned && scanned.window && !scanned.hidden) return scanned;

        UIViewController *vc = _captionVC;
        if (vc && vc.isViewLoaded && vc.view) {
            UIView *nested = [self findCaptionViewInTree:vc.view];
            return nested ?: vc.view;
        }
    } @catch (__unused NSException *e) {
        return nil;
    }
    return nil;
}

- (nullable UIView *)targetHostView {
    @try {
        UIViewController *vc = _captionVC;
        if (vc && vc.isViewLoaded && vc.view) return vc.view;

        UIView *captionView = [self targetCaptionView];
        if (captionView.superview) return captionView.superview;
        return captionView;
    } @catch (__unused NSException *e) {
        return nil;
    }
}

- (BOOL)hostIsPresentable:(UIView *)host {
    if (!host || host.hidden || !host.window) return NO;
    if (host.bounds.size.height < 120.0) return NO;
    return YES;
}

- (nullable YZHPassthroughOverlayView *)passthroughOverlayInWindow:(UIWindow *)window {
    if (!window) return nil;
    UIView *existing = [window viewWithTag:kYZHPassthroughTag];
    YZHPassthroughOverlayView *overlay = nil;
    if ([existing isKindOfClass:[YZHPassthroughOverlayView class]]) {
        overlay = (YZHPassthroughOverlayView *)existing;
    } else {
        overlay = [[YZHPassthroughOverlayView alloc] initWithFrame:window.bounds];
        overlay.tag = kYZHPassthroughTag;
        overlay.backgroundColor = [UIColor clearColor];
        overlay.opaque = NO;
        overlay.userInteractionEnabled = YES;
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [window addSubview:overlay];
    }
    overlay.frame = window.bounds;
    [overlay ensureFloatingButton];
    [window bringSubviewToFront:overlay];
    return overlay;
}

- (void)layoutPill:(YZHSubtitlePillView *)pill inHost:(UIView *)host {
    if (!pill || !host || !host.window) return;
    UIView *overlay = pill.superview ?: host.window;
    CGRect videoRect = [host convertRect:host.bounds toView:overlay];
    CGFloat maxW = MAX(80.0, videoRect.size.width * 0.90);
    CGSize fit = [pill preferredSizeForMaxWidth:maxW];
    CGFloat x = CGRectGetMinX(videoRect) + (videoRect.size.width - fit.width) / 2.0;
    CGFloat y = CGRectGetMaxY(videoRect) - fit.height - 18.0;
    if (y < CGRectGetMinY(videoRect) + 8.0) y = CGRectGetMinY(videoRect) + 8.0;
    pill.frame = CGRectMake(x, y, fit.width, fit.height);
}

- (void)ensureOverlayAttached {
    UIView *host = [self targetHostView];
    if (![self hostIsPresentable:host]) {
        _pillView.hidden = YES;
        return;
    }
    @try {
        YZHPassthroughOverlayView *overlay = [self passthroughOverlayInWindow:host.window];
        if (!overlay) return;
        YZHSubtitlePillView *pill = overlay.pillView;
        if (!pill || pill.superview != overlay) {
            UIView *existing = [overlay viewWithTag:kYZHOverlayTag];
            if ([existing isKindOfClass:[YZHSubtitlePillView class]]) {
                pill = (YZHSubtitlePillView *)existing;
            } else {
                pill = [[YZHSubtitlePillView alloc] initWithFrame:CGRectZero];
                [overlay addSubview:pill];
            }
            overlay.pillView = pill;
        }
        _pillView = pill;
        [self layoutPill:pill inHost:host];
        [overlay bringSubviewToFront:pill];
    } @catch (__unused NSException *e) {
        return;
    }
}

- (void)setNativeCaptionHidden:(BOOL)hidden {
    UIView *cv = [self targetCaptionView];
    if (!cv) return;
    @try {
        cv.alpha = hidden ? 0.0 : 1.0;
        for (UIView *sub in cv.subviews) {
            if (sub.tag == kYZHOverlayTag || sub.tag == kYZHPassthroughTag) continue;
            sub.alpha = hidden ? 0.0 : 1.0;
        }
    } @catch (__unused NSException *e) {
        return;
    }
}

- (void)tick {
    @try {
        UIView *cv = [self targetCaptionView];
        UIView *host = [self targetHostView];
        if (!cv || ![self hostIsPresentable:host]) {
            YZHSetDiagnostics(NO, gYZHLastDetectedCaption);
            _pillView.hidden = YES;
            [self setNativeCaptionHidden:NO];
            return;
        }

        YZHSetDiagnostics(YES, gYZHLastDetectedCaption);
        [self ensureOverlayAttached];

        if (![YZHConfig shared].enabled) {
            _pillView.hidden = YES;
            gYZHTranslationStatus = @"已暂停";
            [self setNativeCaptionHidden:NO];
            return;
        }

        NSString *segmentText = YZHFreshSegmentCaption();
        NSString *uiText = YZHExtractVisibleTextFromView(cv);
        NSString *detected = nil;
        if (segmentText.length > 0) {
            detected = YZHNormalizeText(segmentText);
            gYZHCaptionSource = @"MLCaptionSegment";
        } else if (uiText.length > 0) {
            detected = uiText;
            gYZHCaptionSource = @"UIKit";
        } else {
            gYZHCaptionSource = @"无";
        }
        if (detected.length > 0) {
            YZHSetDiagnostics(YES, detected);
        }

        if (detected.length == 0 || YZHIsPredominantlyChinese(detected)) {
            _activeEnglish = nil;
            _pillView.hidden = YES;
            gYZHTranslationStatus = detected.length == 0 ? @"等待字幕" : @"已是中文";
            [self setNativeCaptionHidden:NO];
            return;
        }

        if ([detected isEqualToString:_activeEnglish] && !_pillView.hidden) {
            [self layoutPill:_pillView inHost:host];
            return;
        }

        _activeEnglish = [detected copy];
        NSString *cached = [[YZHTranslator shared] cachedTranslationForText:detected];
        if (cached.length > 0) {
            [_pillView updateWithChinese:cached english:detected];
            [self layoutPill:_pillView inHost:host];
            if (!_pillView.hidden) {
                gYZHTranslationStatus = @"已显示";
                [self setNativeCaptionHidden:YES];
            }
            return;
        }

        gYZHTranslationStatus = @"翻译中";
        __weak typeof(self) weakSelf = self;
        NSString *requested = [detected copy];
        [[YZHTranslator shared] translateText:requested completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || ![strongSelf.activeEnglish isEqualToString:requested]) return;
            if (![YZHConfig shared].enabled) return;
            UIView *curHost = [strongSelf targetHostView];
            if (![strongSelf hostIsPresentable:curHost]) return;
            if (translated.length > 0) {
                [strongSelf ensureOverlayAttached];
                [strongSelf.pillView updateWithChinese:translated english:requested];
                [strongSelf layoutPill:strongSelf.pillView inHost:curHost];
                if (!strongSelf.pillView.hidden) {
                    gYZHTranslationStatus = @"已显示";
                    [strongSelf setNativeCaptionHidden:YES];
                }
            } else {
                gYZHTranslationStatus = @"翻译失败";
            }
        }];
    } @catch (__unused NSException *e) {
        return;
    }
}

@end

#pragma mark - Window Scan Fallback

static void YZHCollectCaptionViews(UIView *view, NSMutableArray<UIView *> *out) {
    if (!view) return;
    @try {
        NSString *name = NSStringFromClass(view.class);
        if ([name containsString:@"CaptionView"] && view.tag != kYZHOverlayTag) {
            [out addObject:view];
        }
        for (UIView *sub in view.subviews) {
            YZHCollectCaptionViews(sub, out);
        }
    } @catch (__unused NSException *e) {
        return;
    }
}

@interface YZHCaptionScanner : NSObject
+ (instancetype)shared;
- (void)start;
- (void)scanNow;
@end

@implementation YZHCaptionScanner {
    NSTimer *_timer;
    YZHCaptionCoordinator *_fallbackCoordinator;
}

+ (instancetype)shared {
    static YZHCaptionScanner *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[YZHCaptionScanner alloc] init];
    });
    return instance;
}

- (void)start {
    if (_timer) return;
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.40 repeats:YES block:^(__unused NSTimer *timer) {
        [weakSelf scanNow];
    }];
}

- (void)scanNow {
    @try {
        NSMutableArray<UIView *> *found = [NSMutableArray array];
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                YZHCollectCaptionViews(window, found);
            }
        }

        UIView *best = nil;
        for (UIView *view in found) {
            if (view.window && !view.hidden && view.alpha > 0.01 && view.bounds.size.width > 8.0) {
                best = view;
                break;
            }
        }

        if (!best) {
            YZHSetDiagnostics(NO, gYZHLastDetectedCaption);
            return;
        }

        YZHSetDiagnostics(YES, gYZHLastDetectedCaption);
        if (!_fallbackCoordinator) {
            _fallbackCoordinator = [[YZHCaptionCoordinator alloc] initWithCaptionVC:nil captionView:best];
        } else {
            _fallbackCoordinator.scannedCaptionView = best;
        }
        [_fallbackCoordinator tick];
    } @catch (__unused NSException *e) {
        return;
    }
}

@end

#pragma mark - Vocabulary Book + Tap-to-Lookup

static NSString * const kYZHVocabBookKey = @"YZH_VocabBook";

static UIViewController *YZHTopViewController(void);

static void YZHPresentAlertController(UIAlertController *ac) {
    @try {
        UIViewController *top = YZHTopViewController();
        if (!top || !ac) return;
        if (ac.popoverPresentationController) {
            UIView *source = top.view ?: ac.view;
            ac.popoverPresentationController.sourceView = source;
            ac.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(source.bounds), CGRectGetMidY(source.bounds), 1.0, 1.0);
            ac.popoverPresentationController.permittedArrowDirections = 0;
        }
        [top presentViewController:ac animated:YES completion:nil];
    } @catch (__unused NSException *e) {
        return;
    }
}

static NSArray<NSDictionary *> *YZHVocabEntries(void) {
    NSArray *raw = [[NSUserDefaults standardUserDefaults] arrayForKey:kYZHVocabBookKey];
    if (![raw isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (id item in raw) {
        if ([item isKindOfClass:[NSDictionary class]]) [out addObject:item];
    }
    return out;
}

static void YZHSaveVocabEntries(NSArray<NSDictionary *> *entries) {
    [[NSUserDefaults standardUserDefaults] setObject:entries ?: @[] forKey:kYZHVocabBookKey];
}

static void YZHAddVocabEntry(NSDictionary *entry) {
    if (![entry isKindOfClass:[NSDictionary class]]) return;
    NSMutableArray *all = [YZHVocabEntries() mutableCopy];
    [all insertObject:entry atIndex:0];
    YZHSaveVocabEntries(all);
}

static NSArray<NSString *> *YZHUniqueEnglishWords(NSString *sentence) {
    if (sentence.length == 0) return @[];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
    NSMutableString *current = [NSMutableString string];
    void (^flush)(void) = ^{
        if (current.length >= 2) {
            NSString *word = [current.lowercaseString copy];
            if (![seen containsObject:word]) {
                [seen addObject:word];
                [words addObject:word];
            }
        }
        [current setString:@""];
    };
    for (NSUInteger i = 0; i < sentence.length; i++) {
        unichar c = [sentence characterAtIndex:i];
        if ([letters characterIsMember:c]) {
            [current appendFormat:@"%C", c];
        } else {
            flush();
            if (words.count >= 12) break;
        }
    }
    if (words.count < 12) flush();
    if (words.count > 12) {
        return [words subarrayWithRange:NSMakeRange(0, 12)];
    }
    return words;
}

static NSString *YZHExportVocabText(void) {
    NSMutableString *out = [NSMutableString string];
    for (NSDictionary *entry in YZHVocabEntries()) {
        NSString *word = [entry[@"word"] isKindOfClass:[NSString class]] ? entry[@"word"] : @"";
        NSString *phonetic = [entry[@"phonetic"] isKindOfClass:[NSString class]] ? entry[@"phonetic"] : @"";
        NSString *zh = [entry[@"zh"] isKindOfClass:[NSString class]] ? entry[@"zh"] : @"";
        NSString *enDef = [entry[@"enDef"] isKindOfClass:[NSString class]] ? entry[@"enDef"] : @"";
        NSString *sentenceEn = [entry[@"sentenceEn"] isKindOfClass:[NSString class]] ? entry[@"sentenceEn"] : @"";
        NSString *sentenceZh = [entry[@"sentenceZh"] isKindOfClass:[NSString class]] ? entry[@"sentenceZh"] : @"";
        [out appendFormat:@"%@ %@\n%@\n%@\nEN: %@\nZH: %@\n\n", word, phonetic, zh, enDef, sentenceEn, sentenceZh];
    }
    return out;
}

@interface YZHVocabBookController : UITableViewController
@end

@implementation YZHVocabBookController {
    NSMutableArray<NSDictionary *> *_entries;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"我的生词本";
    _entries = [YZHVocabEntries() mutableCopy];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"关闭" style:UIBarButtonItemStylePlain target:self action:@selector(closeBook)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"复制全部导出" style:UIBarButtonItemStylePlain target:self action:@selector(copyAll)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 88.0;
}

- (void)closeBook {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)copyAll {
    @try {
        [UIPasteboard generalPasteboard].string = YZHExportVocabText();
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"已复制全部生词"
                                                                    message:@"生词本内容已复制到剪贴板，可直接粘贴导出。"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
    } @catch (__unused NSException *e) {
        return;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"vocab"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"vocab"];
        cell.textLabel.numberOfLines = 0;
        cell.detailTextLabel.numberOfLines = 0;
    }
    NSDictionary *entry = _entries[(NSUInteger)indexPath.row];
    NSString *word = [entry[@"word"] isKindOfClass:[NSString class]] ? entry[@"word"] : @"";
    NSString *phonetic = [entry[@"phonetic"] isKindOfClass:[NSString class]] ? entry[@"phonetic"] : @"";
    NSString *zh = [entry[@"zh"] isKindOfClass:[NSString class]] ? entry[@"zh"] : @"";
    NSString *sentenceEn = [entry[@"sentenceEn"] isKindOfClass:[NSString class]] ? entry[@"sentenceEn"] : @"";
    cell.textLabel.text = phonetic.length > 0 ? [NSString stringWithFormat:@"%@  %@", word, phonetic] : word;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", zh, sentenceEn];
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return YES;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    if (indexPath.row < 0 || (NSUInteger)indexPath.row >= _entries.count) return;
    [_entries removeObjectAtIndex:(NSUInteger)indexPath.row];
    YZHSaveVocabEntries(_entries);
    [tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
}

@end

static void YZHShowVocabBook(void) {
    @try {
        UIViewController *top = YZHTopViewController();
        if (!top) return;
        YZHVocabBookController *book = [[YZHVocabBookController alloc] initWithStyle:UITableViewStyleInsetGrouped];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:book];
        nav.modalPresentationStyle = UIModalPresentationFormSheet;
        [top presentViewController:nav animated:YES completion:nil];
    } @catch (__unused NSException *e) {
        return;
    }
}

static NSString *YZHParseDictionaryPhonetic(id json) {
    if (![json isKindOfClass:[NSArray class]] || [(NSArray *)json count] == 0) return @"";
    NSDictionary *first = [(NSArray *)json firstObject];
    if (![first isKindOfClass:[NSDictionary class]]) return @"";
    if ([first[@"phonetic"] isKindOfClass:[NSString class]] && [first[@"phonetic"] length] > 0) {
        return first[@"phonetic"];
    }
    NSArray *phonetics = first[@"phonetics"];
    if ([phonetics isKindOfClass:[NSArray class]]) {
        for (id item in phonetics) {
            if ([item isKindOfClass:[NSDictionary class]] && [item[@"text"] isKindOfClass:[NSString class]] && [item[@"text"] length] > 0) {
                return item[@"text"];
            }
        }
    }
    return @"";
}

static NSString *YZHParseDictionaryDefinition(id json) {
    if (![json isKindOfClass:[NSArray class]] || [(NSArray *)json count] == 0) return @"";
    NSDictionary *first = [(NSArray *)json firstObject];
    if (![first isKindOfClass:[NSDictionary class]]) return @"";
    NSArray *meanings = first[@"meanings"];
    if (![meanings isKindOfClass:[NSArray class]]) return @"";
    for (id meaning in meanings) {
        if (![meaning isKindOfClass:[NSDictionary class]]) continue;
        NSArray *defs = meaning[@"definitions"];
        if (![defs isKindOfClass:[NSArray class]] || defs.count == 0) continue;
        NSDictionary *def = defs[0];
        if ([def isKindOfClass:[NSDictionary class]] && [def[@"definition"] isKindOfClass:[NSString class]]) {
            return def[@"definition"];
        }
    }
    return @"";
}

static void YZHLookupWord(NSString *word, NSString *sentenceEn, NSString *sentenceZh) {
    @try {
        UIAlertController *loading = [UIAlertController alertControllerWithTitle:word
                                                                         message:@"正在查询词典与中文释义…"
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        YZHPresentAlertController(loading);

        __block NSString *phonetic = @"";
        __block NSString *enDef = @"";
        __block NSString *zh = @"";
        dispatch_group_t group = dispatch_group_create();

        NSString *encoded = [word stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]] ?: word;
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.dictionaryapi.dev/api/v2/entries/en/%@", encoded]];
        if (url) {
            dispatch_group_enter(group);
            [[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                if (!err && data) {
                    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                    phonetic = YZHParseDictionaryPhonetic(json) ?: @"";
                    enDef = YZHParseDictionaryDefinition(json) ?: @"";
                }
                dispatch_group_leave(group);
            }] resume];
        }

        dispatch_group_enter(group);
        [[YZHTranslator shared] translateText:word completion:^(NSString *translated) {
            zh = translated ?: @"";
            dispatch_group_leave(group);
        }];

        dispatch_group_notify(group, dispatch_get_main_queue(), ^{
            @try {
                UIViewController *top = YZHTopViewController();
                void (^showResult)(void) = ^{
                    NSMutableString *msg = [NSMutableString string];
                    if (phonetic.length > 0) [msg appendFormat:@"音标：%@\n", phonetic];
                    [msg appendFormat:@"中文：%@\n", zh.length > 0 ? zh : @"（暂无）"];
                    [msg appendFormat:@"英文释义：%@\n\n", enDef.length > 0 ? enDef : @"（暂无）"];
                    [msg appendFormat:@"原句：%@\n%@", sentenceEn ?: @"", sentenceZh ?: @""];

                    UIAlertController *ac = [UIAlertController alertControllerWithTitle:word
                                                                                message:msg
                                                                         preferredStyle:UIAlertControllerStyleAlert];
                    [ac addAction:[UIAlertAction actionWithTitle:@"保存到生词本" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                        YZHAddVocabEntry(@{
                            @"word": word ?: @"",
                            @"phonetic": phonetic ?: @"",
                            @"zh": zh ?: @"",
                            @"enDef": enDef ?: @"",
                            @"sentenceEn": sentenceEn ?: @"",
                            @"sentenceZh": sentenceZh ?: @"",
                            @"savedAt": @([[NSDate date] timeIntervalSince1970])
                        });
                    }]];
                    [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
                    YZHPresentAlertController(ac);
                };

                if ([top isKindOfClass:[UIAlertController class]]) {
                    [top dismissViewControllerAnimated:NO completion:showResult];
                } else {
                    showResult();
                }
            } @catch (__unused NSException *e) {
                return;
            }
        });
    } @catch (__unused NSException *e) {
        return;
    }
}

static void YZHPresentSubtitleLookup(YZHSubtitlePillView *pill) {
    @try {
        NSString *sentenceEn = pill.currentEnglish ?: pill.enLabel.text ?: @"";
        NSString *sentenceZh = pill.currentChinese ?: pill.zhLabel.text ?: @"";
        NSArray<NSString *> *words = YZHUniqueEnglishWords(sentenceEn);
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"点词查义"
                                                                    message:sentenceEn.length > 0 ? sentenceEn : @"当前没有可查询的英文字幕"
                                                             preferredStyle:UIAlertControllerStyleAlert];
        for (NSString *word in words) {
            [ac addAction:[UIAlertAction actionWithTitle:word style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                YZHLookupWord(word, sentenceEn, sentenceZh);
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:@"收藏整句到生词本" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            YZHAddVocabEntry(@{
                @"word": sentenceEn.length > 0 ? sentenceEn : @"（整句）",
                @"phonetic": @"",
                @"zh": sentenceZh ?: @"",
                @"enDef": @"",
                @"sentenceEn": sentenceEn ?: @"",
                @"sentenceZh": sentenceZh ?: @"",
                @"savedAt": @([[NSDate date] timeIntervalSince1970])
            });
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
        YZHPresentAlertController(ac);
    } @catch (__unused NSException *e) {
        return;
    }
}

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
    YZHPresentAlertController(ac);
}

static void YZHShowSettingsMenu(void) {
    @try {
    UIViewController *top = YZHTopViewController();
    if (!top || [top isKindOfClass:[UIAlertController class]]) return;

    YZHConfig *cfg = [YZHConfig shared];
    NSString *status = [NSString stringWithFormat:@"状态：%@ | 模式：%@ | 引擎：%@ | 字号：%.0fpt\n诊断状态：字幕视图 %@ | 来源 %@ | 最近字幕：%@ | 翻译：%@",
                        cfg.enabled ? @"已开启" : @"已暂停",
                        cfg.displayMode == 0 ? @"中英双语" : @"纯中文",
                        cfg.engine == 0 ? @"Google 免费翻译" : [NSString stringWithFormat:@"AI (%@)", cfg.llmModel],
                        cfg.fontSize,
                        gYZHCaptionViewFound ? @"已找到" : @"未找到",
                        gYZHCaptionSource ?: @"无",
                        YZHTruncate(gYZHLastDetectedCaption, 36),
                        gYZHTranslationStatus ?: @"空闲"];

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

    NSString *vocabTitle = [NSString stringWithFormat:@"我的生词本 (%lu 个词)", (unsigned long)YZHVocabEntries().count];
    [ac addAction:[UIAlertAction actionWithTitle:vocabTitle
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        YZHShowVocabBook();
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:(cfg.showFloatButton ? @"隐藏悬浮「译」按钮" : @"显示悬浮「译」按钮")
                                           style:UIAlertActionStyleDefault
                                         handler:^(__unused UIAlertAction *a) {
        cfg.showFloatButton = !cfg.showFloatButton;
        YZHEnsureGlobalOverlay();
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"清空翻译缓存"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(__unused UIAlertAction *a) {
        [[YZHTranslator shared] clearCache];
    }]];

    [ac addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    YZHPresentAlertController(ac);
    } @catch (__unused NSException *e) {
        return;
    }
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
    @try {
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
    } @catch (__unused NSException *e) {
        return;
    }
}

- (void)handleThreeFingerDoubleTap:(UITapGestureRecognizer *)gr {
    @try {
        if (gr.state == UIGestureRecognizerStateRecognized) {
            YZHShowSettingsMenu();
        }
    } @catch (__unused NSException *e) {
        return;
    }
}

@end

#pragma mark - Dynamic Runtime Swizzling (Zero Substrate Dependency)

static BOOL YZHSwizzleInstanceMethod(Class cls, SEL origSel, IMP newImp, IMP *outOrigImp) {
    if (!cls) return NO;
    Method m = class_getInstanceMethod(cls, origSel);
    if (!m) return NO;
    IMP oldImp = method_getImplementation(m);
    if (oldImp == newImp) return NO;
    if (outOrigImp) *outOrigImp = oldImp;
    const char *types = method_getTypeEncoding(m);
    if (class_addMethod(cls, origSel, newImp, types)) {
        return YES;
    }
    method_setImplementation(m, newImp);
    return YES;
}

typedef NSString *(*YZHSegmentTextIMP)(id, SEL);
static YZHSegmentTextIMP gOrigMLCaptionSegmentTextIMP = NULL;
static __thread BOOL gYZHInSegmentText = NO;

static NSString *YZH_MLCaptionSegment_text(id self, SEL _cmd) {
    NSString *orig = gOrigMLCaptionSegmentTextIMP ? gOrigMLCaptionSegmentTextIMP(self, _cmd) : nil;
    if (gYZHInSegmentText) return orig;
    gYZHInSegmentText = YES;
    NSString *copied = [orig isKindOfClass:[NSString class]] ? [orig copy] : nil;
    gYZHInSegmentText = NO;
    if (copied.length > 0) {
        NSString *norm = YZHNormalizeText(copied);
        if (norm.length > 0) {
            YZHRecordSegmentCaption(norm);
        }
    }
    return orig;
}

typedef void (*YZHViewDidLayoutIMP)(id, SEL);
static YZHViewDidLayoutIMP gOrigFormat3CaptionVCLayoutIMP = NULL;
static YZHViewDidLayoutIMP gOrigCaptionVCLayoutIMP = NULL;

static void YZHScheduleCaptionCoordinator(id vcObject) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (![vcObject isKindOfClass:[UIViewController class]]) return;
            UIViewController *vc = (UIViewController *)vcObject;
            YZHCaptionCoordinator *coord = objc_getAssociatedObject(vc, kYZHCoordinatorKey);
            if (!coord) {
                coord = [[YZHCaptionCoordinator alloc] initWithCaptionVC:vc captionView:nil];
                objc_setAssociatedObject(vc, kYZHCoordinatorKey, coord, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            [coord ensureOverlayAttached];
            [coord tick];
        } @catch (__unused NSException *e) {
            return;
        }
    });
}

static void YZH_Format3CaptionVC_viewDidLayoutSubviews(id self, SEL _cmd) {
    if (gOrigFormat3CaptionVCLayoutIMP) {
        gOrigFormat3CaptionVCLayoutIMP(self, _cmd);
    }
    YZHScheduleCaptionCoordinator(self);
}

static void YZH_CaptionVC_viewDidLayoutSubviews(id self, SEL _cmd) {
    if (gOrigCaptionVCLayoutIMP) {
        gOrigCaptionVCLayoutIMP(self, _cmd);
    }
    YZHScheduleCaptionCoordinator(self);
}

static void YZHInstallHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class segmentCls = NSClassFromString(@"MLCaptionSegment");
        if (segmentCls) {
            Method textMethod = class_getInstanceMethod(segmentCls, @selector(text));
            const char *types = textMethod ? method_getTypeEncoding(textMethod) : NULL;
            if (textMethod && method_getNumberOfArguments(textMethod) == 2 && types && types[0] == '@') {
                YZHSwizzleInstanceMethod(segmentCls,
                                         @selector(text),
                                         (IMP)YZH_MLCaptionSegment_text,
                                         (IMP *)&gOrigMLCaptionSegmentTextIMP);
            }
        }

        Class format3Cls = NSClassFromString(@"YTFormat3CaptionViewController");
        if (format3Cls) {
            YZHSwizzleInstanceMethod(format3Cls,
                                     @selector(viewDidLayoutSubviews),
                                     (IMP)YZH_Format3CaptionVC_viewDidLayoutSubviews,
                                     (IMP *)&gOrigFormat3CaptionVCLayoutIMP);
        }

        Class captionCls = NSClassFromString(@"YTCaptionViewController");
        if (captionCls && captionCls != format3Cls) {
            YZHSwizzleInstanceMethod(captionCls,
                                     @selector(viewDidLayoutSubviews),
                                     (IMP)YZH_CaptionVC_viewDidLayoutSubviews,
                                     (IMP *)&gOrigCaptionVCLayoutIMP);
        }

        [[YZHGestureHandler shared] attachToKeyWindow];
        YZHEnsureGlobalOverlay();
        [[YZHCaptionScanner shared] start];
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
        @try {
            [[YZHGestureHandler shared] attachToKeyWindow];
            YZHEnsureGlobalOverlay();
        } @catch (__unused NSException *e) {
        }
    }];
}

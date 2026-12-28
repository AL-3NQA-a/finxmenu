#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "GameBridge.h"

static NSString * const kFinxAuthURLString       = @"https://finx-auth-server.intqam9.workers.dev/api/verify-key";
static NSString * const kFinxKeychainService     = @"com.finx.menu.auth.service";
static NSString * const kFinxKeychainAccount     = @"finx_license_key";
static NSString * const kFinxDeviceIDKey         = @"com.finx.menu.device.id";
static NSString * const kFinxSwitchesDefaultsKey = @"com.finx.menu.switches.v1";
static NSString * const kFinxSlidersDefaultsKey  = @"com.finx.menu.sliders.v1";

static const NSInteger kFinxPromptBackdropTag = 8844;
static const NSInteger kFinxPromptInputTag    = 8845;
static const NSInteger kFinxPromptStatusTag   = 8846;

typedef void (^FinxVerifyCallback)(BOOL ok, NSString *msg);

@interface FinxPassthroughWindow : UIWindow
@property (nonatomic, weak) UIView *targetButton;
@property (nonatomic, weak) UIView *targetMenu;
@end

@interface FinxMenuController : NSObject
@property (nonatomic, strong) FinxPassthroughWindow *overlayWindow;
@property (nonatomic, strong) UIButton *floatingBtn;
@property (nonatomic, strong) UIView *menuContainer;
@property (nonatomic, strong) UIStackView *sidebarStack;
@property (nonatomic, strong) UIScrollView *leftScrollView;
@property (nonatomic, strong) UIScrollView *rightScrollView;
@property (nonatomic, strong) UIStackView *leftColStack;
@property (nonatomic, strong) UIStackView *rightColStack;
@property (nonatomic, strong) UILabel *leftHeaderLabel;
@property (nonatomic, strong) UILabel *rightHeaderLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *themeBtn;
@property (nonatomic, strong) UIButton *langBtn;
@property (nonatomic, strong) UIButton *keyBtn;
@property (nonatomic, strong) NSMutableArray<UIButton *> *sidebarButtons;
@property (nonatomic, assign) NSInteger selectedSidebar;
@property (nonatomic, assign) NSInteger themeIndex;
@property (nonatomic, assign) BOOL isArabic;
@property (nonatomic, assign) BOOL isOpen;
+ (instancetype)shared;
- (UIColor *)accentColor;
- (void)setup;
- (void)ensureAttached;
- (void)updateStatusLabel;
- (BOOL)boolValueForKey:(NSString *)key defaultValue:(BOOL)defVal;
- (double)doubleValueForKey:(NSString *)key defaultValue:(double)defVal;
@end

@interface FinxSessionWorker : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, copy) FinxVerifyCallback callback;
@property (nonatomic, strong) NSURLSession *session;
- (void)startPOST:(NSURLRequest *)req callback:(FinxVerifyCallback)cb;
@end

@implementation FinxSessionWorker
- (void)startPOST:(NSURLRequest *)req callback:(FinxVerifyCallback)cb {
    self.callback = cb;
    self.buffer = [NSMutableData data];
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    self.session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:req];
    [task resume];
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    (void)session;
    (void)dataTask;
    [self.buffer appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)task;
    BOOL ok = NO;
    NSString *msg = @"تعذر الاتصال بالسيرفر.";
    NSString *exp = nil;

    if (error) {
        msg = error.localizedDescription;
    } else if (self.buffer.length > 0) {
        id raw = [NSJSONSerialization JSONObjectWithData:self.buffer options:0 error:nil];
        if ([raw isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)raw;
            id flag = dict[@"valid"] ?: (dict[@"ok"] ?: dict[@"success"]);
            if ([flag respondsToSelector:@selector(boolValue)]) ok = [flag boolValue];
            id m = dict[@"message"] ?: dict[@"error"];
            if ([m isKindOfClass:[NSString class]] && [(NSString *)m length] > 0) {
                msg = (NSString *)m;
            } else {
                msg = ok ? @"تم التفعيل وربط الجهاز." : @"Invalid key";
            }
            id e = dict[@"expires_at"];
            if ([e isKindOfClass:[NSString class]]) exp = (NSString *)e;
        }
    }

    FinxVerifyCallback cb = self.callback;
    self.callback = nil;
    [session finishTasksAndInvalidate];

    dispatch_async(dispatch_get_main_queue(), ^{
        Class mgrClass = objc_getClass("FinxAuthManager");
        if (mgrClass) {
            id shared = ((id (*)(id, SEL))objc_msgSend)(mgrClass, sel_registerName("shared"));
            SEL sAuth = sel_registerName("setIsVerified:");
            SEL sExp  = sel_registerName("setExpiresAt:");
            if ([shared respondsToSelector:sAuth]) ((void (*)(id, SEL, BOOL))objc_msgSend)(shared, sAuth, ok);
            if ([shared respondsToSelector:sExp])  ((void (*)(id, SEL, id))objc_msgSend)(shared, sExp, exp);
        }
        if (cb) cb(ok, msg);
    });
}
@end

@interface FinxAuthManager : NSObject
@property (nonatomic, assign) BOOL isVerified;
@property (nonatomic, copy) NSString *expiresAt;
@property (nonatomic, strong) FinxSessionWorker *activeWorker;
@property (nonatomic, copy) void (^pendingPromptDone)(BOOL ok);
@property (nonatomic, strong) UIViewController *pendingPromptHost;
+ (instancetype)shared;
- (NSString *)deviceID;
- (NSString *)savedKey;
- (void)saveKey:(NSString *)key;
- (void)clearKey;
- (void)verifyKey:(NSString *)key completion:(FinxVerifyCallback)completion;
- (void)presentActivationFrom:(UIViewController *)vc completion:(void (^)(BOOL ok))completion;
@end

@implementation FinxAuthManager

+ (instancetype)shared {
    static FinxAuthManager *inst;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [FinxAuthManager new]; });
    return inst;
}

- (NSString *)deviceID {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *saved = [ud stringForKey:kFinxDeviceIDKey];
    if (saved.length > 0) return saved;
    NSString *idfv = [UIDevice currentDevice].identifierForVendor.UUIDString;
    NSString *val = (idfv.length > 0) ? idfv : [[NSUUID UUID] UUIDString];
    [ud setObject:val forKey:kFinxDeviceIDKey];
    [ud synchronize];
    return val;
}

- (NSString *)savedKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kFinxKeychainService,
        (__bridge id)kSecAttrAccount: kFinxKeychainAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) == errSecSuccess && result != NULL) {
        NSData *data = (__bridge_transfer NSData *)result;
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    }
    return nil;
}

- (void)saveKey:(NSString *)key {
    NSString *trimmed = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return;
    [self clearKey];
    NSData *data = [trimmed dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kFinxKeychainService,
        (__bridge id)kSecAttrAccount: kFinxKeychainAccount,
        (__bridge id)kSecValueData: data
    };
    SecItemAdd((__bridge CFDictionaryRef)query, NULL);
}

- (void)clearKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kFinxKeychainService,
        (__bridge id)kSecAttrAccount: kFinxKeychainAccount
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
    self.isVerified = NO;
    self.expiresAt = nil;
}

- (void)verifyKey:(NSString *)key completion:(FinxVerifyCallback)completion {
    NSString *trimmed = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        if (completion) completion(NO, @"أدخل مفتاح التفعيل.");
        return;
    }

    NSURL *url = [NSURL URLWithString:kFinxAuthURLString];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:12.0];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];

    NSDictionary *payload = @{
        @"key": trimmed,
        @"device_id": [self deviceID],
        @"platform": @"iOS",
        @"bundle_id": [NSBundle mainBundle].bundleIdentifier ?: @"unknown"
    };
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];

    self.activeWorker = [FinxSessionWorker new];
    [self.activeWorker startPOST:req callback:completion];
}

- (void)presentActivationFrom:(UIViewController *)vc completion:(void (^)(BOOL ok))completion {
    FinxMenuController *ctrl = [FinxMenuController shared];
    UIWindow *hostWin = ctrl.overlayWindow ?: vc.view.window;
    if (!hostWin) {
        if (completion) completion(NO);
        return;
    }

    self.pendingPromptHost = vc;
    self.pendingPromptDone = completion;

    UIView *existing = [hostWin viewWithTag:kFinxPromptBackdropTag];
    if (existing) [existing removeFromSuperview];

    UIView *backdrop = [[UIView alloc] initWithFrame:hostWin.bounds];
    backdrop.tag = kFinxPromptBackdropTag;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.65];
    [hostWin addSubview:backdrop];
    [hostWin bringSubviewToFront:backdrop];

    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(finxDismissKeyboard)];
    dismissTap.cancelsTouchesInView = NO;
    [backdrop addGestureRecognizer:dismissTap];
    [hostWin makeKeyWindow];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 340, 206)];
    card.center = CGPointMake(CGRectGetMidX(hostWin.bounds), CGRectGetMidY(hostWin.bounds));
    card.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.19 alpha:0.98];
    card.layer.cornerRadius = 14;
    card.layer.borderWidth = 1.5;
    card.layer.borderColor = [ctrl accentColor].CGColor;
    [backdrop addSubview:card];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 14, 308, 24)];
    title.text = @"FINX CLOUD VIP";
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightHeavy];
    [card addSubview:title];

    UITextField *tf = [[UITextField alloc] initWithFrame:CGRectMake(16, 48, 224, 40)];
    tf.tag = kFinxPromptInputTag;
    tf.placeholder = @"FINX-973";
    tf.textColor = [UIColor whiteColor];
    tf.backgroundColor = [UIColor colorWithRed:0.09 green:0.14 blue:0.28 alpha:1.0];
    tf.layer.cornerRadius = 8;
    tf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 40)];
    tf.leftViewMode = UITextFieldViewModeAlways;
    tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    NSString *saved = [self savedKey];
    if (saved.length > 0) tf.text = saved;
    [card addSubview:tf];

    UIButton *pasteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    pasteBtn.frame = CGRectMake(248, 48, 76, 40);
    [pasteBtn setTitle:@"لصق" forState:UIControlStateNormal];
    [pasteBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    pasteBtn.backgroundColor = [ctrl accentColor];
    pasteBtn.layer.cornerRadius = 8;
    pasteBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [pasteBtn addTarget:self action:@selector(finxPasteKey:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:pasteBtn];

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(16, 96, 308, 40)];
    status.tag = kFinxPromptStatusTag;
    status.text = @"الصق المفتاح ثم اضغط تفعيل";
    status.textColor = [UIColor lightGrayColor];
    status.textAlignment = NSTextAlignmentCenter;
    status.numberOfLines = 2;
    status.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [card addSubview:status];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(16, 148, 146, 40);
    [closeBtn setTitle:@"إغلاق" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeBtn.backgroundColor = [UIColor colorWithRed:0.16 green:0.20 blue:0.30 alpha:1.0];
    closeBtn.layer.cornerRadius = 9;
    [closeBtn addTarget:self action:@selector(finxClosePrompt) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:closeBtn];

    UIButton *okBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    okBtn.frame = CGRectMake(178, 148, 146, 40);
    [okBtn setTitle:@"تفعيل" forState:UIControlStateNormal];
    [okBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    okBtn.backgroundColor = [ctrl accentColor];
    okBtn.layer.cornerRadius = 9;
    okBtn.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    [okBtn addTarget:self action:@selector(finxSubmitPrompt) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:okBtn];
}

- (void)finxDismissKeyboard {
    UIWindow *hostWin = [FinxMenuController shared].overlayWindow;
    [hostWin endEditing:YES];
}

- (void)finxPasteKey:(id)sender {
    (void)sender;
    UIWindow *hostWin = [FinxMenuController shared].overlayWindow;
    [hostWin endEditing:YES];
    UITextField *tf = [hostWin viewWithTag:kFinxPromptInputTag];
    UILabel *status = [hostWin viewWithTag:kFinxPromptStatusTag];
    NSString *copied = [[UIPasteboard generalPasteboard].string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (copied.length > 0 && tf) {
        tf.text = copied;
        status.text = @"تم لصق المفتاح";
        status.textColor = [UIColor systemGreenColor];
    } else {
        status.text = @"الحافظة فارغة";
        status.textColor = [UIColor systemRedColor];
    }
}

- (void)finxClosePrompt {
    UIWindow *hostWin = [FinxMenuController shared].overlayWindow;
    [hostWin endEditing:YES];
    [[hostWin viewWithTag:kFinxPromptBackdropTag] removeFromSuperview];
    void (^cb)(BOOL) = self.pendingPromptDone;
    self.pendingPromptDone = nil;
    if (cb) cb(NO);
}

- (void)finxSubmitPrompt {
    UIWindow *hostWin = [FinxMenuController shared].overlayWindow;
    [hostWin endEditing:YES];
    UITextField *tf = [hostWin viewWithTag:kFinxPromptInputTag];
    UILabel *status = [hostWin viewWithTag:kFinxPromptStatusTag];
    NSString *entered = [tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    status.text = @"جاري التحقق...";
    status.textColor = [UIColor lightGrayColor];

    __weak typeof(self) weakSelf = self;
    [self verifyKey:entered completion:^(BOOL ok, NSString *msg) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (ok) {
            [s saveKey:entered];
            [[hostWin viewWithTag:kFinxPromptBackdropTag] removeFromSuperview];
            [[FinxMenuController shared] updateStatusLabel];
            FinxBridgeSyncSettings(YES);
            void (^cb)(BOOL) = s.pendingPromptDone;
            s.pendingPromptDone = nil;
            if (cb) cb(YES);
        } else {
            [s clearKey];
            status.text = msg.length ? msg : @"Invalid key";
            status.textColor = [UIColor systemRedColor];
        }
    }];
}
@end

@implementation FinxPassthroughWindow
- (BOOL)canBecomeKeyWindow {
    return ([self viewWithTag:kFinxPromptBackdropTag] != nil);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *prompt = [self viewWithTag:kFinxPromptBackdropTag];
    if (prompt && !prompt.hidden) {
        CGPoint p = [self convertPoint:point toView:prompt];
        if ([prompt pointInside:p withEvent:event]) {
            return [prompt hitTest:p withEvent:event];
        }
    }
    if (self.targetMenu && !self.targetMenu.hidden) {
        CGPoint menuPt = [self convertPoint:point toView:self.targetMenu];
        if ([self.targetMenu pointInside:menuPt withEvent:event]) {
            return [self.targetMenu hitTest:menuPt withEvent:event];
        }
    }
    if (self.targetButton && !self.targetButton.hidden) {
        CGPoint btnPt = [self convertPoint:point toView:self.targetButton];
        if ([self.targetButton pointInside:btnPt withEvent:event]) {
            return [self.targetButton hitTest:btnPt withEvent:event];
        }
    }
    return nil;
}
@end

@implementation FinxMenuController {
    NSArray<NSArray<NSNumber *> *> *_themes;
    NSArray<NSString *> *_themeNames;
    NSArray<NSString *> *_sidebarItemsEN;
    NSArray<NSString *> *_sidebarItemsAR;
    NSMutableDictionary<NSString *, NSNumber *> *_switchesState;
    NSMutableDictionary<NSString *, NSNumber *> *_slidersState;
    BOOL _checkingAuth;
}

+ (instancetype)shared {
    static FinxMenuController *inst;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ inst = [FinxMenuController new]; });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _themes = @[
            @[@0.17, @0.42, @1.00], @[@0.00, @0.78, @0.92],
            @[@0.58, @0.28, @1.00], @[@0.08, @0.78, @0.52]
        ];
        _themeNames = @[@"Blue", @"Cyan", @"Purple", @"Emerald"];

        // القوائم الثلاث المطلوبة فقط
        _sidebarItemsEN = @[@"Player ESP", @"World & Loot", @"Aimbot V2"];
        _sidebarItemsAR = @[@"كشف اللاعبين", @"العالم والغنائم", @"التصويب V2"];

        NSDictionary *defaultSwitches = @{
            // Player ESP
            @"vip_esp": @YES, @"corner_box": @YES, @"skeleton_esp": @NO,
            @"snapline": @YES, @"health_bars": @YES, @"player_name": @YES,
            @"bot_tag": @YES, @"enemy_state": @NO, @"radar_mark": @YES,
            @"offscreen_ind": @NO,
            // World & Loot
            @"no_fog": @YES, @"loot_weapons": @YES, @"loot_armor": @YES,
            @"loot_meds": @NO, @"loot_airdrop": @YES, @"vehicle_radar": @NO,
            @"clear_weather": @NO,
            // Aimbot V2
            @"aim_enable": @NO, @"aim_soft": @YES, @"aim_head": @YES,
            @"aim_vis": @YES, @"aim_recoil": @NO, @"aim_auto_fire": @NO,
            @"aim_lock_ind": @YES, @"aim_ignore_knock": @YES
        };
        NSDictionary *savedSwitches = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kFinxSwitchesDefaultsKey];
        _switchesState = [defaultSwitches mutableCopy];
        if ([savedSwitches isKindOfClass:[NSDictionary class]]) [_switchesState addEntriesFromDictionary:savedSwitches];

        NSDictionary *defaultSliders = @{
            // Player ESP
            @"max_dist": @300, @"line_thick": @1.5, @"text_size": @100,
            // World & Loot
            @"loot_dist": @180, @"loot_scale": @100, @"cam_fov": @85,
            // Aimbot V2
            @"aim_fov": @120, @"aim_smooth": @35, @"aim_dist": @220, @"aim_pred": @65
        };
        NSDictionary *savedSliders = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kFinxSlidersDefaultsKey];
        _slidersState = [defaultSliders mutableCopy];
        if ([savedSliders isKindOfClass:[NSDictionary class]]) [_slidersState addEntriesFromDictionary:savedSliders];
    }
    return self;
}

- (BOOL)boolValueForKey:(NSString *)key defaultValue:(BOOL)defVal {
    NSNumber *v = _switchesState[key];
    return v ? v.boolValue : defVal;
}

- (double)doubleValueForKey:(NSString *)key defaultValue:(double)defVal {
    NSNumber *v = _slidersState[key];
    return v ? v.doubleValue : defVal;
}

- (UIColor *)accentColor {
    NSArray *rgb = _themes[_themeIndex % _themes.count];
    return [UIColor colorWithRed:[rgb[0] doubleValue] green:[rgb[1] doubleValue] blue:[rgb[2] doubleValue] alpha:1.0];
}

- (UIWindowScene *)activeWindowScene {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *fallback = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)s;
                if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
                fallback = ws;
            }
        }
        return fallback;
    }
    return nil;
}

- (FinxPassthroughWindow *)ensureOverlayWindow {
    UIWindowScene *scene = [self activeWindowScene];
    CGRect bounds = scene ? scene.coordinateSpace.bounds : [UIScreen mainScreen].bounds;
    if (CGRectGetWidth(bounds) <= 0 || CGRectGetHeight(bounds) <= 0) bounds = [UIScreen mainScreen].bounds;

    if (!self.overlayWindow) {
        FinxPassthroughWindow *win = nil;
        if (@available(iOS 13.0, *)) {
            if (scene) win = [[FinxPassthroughWindow alloc] initWithWindowScene:scene];
        }
        if (!win) win = [[FinxPassthroughWindow alloc] initWithFrame:bounds];
        self.overlayWindow = win;
        UIViewController *vc = [UIViewController new];
        vc.view.backgroundColor = [UIColor clearColor];
        self.overlayWindow.rootViewController = vc;
    } else if (scene) {
        if (@available(iOS 13.0, *)) {
            if (self.overlayWindow.windowScene != scene) self.overlayWindow.windowScene = scene;
        }
    }

    self.overlayWindow.frame = bounds;
    self.overlayWindow.windowLevel = UIWindowLevelAlert + 100;
    self.overlayWindow.backgroundColor = [UIColor clearColor];
    self.overlayWindow.hidden = NO;
    return self.overlayWindow;
}

- (void)setup {
    FinxPassthroughWindow *win = [self ensureOverlayWindow];
    if (!win) return;

    if (!self.floatingBtn) {
        self.floatingBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        self.floatingBtn.frame = CGRectMake(20, 110, 56, 56);
        self.floatingBtn.layer.cornerRadius = 28;
        self.floatingBtn.layer.borderWidth = 2;
        self.floatingBtn.backgroundColor = [UIColor colorWithRed:0.05 green:0.09 blue:0.19 alpha:0.95];
        [self.floatingBtn setTitle:@"FINX" forState:UIControlStateNormal];
        self.floatingBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [self.floatingBtn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
        [self.floatingBtn addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)]];
    }

    if (!self.menuContainer) {
        CGFloat w = MIN(win.bounds.size.width * 0.92, 740);
        CGFloat h = MIN(win.bounds.size.height * 0.84, 420);
        self.menuContainer = [[UIView alloc] initWithFrame:CGRectMake((win.bounds.size.width - w) / 2,
                                                                       (win.bounds.size.height - h) / 2, w, h)];
        self.menuContainer.backgroundColor = [UIColor colorWithRed:0.04 green:0.07 blue:0.15 alpha:0.97];
        self.menuContainer.layer.cornerRadius = 14;
        self.menuContainer.layer.borderWidth = 1.5;
        self.menuContainer.clipsToBounds = YES;
        self.menuContainer.hidden = YES;
        [self buildLayout];
    }

    win.targetButton = self.floatingBtn;
    win.targetMenu = self.menuContainer;
    [self ensureAttached];
    [self applyTheme];
}

- (void)ensureAttached {
    FinxPassthroughWindow *win = [self ensureOverlayWindow];
    if (!win) return;
    if (self.menuContainer && self.menuContainer.superview != win) [win addSubview:self.menuContainer];
    if (self.floatingBtn && self.floatingBtn.superview != win) [win addSubview:self.floatingBtn];
    win.targetButton = self.floatingBtn;
    win.targetMenu = self.menuContainer;
    win.hidden = NO;
    [win bringSubviewToFront:self.menuContainer];
    [win bringSubviewToFront:self.floatingBtn];
    UIView *prompt = [win viewWithTag:kFinxPromptBackdropTag];
    if (prompt) [win bringSubviewToFront:prompt];
}

- (void)buildLayout {
    CGFloat totalW = self.menuContainer.bounds.size.width;
    CGFloat totalH = self.menuContainer.bounds.size.height;
    CGFloat sideW = 195;

    UIView *sidebar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sideW, totalH)];
    sidebar.backgroundColor = [UIColor colorWithRed:0.03 green:0.06 blue:0.13 alpha:1.0];
    [self.menuContainer addSubview:sidebar];

    UILabel *brand = [[UILabel alloc] initWithFrame:CGRectMake(12, 12, sideW - 24, 24)];
    brand.text = @"FINX";
    brand.textColor = [UIColor whiteColor];
    brand.font = [UIFont systemFontOfSize:19 weight:UIFontWeightHeavy];
    brand.textAlignment = NSTextAlignmentCenter;
    [sidebar addSubview:brand];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(12, 36, sideW - 24, 16)];
    sub.text = @"CLOUD VIP v 4.7";
    sub.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
    sub.textAlignment = NSTextAlignmentCenter;
    sub.tag = 901;
    [sidebar addSubview:sub];

    CGFloat creatorH = 92;
    CGFloat stackH = totalH - 62 - creatorH - 18;
    self.sidebarStack = [[UIStackView alloc] initWithFrame:CGRectMake(10, 62, sideW - 20, stackH)];
    self.sidebarStack.axis = UILayoutConstraintAxisVertical;
    self.sidebarStack.spacing = 8;
    self.sidebarStack.distribution = UIStackViewDistributionFillEqually;
    [sidebar addSubview:self.sidebarStack];

    self.sidebarButtons = [NSMutableArray array];
    NSArray *items = self.isArabic ? _sidebarItemsAR : _sidebarItemsEN;
    for (NSInteger i = 0; i < items.count; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = i;
        btn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        btn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        btn.layer.cornerRadius = 8;
        btn.layer.borderWidth = 1;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        btn.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 8);
#pragma clang diagnostic pop
        [btn setTitle:items[i] forState:UIControlStateNormal];
        [btn addTarget:self action:@selector(selectSidebar:) forControlEvents:UIControlEventTouchUpInside];
        [self.sidebarStack addArrangedSubview:btn];
        [self.sidebarButtons addObject:btn];
    }

    // بطاقة معلومات الصانع في أسفل الشريط الجانبي
    UIView *creatorCard = [[UIView alloc] initWithFrame:CGRectMake(10, totalH - creatorH - 10, sideW - 20, creatorH)];
    creatorCard.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.03];
    creatorCard.layer.cornerRadius = 8;
    creatorCard.layer.borderWidth = 1;
    creatorCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
    [sidebar addSubview:creatorCard];

    UILabel *creatorTitle = [[UILabel alloc] initWithFrame:CGRectMake(8, 6, sideW - 36, 14)];
    creatorTitle.text = self.isArabic ? @"معلومات الصانع" : @"CREATOR INFO";
    creatorTitle.textColor = [self accentColor];
    creatorTitle.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
    creatorTitle.tag = 902;
    [creatorCard addSubview:creatorTitle];

    UILabel *creatorBody = [[UILabel alloc] initWithFrame:CGRectMake(8, 22, sideW - 36, 64)];
    creatorBody.numberOfLines = 4;
    creatorBody.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    creatorBody.textColor = [UIColor colorWithWhite:0.84 alpha:1.0];
    creatorBody.text = @"Created by: FINX TEAM\nVersion: v4.7 Production\nTelegram: @FINX_MODS\nSupport: @finx_support";
    [creatorCard addSubview:creatorBody];

    CGFloat contentX = sideW + 12;
    CGFloat contentW = totalW - sideW - 24;

    UILabel *titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(contentX, 12, 190, 26)];
    titleLbl.text = @"FINX MENU";
    titleLbl.textColor = [UIColor whiteColor];
    titleLbl.font = [UIFont systemFontOfSize:18 weight:UIFontWeightHeavy];
    [self.menuContainer addSubview:titleLbl];

    self.keyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.keyBtn.frame = CGRectMake(contentX + contentW - 278, 12, 62, 26);
    self.keyBtn.layer.cornerRadius = 7;
    self.keyBtn.layer.borderWidth = 1;
    self.keyBtn.titleLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
    [self.keyBtn setTitle:@"KEY" forState:UIControlStateNormal];
    [self.keyBtn addTarget:self action:@selector(reverifyKey) forControlEvents:UIControlEventTouchUpInside];
    [self.menuContainer addSubview:self.keyBtn];

    self.themeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.themeBtn.frame = CGRectMake(contentX + contentW - 210, 12, 92, 26);
    self.themeBtn.layer.cornerRadius = 7;
    self.themeBtn.layer.borderWidth = 1;
    self.themeBtn.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    [self.themeBtn addTarget:self action:@selector(cycleTheme) forControlEvents:UIControlEventTouchUpInside];
    [self.menuContainer addSubview:self.themeBtn];

    self.langBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.langBtn.frame = CGRectMake(contentX + contentW - 110, 12, 76, 26);
    self.langBtn.layer.cornerRadius = 7;
    self.langBtn.layer.borderWidth = 1;
    self.langBtn.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    [self.langBtn addTarget:self action:@selector(toggleLang) forControlEvents:UIControlEventTouchUpInside];
    [self.menuContainer addSubview:self.langBtn];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(contentX + contentW - 28, 12, 28, 26);
    [closeBtn setTitle:@"✕" forState:UIControlStateNormal];
    [closeBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    closeBtn.layer.cornerRadius = 13;
    closeBtn.layer.borderWidth = 1;
    closeBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    [closeBtn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
    [self.menuContainer addSubview:closeBtn];

    // توسيع العمودين بعد حذف التبويبات العلوية
    CGFloat colY = 50;
    CGFloat colH = totalH - colY - 38;
    CGFloat colW = (contentW - 12) / 2.0;

    UILabel *leftHdr = nil;
    UIScrollView *leftScroll = nil;
    self.leftColStack = [self makeScrollColumnAt:CGRectMake(contentX, colY, colW, colH) outHeader:&leftHdr outScroll:&leftScroll];
    self.leftHeaderLabel = leftHdr;
    self.leftScrollView = leftScroll;

    UILabel *rightHdr = nil;
    UIScrollView *rightScroll = nil;
    self.rightColStack = [self makeScrollColumnAt:CGRectMake(contentX + colW + 12, colY, colW, colH) outHeader:&rightHdr outScroll:&rightScroll];
    self.rightHeaderLabel = rightHdr;
    self.rightScrollView = rightScroll;

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(contentX, totalH - 28, contentW, 22)];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    [self.menuContainer addSubview:self.statusLabel];

    [self reloadContent];
}

- (UIStackView *)makeScrollColumnAt:(CGRect)frame outHeader:(UILabel **)outHdr outScroll:(UIScrollView **)outScroll {
    UIView *panel = [[UIView alloc] initWithFrame:frame];
    panel.backgroundColor = [UIColor colorWithRed:0.06 green:0.10 blue:0.20 alpha:0.85];
    panel.layer.cornerRadius = 10;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
    panel.clipsToBounds = YES;
    [self.menuContainer addSubview:panel];

    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, frame.size.width, 30)];
    hdr.textAlignment = NSTextAlignmentCenter;
    hdr.textColor = [UIColor whiteColor];
    hdr.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    hdr.backgroundColor = [self accentColor];
    [panel addSubview:hdr];
    if (outHdr) *outHdr = hdr;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 30, frame.size.width, frame.size.height - 30)];
    scroll.showsVerticalScrollIndicator = YES;
    [panel addSubview:scroll];
    if (outScroll) *outScroll = scroll;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:10],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:10],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-10],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-10],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-20]
    ]];
    return stack;
}

- (void)selectSidebar:(UIButton *)sender {
    self.selectedSidebar = sender.tag;
    [self applyTheme];
    [self reloadContent];
}

- (void)cycleTheme {
    self.themeIndex = (self.themeIndex + 1) % _themes.count;
    [self applyTheme];
    [self reloadContent];
}

- (void)toggleLang {
    self.isArabic = !self.isArabic;
    NSArray *items = self.isArabic ? _sidebarItemsAR : _sidebarItemsEN;
    for (NSInteger i = 0; i < self.sidebarButtons.count && i < items.count; i++) {
        [self.sidebarButtons[i] setTitle:items[i] forState:UIControlStateNormal];
    }
    UILabel *creatorTitle = [self.menuContainer viewWithTag:902];
    if (creatorTitle) creatorTitle.text = self.isArabic ? @"معلومات الصانع" : @"CREATOR INFO";
    [self applyTheme];
    [self reloadContent];
}

- (void)applyTheme {
    UIColor *accent = [self accentColor];
    self.menuContainer.layer.borderColor = accent.CGColor;
    self.floatingBtn.layer.borderColor = accent.CGColor;
    [self.floatingBtn setTitleColor:accent forState:UIControlStateNormal];

    UILabel *sub = [self.menuContainer viewWithTag:901];
    if (sub) sub.textColor = accent;
    UILabel *creatorTitle = [self.menuContainer viewWithTag:902];
    if (creatorTitle) creatorTitle.textColor = accent;

    [self.themeBtn setTitle:_themeNames[_themeIndex % _themes.count] forState:UIControlStateNormal];
    [self.themeBtn setTitleColor:accent forState:UIControlStateNormal];
    self.themeBtn.layer.borderColor = accent.CGColor;

    [self.langBtn setTitle:(self.isArabic ? @"AR" : @"EN") forState:UIControlStateNormal];
    [self.langBtn setTitleColor:accent forState:UIControlStateNormal];
    self.langBtn.layer.borderColor = accent.CGColor;

    [self.keyBtn setTitleColor:accent forState:UIControlStateNormal];
    self.keyBtn.layer.borderColor = accent.CGColor;

    self.leftHeaderLabel.backgroundColor = accent;
    self.rightHeaderLabel.backgroundColor = accent;

    for (NSInteger i = 0; i < self.sidebarButtons.count; i++) {
        UIButton *b = self.sidebarButtons[i];
        BOOL sel = (i == self.selectedSidebar);
        b.backgroundColor = sel ? accent : [UIColor colorWithRed:0.07 green:0.11 blue:0.21 alpha:1.0];
        b.layer.borderColor = sel ? accent.CGColor : [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    }
    [self updateStatusLabel];
}

- (void)updateStatusLabel {
    FinxAuthManager *auth = [FinxAuthManager shared];
    NSString *secName = (self.isArabic ? _sidebarItemsAR : _sidebarItemsEN)[self.selectedSidebar];
    NSString *savedKey = [auth savedKey] ?: @"FINX-973";
    NSString *state = auth.isVerified
        ? [NSString stringWithFormat:@"Active (%@)", savedKey]
        : @"LOCKED";
    UIColor *col = auth.isVerified ? [UIColor colorWithRed:0.35 green:0.75 blue:1.0 alpha:1.0] : [UIColor systemRedColor];

    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc]
        initWithString:[NSString stringWithFormat:@"%@ • ", secName]
            attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:0.78 alpha:1.0]}];
    [attr appendAttributedString:[[NSAttributedString alloc]
        initWithString:state
            attributes:@{NSForegroundColorAttributeName: col}]];
    self.statusLabel.attributedText = attr;
}

- (void)reloadContent {
    for (UIView *v in self.leftColStack.arrangedSubviews) [v removeFromSuperview];
    for (UIView *v in self.rightColStack.arrangedSubviews) [v removeFromSuperview];

    self.leftHeaderLabel.text = self.isArabic ? @"خيارات القسم" : @"Section Options";
    self.rightHeaderLabel.text = self.isArabic ? @"المعايرة" : @"Tuning";

    NSArray<NSArray *> *switchesSpec = nil;
    NSArray<NSArray *> *slidersSpec = nil;

    if (self.selectedSidebar == 0) { // Player ESP
        switchesSpec = @[
            @[@"vip_esp", self.isArabic ? @"تفعيل ESP" : @"Enable ESP"],
            @[@"corner_box", self.isArabic ? @"صندوق الزوايا" : @"Corner Box"],
            @[@"skeleton_esp", self.isArabic ? @"خطوط الهيكل" : @"Skeleton Lines"],
            @[@"snapline", self.isArabic ? @"خطوط التوجيه" : @"Snaplines"],
            @[@"health_bars", self.isArabic ? @"أشرطة الصحة والدرع" : @"Health & Armor Bars"],
            @[@"player_name", self.isArabic ? @"اسم اللاعب" : @"Player Name"],
            @[@"bot_tag", self.isArabic ? @"تمييز البوت" : @"Bot Tag"],
            @[@"enemy_state", self.isArabic ? @"حالة العدو" : @"Enemy State"],
            @[@"radar_mark", self.isArabic ? @"علامة الرادار" : @"Radar Mark"],
            @[@"offscreen_ind", self.isArabic ? @"مؤشر خارج الشاشة" : @"Offscreen Indicators"]
        ];
        slidersSpec = @[
            @[@"max_dist", self.isArabic ? @"أقصى مسافة" : @"Max Distance", @50, @600, @"m"],
            @[@"line_thick", self.isArabic ? @"سماكة الخط" : @"Line Thickness", @1, @5, @"px"],
            @[@"text_size", self.isArabic ? @"حجم النص" : @"Text Size", @60, @160, @"%"]
        ];
    } else if (self.selectedSidebar == 1) { // World & Loot
        switchesSpec = @[
            @[@"no_fog", self.isArabic ? @"إزالة الضباب" : @"Remove Fog"],
            @[@"loot_weapons", self.isArabic ? @"كشف الأسلحة" : @"Loot Weapons"],
            @[@"loot_armor", self.isArabic ? @"كشف الدروع" : @"Loot Armor"],
            @[@"loot_meds", self.isArabic ? @"أدوات العلاج" : @"Loot Meds"],
            @[@"loot_airdrop", self.isArabic ? @"تمييز الإنزال" : @"Airdrop Highlight"],
            @[@"vehicle_radar", self.isArabic ? @"رادار المركبات" : @"Vehicle Radar"],
            @[@"clear_weather", self.isArabic ? @"صفاء الطقس" : @"Clear Weather"]
        ];
        slidersSpec = @[
            @[@"loot_dist", self.isArabic ? @"مسافة الغنائم" : @"Loot Distance", @20, @350, @"m"],
            @[@"loot_scale", self.isArabic ? @"حجم الغنائم" : @"Loot Scale", @50, @200, @"%"],
            @[@"cam_fov", self.isArabic ? @"مجال الكاميرا" : @"Camera FOV", @60, @115, @"°"]
        ];
    } else { // Aimbot V2
        switchesSpec = @[
            @[@"aim_enable", self.isArabic ? @"تفعيل Aimbot V2" : @"Enable Aimbot V2"],
            @[@"aim_soft", self.isArabic ? @"تصويب ناعم" : @"Soft Aim / Smoothing"],
            @[@"aim_head", self.isArabic ? @"استهداف الرأس" : @"Head Priority"],
            @[@"aim_vis", self.isArabic ? @"فحص الرؤية" : @"Visibility Check"],
            @[@"aim_recoil", self.isArabic ? @"التحكم بالارتداد" : @"Recoil Control"],
            @[@"aim_auto_fire", self.isArabic ? @"إطلاق تلقائي" : @"Auto Fire on Lock"],
            @[@"aim_lock_ind", self.isArabic ? @"مؤشر القفل" : @"Target Lock Indicator"],
            @[@"aim_ignore_knock", self.isArabic ? @"تجاهل الساقط" : @"Ignore Knocked"]
        ];
        slidersSpec = @[
            @[@"aim_fov", self.isArabic ? @"نطاق FOV" : @"Aim FOV Radius", @20, @240, @"°"],
            @[@"aim_smooth", self.isArabic ? @"النعومة" : @"Smoothness", @1, @100, @"%"],
            @[@"aim_dist", self.isArabic ? @"أقصى مدى للقفل" : @"Max Lock Distance", @50, @450, @"m"],
            @[@"aim_pred", self.isArabic ? @"معامل التوقع" : @"Prediction Factor", @0, @150, @"%"]
        ];
    }

    for (NSArray *spec in switchesSpec) {
        [self.leftColStack addArrangedSubview:[self makeSwitchRowWithKey:spec[0] title:spec[1]]];
    }
    for (NSArray *spec in slidersSpec) {
        [self.rightColStack addArrangedSubview:[self makeSliderRowWithKey:spec[0]
                                                                 title:spec[1]
                                                                   min:[spec[2] floatValue]
                                                                   max:[spec[3] floatValue]
                                                                  unit:spec[4]]];
    }
    [self updateStatusLabel];
}

- (UIView *)makeSwitchRowWithKey:(NSString *)key title:(NSString *)title {
    UIView *row = [UIView new];
    row.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    row.layer.cornerRadius = 8;
    [row.heightAnchor constraintEqualToConstant:40].active = YES;

    UILabel *lbl = [UILabel new];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:lbl];

    UISwitch *sw = [UISwitch new];
    sw.on = [_switchesState[key] boolValue];
    sw.onTintColor = [UIColor systemGreenColor];
    sw.accessibilityIdentifier = key;
    sw.translatesAutoresizingMaskIntoConstraints = NO;
    [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    [row addSubview:sw];

    [NSLayoutConstraint activateConstraints:@[
        [lbl.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:10],
        [lbl.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [sw.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
        [sw.centerYAnchor constraintEqualToAnchor:row.centerYAnchor]
    ]];
    return row;
}

- (UIView *)makeSliderRowWithKey:(NSString *)key title:(NSString *)title min:(float)minV max:(float)maxV unit:(NSString *)unit {
    float cur = [_slidersState[key] floatValue];
    if (cur < minV) cur = minV;
    if (cur > maxV) cur = maxV;

    UIView *row = [UIView new];
    row.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.04];
    row.layer.cornerRadius = 8;
    [row.heightAnchor constraintEqualToConstant:58].active = YES;

    UILabel *lbl = [UILabel new];
    lbl.text = title;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:lbl];

    UILabel *valLbl = [UILabel new];
    valLbl.tag = 9101;
    valLbl.text = [NSString stringWithFormat:@"%.1f%@", cur, unit];
    valLbl.textColor = [self accentColor];
    valLbl.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    valLbl.accessibilityHint = unit;
    valLbl.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:valLbl];

    UISlider *sl = [UISlider new];
    sl.minimumValue = minV;
    sl.maximumValue = maxV;
    sl.value = cur;
    sl.tintColor = [self accentColor];
    sl.accessibilityIdentifier = key;
    sl.translatesAutoresizingMaskIntoConstraints = NO;
    [sl addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [row addSubview:sl];

    [NSLayoutConstraint activateConstraints:@[
        [lbl.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:10],
        [lbl.topAnchor constraintEqualToAnchor:row.topAnchor constant:8],
        [valLbl.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
        [valLbl.topAnchor constraintEqualToAnchor:row.topAnchor constant:8],
        [sl.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:10],
        [sl.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-10],
        [sl.bottomAnchor constraintEqualToAnchor:row.bottomAnchor constant:-8]
    ]];
    return row;
}

- (void)switchChanged:(UISwitch *)sender {
    NSString *key = sender.accessibilityIdentifier ?: @"";
    _switchesState[key] = @(sender.isOn);
    [[NSUserDefaults standardUserDefaults] setObject:_switchesState forKey:kFinxSwitchesDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    FinxBridgeSyncSettings([FinxAuthManager shared].isVerified);
}

- (void)sliderChanged:(UISlider *)sender {
    NSString *key = sender.accessibilityIdentifier ?: @"";
    _slidersState[key] = @(sender.value);
    [[NSUserDefaults standardUserDefaults] setObject:_slidersState forKey:kFinxSlidersDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    UILabel *valLbl = [sender.superview viewWithTag:9101];
    if (valLbl) {
        NSString *unit = valLbl.accessibilityHint ?: @"";
        valLbl.text = [NSString stringWithFormat:@"%.1f%@", sender.value, unit];
    }
    FinxBridgeSyncSettings([FinxAuthManager shared].isVerified);
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *v = pan.view;
    UIView *sup = v.superview;
    if (!sup) return;
    CGPoint t = [pan translationInView:sup];
    CGPoint c = CGPointMake(v.center.x + t.x, v.center.y + t.y);
    CGFloat hw = v.bounds.size.width * 0.5;
    CGFloat hh = v.bounds.size.height * 0.5;
    c.x = MIN(MAX(c.x, hw + 6), sup.bounds.size.width - hw - 6);
    c.y = MIN(MAX(c.y, hh + 6), sup.bounds.size.height - hh - 6);
    v.center = c;
    [pan setTranslation:CGPointZero inView:sup];
}

- (void)toggleMenu {
    [self ensureAttached];
    if (self.isOpen) {
        self.menuContainer.hidden = YES;
        self.isOpen = NO;
        return;
    }

    FinxAuthManager *auth = [FinxAuthManager shared];
    if (auth.isVerified) {
        self.menuContainer.hidden = NO;
        self.isOpen = YES;
        [self reloadContent];
        return;
    }

    NSString *saved = [auth savedKey];
    if (saved.length > 0 && !_checkingAuth) {
        _checkingAuth = YES;
        __weak typeof(self) w = self;
        [auth verifyKey:saved completion:^(BOOL ok, NSString *msg) {
            (void)msg;
            __strong typeof(w) s = w;
            if (!s) return;
            s->_checkingAuth = NO;
            if (ok) {
                s.menuContainer.hidden = NO;
                s.isOpen = YES;
                [s reloadContent];
                FinxBridgeSyncSettings(YES);
            } else {
                [auth presentActivationFrom:s.overlayWindow.rootViewController completion:^(BOOL done) {
                    if (done) {
                        s.menuContainer.hidden = NO;
                        s.isOpen = YES;
                        [s reloadContent];
                    }
                }];
            }
        }];
        return;
    }

    __weak typeof(self) w = self;
    [auth presentActivationFrom:self.overlayWindow.rootViewController completion:^(BOOL done) {
        __strong typeof(w) s = w;
        if (s && done) {
            s.menuContainer.hidden = NO;
            s.isOpen = YES;
            [s reloadContent];
        }
    }];
}

- (void)reverifyKey {
    [self ensureAttached];
    FinxAuthManager *auth = [FinxAuthManager shared];
    __weak typeof(self) w = self;
    [auth presentActivationFrom:self.overlayWindow.rootViewController completion:^(BOOL done) {
        __strong typeof(w) s = w;
        if (s && done) {
            s.menuContainer.hidden = NO;
            s.isOpen = YES;
            [s reloadContent];
        }
    }];
}
@end

static void finx_bootstrap_once(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            FinxMenuController *ctrl = [FinxMenuController shared];
            [ctrl setup];
            FinxBridgeSyncSettings([FinxAuthManager shared].isVerified);
            NSString *saved = [[FinxAuthManager shared] savedKey];
            if (saved.length > 0) {
                [[FinxAuthManager shared] verifyKey:saved completion:^(BOOL ok, NSString *msg) {
                    (void)ok;
                    (void)msg;
                    [ctrl updateStatusLabel];
                    FinxBridgeSyncSettings([FinxAuthManager shared].isVerified);
                }];
            }
        });
    });
}

__attribute__((constructor))
static void finx_dylib_entry(void) {
    finx_bootstrap_once();
}
```[cite: 3]

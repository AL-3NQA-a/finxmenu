#import <UIKit/UIKit.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach-o/dyld.h>
#import "GameBridge.h"
#import "FinxOffsets.h"
#import "MemoryReading.h"

static NSString *const kFinxServiceName       = @"com.finx.menu.auth";
static NSString *const kFinxKeyAccount        = @"license_key";
static NSString *const kFinxSwitchesKey       = @"com.finx.menu.switches.v1";
static NSString *const kFinxSlidersKey        = @"com.finx.menu.sliders.v1";
static NSString *const kFinxBtnPosKey         = @"com.finx.menu.btnpos.v1";
static NSString *const kFinxAuthEndpoint      = @"https://finx-auth-server.intqam9.workers.dev/";
static NSInteger const kFinxPromptBackdropTag = 94712;

typedef struct {
    uintptr_t matchObj;
    uintptr_t localPlayer;
    uintptr_t avatarObj;
    uintptr_t avatarData;
    uintptr_t cameraTransform;
} FinxRuntimeState;

static FinxRuntimeState g_FinxState = {0, 0, 0, 0, 0};

@interface FinxPassthroughWindow : UIWindow
@end

@implementation FinxPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view) {
        return nil;
    }
    return hit;
}
@end

@interface FinxAuthManager : NSObject
@property (nonatomic, copy) void (^pendingPromptDone)(BOOL verified);
@property (nonatomic, assign) BOOL verified;
+ (instancetype)shared;
- (BOOL)isVerified;
- (NSString *)loadSavedKey;
- (void)saveKey:(NSString *)key;
- (void)clearKey;
- (void)verifyKey:(NSString *)key completion:(void (^)(BOOL ok, NSString *msg))completion;
- (void)presentActivationFrom:(UIViewController *)host completion:(void (^)(BOOL done))completion;
@end

@interface FinxMenuController : UIViewController
@property (nonatomic, strong) FinxPassthroughWindow *overlayWindow;
@property (nonatomic, strong) UIButton *floatingButton;
@property (nonatomic, strong) UIView *menuContainer;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *telemetryLabel;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) NSTimer *telemetryTimer;
@property (nonatomic, assign) BOOL isOpen;
+ (instancetype)shared;
- (void)ensureOverlayWindow;
- (void)toggleMenu;
- (void)reloadContent;
- (void)updateStatusLabel;
- (void)updateTelemetryLabel;
- (void)reverifyKey;
@end

@implementation FinxAuthManager {
    BOOL _checkingAuth;
}

+ (instancetype)shared {
    static FinxAuthManager *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[FinxAuthManager alloc] init];
    });
    return inst;
}

- (BOOL)isVerified {
    return self.verified;
}

- (NSString *)loadSavedKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kFinxServiceName,
        (__bridge id)kSecAttrAccount: kFinxKeyAccount,
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || !result) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

- (void)saveKey:(NSString *)key {
    if (key.length == 0) return;
    [self clearKey];
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kFinxServiceName,
        (__bridge id)kSecAttrAccount: kFinxKeyAccount,
        (__bridge id)kSecValueData: data
    };
    SecItemAdd((__bridge CFDictionaryRef)query, NULL);
}

- (void)clearKey {
    NSDictionary *query = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kFinxServiceName,
        (__bridge id)kSecAttrAccount: kFinxKeyAccount
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

- (void)verifyKey:(NSString *)key completion:(void (^)(BOOL ok, NSString *msg))completion {
    NSString *trimmed = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length < 6) {
        self.verified = NO;
        if (completion) completion(NO, @"Key is too short.");
        return;
    }

    NSURL *url = [NSURL URLWithString:kFinxAuthEndpoint];
    if (!url) {
        self.verified = NO;
        if (completion) completion(NO, @"Invalid endpoint.");
        return;
    }

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:12.0];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    NSDictionary *payload = @{
        @"key": trimmed,
        @"bundle": [[NSBundle mainBundle] bundleIdentifier] ?: @"",
        @"platform": @"ios-arm64"
    };
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];

    __weak FinxAuthManager *weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
                                                                 completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            FinxAuthManager *s = weakSelf;
            if (!s) return;

            NSHTTPURLResponse *http = (NSHTTPURLResponse *)resp;
            BOOL ok = NO;
            NSString *msg = @"Verification failed.";

            if (!err && data && http.statusCode >= 200 && http.statusCode < 300) {
                NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json isKindOfClass:[NSDictionary class]]) {
                    id flag = json[@"valid"] ?: (json[@"ok"] ?: json[@"success"]);
                    if ([flag respondsToSelector:@selector(boolValue)]) {
                        ok = [flag boolValue];
                    }
                    NSString *srvMsg = [json[@"message"] isKindOfClass:[NSString class]] ? json[@"message"] :
                                       ([json[@"msg"] isKindOfClass:[NSString class]] ? json[@"msg"] : nil);
                    if (srvMsg.length > 0) {
                        msg = srvMsg;
                    }
                }
            } else if (err) {
                msg = err.localizedDescription;
            } else if (http) {
                msg = [NSString stringWithFormat:@"HTTP %ld", (long)http.statusCode];
            }

            s.verified = ok;
            if (completion) completion(ok, msg);
        });
    }];
    [task resume];
}

- (void)presentActivationFrom:(UIViewController *)host completion:(void (^)(BOOL done))completion {
    UIWindow *hostWin = host.view.window ?: [UIApplication sharedApplication].keyWindow;
    if (!hostWin) {
        if (completion) completion(NO);
        return;
    }

    [[hostWin viewWithTag:kFinxPromptBackdropTag] removeFromSuperview];
    self.pendingPromptDone = completion;

    UIView *backdrop = [[UIView alloc] initWithFrame:hostWin.bounds];
    backdrop.tag = kFinxPromptBackdropTag;
    backdrop.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.65];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 310, 210)];
    card.center = CGPointMake(CGRectGetMidX(backdrop.bounds), CGRectGetMidY(backdrop.bounds));
    card.backgroundColor = [UIColor colorWithRed:0.11 green:0.12 blue:0.16 alpha:1.0];
    card.layer.cornerRadius = 14.0;
    card.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                            UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 16, 278, 28)];
    title.text = @"FINX MENU ACTIVATION";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:16];
    title.textAlignment = NSTextAlignmentCenter;
    [card addSubview:title];

    UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(16, 56, 278, 38)];
    field.placeholder = @"Enter license key";
    field.text = [self loadSavedKey] ?: @"";
    field.textColor = [UIColor whiteColor];
    field.backgroundColor = [UIColor colorWithRed:0.18 green:0.20 blue:0.26 alpha:1.0];
    field.layer.cornerRadius = 8.0;
    field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 38)];
    field.leftViewMode = UITextFieldViewModeAlways;
    [card addSubview:field];

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(16, 100, 278, 34)];
    status.text = @"Enter your key to unlock features.";
    status.textColor = [UIColor lightGrayColor];
    status.font = [UIFont systemFontOfSize:12];
    status.numberOfLines = 2;
    status.textAlignment = NSTextAlignmentCenter;
    [card addSubview:status];

    UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    cancelBtn.frame = CGRectMake(16, 148, 128, 40);
    [cancelBtn setTitle:@"Cancel" forState:UIControlStateNormal];
    [cancelBtn setTitleColor:[UIColor lightGrayColor] forState:UIControlStateNormal];
    [card addSubview:cancelBtn];

    UIButton *submitBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    submitBtn.frame = CGRectMake(166, 148, 128, 40);
    [submitBtn setTitle:@"Activate" forState:UIControlStateNormal];
    [submitBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    submitBtn.backgroundColor = [UIColor systemBlueColor];
    submitBtn.layer.cornerRadius = 8.0;
    [card addSubview:submitBtn];

    objc_setAssociatedObject(cancelBtn, "finx_backdrop", backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(submitBtn, "finx_backdrop", backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(submitBtn, "finx_field", field, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(submitBtn, "finx_status", status, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    [cancelBtn addTarget:self action:@selector(finxCancelPrompt:) forControlEvents:UIControlEventTouchUpInside];
    [submitBtn addTarget:self action:@selector(finxSubmitPrompt:) forControlEvents:UIControlEventTouchUpInside];

    [backdrop addSubview:card];
    [hostWin addSubview:backdrop];
}

- (void)finxCancelPrompt:(UIButton *)sender {
    UIView *backdrop = objc_getAssociatedObject(sender, "finx_backdrop");
    [backdrop removeFromSuperview];
    void (^cb)(BOOL) = self.pendingPromptDone;
    self.pendingPromptDone = nil;
    if (cb) cb(NO);
}

- (void)finxSubmitPrompt:(UIButton *)sender {
    UIView *backdrop = objc_getAssociatedObject(sender, "finx_backdrop");
    UITextField *field = objc_getAssociatedObject(sender, "finx_field");
    UILabel *status = objc_getAssociatedObject(sender, "finx_status");
    NSString *entered = field.text ?: @"";

    status.text = @"Verifying...";
    status.textColor = [UIColor systemYellowColor];

    __weak FinxAuthManager *weakSelf = self;
    [self verifyKey:entered completion:^(BOOL ok, NSString *msg) {
        FinxAuthManager *s = weakSelf;
        if (!s) return;
        if (ok) {
            [s saveKey:entered];
            [backdrop removeFromSuperview];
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

static void FinxRefreshRuntimePointers(void) {
    uintptr_t base = FinxBridgeGetBase();
    if (base == 0) {
        base = (uintptr_t)_dyld_get_image_vmaddr_slide(0);
        if (base != 0) {
            FinxBridgeSetBase(base);
        }
    }
    if (base == 0) return;

    uintptr_t matchPtr = 0;
    if (FinxMemReadPointer(base + FinxOffsets::MatchStatus, &matchPtr)) {
        g_FinxState.matchObj = matchPtr;
    }

    uintptr_t playerPtr = 0;
    if (FinxMemReadPointer(base + FinxOffsets::Player_Data, &playerPtr)) {
        g_FinxState.localPlayer = playerPtr;
    }

    uintptr_t avatarPtr = 0;
    if (FinxMemReadPointer(base + FinxOffsets::Avatar_Data, &avatarPtr)) {
        g_FinxState.avatarObj = avatarPtr;
        uintptr_t dataPtr = 0;
        if (FinxMemReadPointer(avatarPtr + FinxOffsets::Avatar_Data, &dataPtr)) {
            g_FinxState.avatarData = dataPtr;
        }
    }

    uintptr_t camPtr = 0;
    if (FinxMemReadPointer(base + FinxOffsets::MainCameraTransform, &camPtr)) {
        g_FinxState.cameraTransform = camPtr;
    }
}

@implementation FinxMenuController {
    BOOL _checkingAuth;
}

+ (instancetype)shared {
    static FinxMenuController *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[FinxMenuController alloc] init];
    });
    return inst;
}

- (void)ensureOverlayWindow {
    if (self.overlayWindow) return;

    UIWindowScene *activeScene = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (scene.activationState == UISceneActivationStateForegroundActive &&
                [scene isKindOfClass:[UIWindowScene class]]) {
                activeScene = (UIWindowScene *)scene;
                break;
            }
        }
    }

    FinxPassthroughWindow *win = nil;
    if (activeScene) {
        win = [[FinxPassthroughWindow alloc] initWithWindowScene:activeScene];
        win.frame = activeScene.coordinateSpace.bounds;
    } else {
        win = [[FinxPassthroughWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    win.windowLevel = UIWindowLevelAlert + 100;
    win.backgroundColor = [UIColor clearColor];
    win.rootViewController = self;
    win.hidden = NO;
    self.overlayWindow = win;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    // زر عائم قابل للسحب
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(20, 140, 56, 56);
    btn.backgroundColor = [UIColor colorWithRed:0.10 green:0.12 blue:0.18 alpha:0.92];
    btn.layer.cornerRadius = 28.0;
    btn.layer.borderWidth = 1.5;
    btn.layer.borderColor = [UIColor systemBlueColor].CGColor;
    btn.layer.shadowColor = [UIColor blackColor].CGColor;
    btn.layer.shadowOpacity = 0.45;
    btn.layer.shadowRadius = 6.0;
    btn.layer.shadowOffset = CGSizeMake(0, 2);
    [btn setTitle:@"FINX" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [btn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleButtonPan:)];
    [btn addGestureRecognizer:pan];

    NSString *savedPos = [[NSUserDefaults standardUserDefaults] stringForKey:kFinxBtnPosKey];
    if (savedPos.length > 0) {
        CGPoint p = CGPointFromString(savedPos);
        if (p.x > 0 && p.y > 0) {
            btn.center = p;
        }
    }

    [self.view addSubview:btn];
    self.floatingButton = btn;

    UIView *container = [[UIView alloc] initWithFrame:CGRectMake(24, 90, 320, 450)];
    container.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
    container.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.14 alpha:0.95];
    container.layer.cornerRadius = 14.0;
    container.hidden = YES;
    [self.view addSubview:container];
    self.menuContainer = container;

    UILabel *header = [[UILabel alloc] initWithFrame:CGRectMake(16, 14, 220, 26)];
    header.text = @"FINX MENU";
    header.textColor = [UIColor whiteColor];
    header.font = [UIFont boldSystemFontOfSize:18];
    [container addSubview:header];

    UIButton *closeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    closeBtn.frame = CGRectMake(252, 12, 54, 30);
    [closeBtn setTitle:@"Close" forState:UIControlStateNormal];
    [closeBtn addTarget:self action:@selector(toggleMenu) forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:closeBtn];

    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(16, 44, 288, 20)];
    status.textColor = [UIColor systemGreenColor];
    status.font = [UIFont systemFontOfSize:12];
    [container addSubview:status];
    self.statusLabel = status;

    UILabel *telemetry = [[UILabel alloc] initWithFrame:CGRectMake(16, 66, 288, 34)];
    telemetry.textColor = [UIColor lightGrayColor];
    telemetry.font = [UIFont systemFontOfSize:11];
    telemetry.numberOfLines = 2;
    [container addSubview:telemetry];
    self.telemetryLabel = telemetry;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(16, 108, 288, 276)];
    [container addSubview:scroll];
    self.scrollView = scroll;

    UIButton *reverifyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    reverifyBtn.frame = CGRectMake(16, 396, 288, 38);
    [reverifyBtn setTitle:@"Re-verify Key" forState:UIControlStateNormal];
    [reverifyBtn addTarget:self action:@selector(reverifyKey) forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:reverifyBtn];

    [self reloadContent];
    [self updateStatusLabel];
    [self updateTelemetryLabel];

    self.telemetryTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                          target:self
                                                        selector:@selector(updateTelemetryLabel)
                                                        userInfo:nil
                                                         repeats:YES];
}

- (void)handleButtonPan:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.view];
    UIView *v = pan.view;
    if (!v) return;

    CGPoint newCenter = CGPointMake(v.center.x + translation.x, v.center.y + translation.y);
    CGFloat halfW = CGRectGetWidth(v.bounds) * 0.5;
    CGFloat halfH = CGRectGetHeight(v.bounds) * 0.5;
    CGFloat maxX = CGRectGetWidth(self.view.bounds) - halfW;
    CGFloat maxY = CGRectGetHeight(self.view.bounds) - halfH;

    newCenter.x = MAX(halfW, MIN(newCenter.x, maxX));
    newCenter.y = MAX(halfH + 20.0, MIN(newCenter.y, maxY));

    v.center = newCenter;
    [pan setTranslation:CGPointZero inView:self.view];

    if (pan.state == UIGestureRecognizerStateEnded) {
        [[NSUserDefaults standardUserDefaults] setObject:NSStringFromCGPoint(newCenter) forKey:kFinxBtnPosKey];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
}

- (void)updateStatusLabel {
    BOOL ok = [[FinxAuthManager shared] isVerified];
    self.statusLabel.text = ok ? @"Status: Verified" : @"Status: Locked";
    self.statusLabel.textColor = ok ? [UIColor systemGreenColor] : [UIColor systemRedColor];
}

- (void)updateTelemetryLabel {
    FinxRefreshRuntimePointers();
    BOOL dead = FinxBridgeIsPlayerDead(g_FinxState.localPlayer);
    BOOL bot  = FinxBridgeIsClientBot(g_FinxState.localPlayer);
    BOOL vis  = FinxBridgeIsAvatarVisible(g_FinxState.avatarObj);
    BOOL team = FinxBridgeIsTeamAvatar(g_FinxState.avatarData);
    float timer = FinxBridgeGetGameTimer(g_FinxState.matchObj);
    float dt = FinxBridgeReadFloatAtOffset(g_FinxState.matchObj, FinxOffsets::FixedDeltaTime, 0.0f);

    self.telemetryLabel.text = [NSString stringWithFormat:@"T:%.1f dt:%.3f | Dead:%d Bot:%d Vis:%d Team:%d",
                                timer, dt, dead, bot, vis, team];
}

- (void)reloadContent {
    for (UIView *sub in [self.scrollView.subviews copy]) {
        [sub removeFromSuperview];
    }

    NSArray<NSString *> *titles = @[
        @"ESP / Visibility",
        @"Aim Assist",
        @"No Reload",
        @"Bot Filter"
    ];

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDictionary *savedSwitches = [ud dictionaryForKey:kFinxSwitchesKey] ?: @{};

    CGFloat y = 8;
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSString *name = titles[i];
        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(0, y, 210, 32)];
        lbl.text = name;
        lbl.textColor = [UIColor whiteColor];
        lbl.font = [UIFont systemFontOfSize:14];
        [self.scrollView addSubview:lbl];

        UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(230, y, 51, 31)];
        sw.tag = (NSInteger)i;
        sw.on = [savedSwitches[name] boolValue];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        [self.scrollView addSubview:sw];

        y += 46;
    }

    UILabel *sliderLbl = [[UILabel alloc] initWithFrame:CGRectMake(0, y, 288, 24)];
    sliderLbl.text = @"Aim Smoothness";
    sliderLbl.textColor = [UIColor lightGrayColor];
    sliderLbl.font = [UIFont systemFontOfSize:13];
    [self.scrollView addSubview:sliderLbl];

    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, y + 28, 288, 31)];
    slider.minimumValue = 0.0f;
    slider.maximumValue = 1.0f;
    NSDictionary *savedSliders = [ud dictionaryForKey:kFinxSlidersKey] ?: @{};
    slider.value = [savedSliders[@"smoothness"] floatValue];
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [self.scrollView addSubview:slider];

    self.scrollView.contentSize = CGSizeMake(288, y + 76);
}

- (void)switchChanged:(UISwitch *)sender {
    NSArray<NSString *> *titles = @[
        @"ESP / Visibility",
        @"Aim Assist",
        @"No Reload",
        @"Bot Filter"
    ];
    if (sender.tag < 0 || (NSUInteger)sender.tag >= titles.count) return;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *dict = [[ud dictionaryForKey:kFinxSwitchesKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    dict[titles[(NSUInteger)sender.tag]] = @(sender.isOn);
    [ud setObject:dict forKey:kFinxSwitchesKey];
    [ud synchronize];

    FinxBridgeSyncSettings([[FinxAuthManager shared] isVerified]);
}

- (void)sliderChanged:(UISlider *)sender {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *dict = [[ud dictionaryForKey:kFinxSlidersKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    dict[@"smoothness"] = @(sender.value);
    [ud setObject:dict forKey:kFinxSlidersKey];
    [ud synchronize];

    FinxBridgeSyncSettings([[FinxAuthManager shared] isVerified]);
}

- (void)toggleMenu {
    [self ensureOverlayWindow];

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
        [self updateTelemetryLabel];
        FinxBridgeSyncSettings(YES);
        return;
    }

    NSString *saved = [auth loadSavedKey];
    if (saved.length == 0) {
        __weak FinxMenuController *w = self;
        [auth presentActivationFrom:self.overlayWindow.rootViewController completion:^(BOOL done) {
            FinxMenuController *s = w;
            if (s && done) {
                s.menuContainer.hidden = NO;
                s.isOpen = YES;
                [s reloadContent];
                [s updateTelemetryLabel];
            }
        }];
        return;
    }

    if (_checkingAuth) return;
    _checkingAuth = YES;

    __weak FinxMenuController *w = self;
    [auth verifyKey:saved completion:^(BOOL ok, NSString *msg) {
        (void)msg;
        FinxMenuController *s = w;
        if (!s) return;
        s->_checkingAuth = NO;
        if (ok) {
            s.menuContainer.hidden = NO;
            s.isOpen = YES;
            [s reloadContent];
            [s updateTelemetryLabel];
            FinxBridgeSyncSettings(YES);
        } else {
            [auth presentActivationFrom:s.overlayWindow.rootViewController completion:^(BOOL done) {
                if (done) {
                    s.menuContainer.hidden = NO;
                    s.isOpen = YES;
                    [s reloadContent];
                    [s updateTelemetryLabel];
                }
            }];
        }
    }];
}

- (void)reverifyKey {
    [self ensureOverlayWindow];
    FinxAuthManager *auth = [FinxAuthManager shared];
    __weak FinxMenuController *w = self;
    [auth presentActivationFrom:self.overlayWindow.rootViewController completion:^(BOOL done) {
        FinxMenuController *s = w;
        if (s && done) {
            s.menuContainer.hidden = NO;
            s.isOpen = YES;
            [s reloadContent];
            [s updateTelemetryLabel];
        }
    }];
}

@end

static void finx_bootstrap_once(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        FinxRefreshRuntimePointers();
        FinxAuthManager *auth = [FinxAuthManager shared];
        NSString *saved = [auth loadSavedKey];
        if (saved.length > 0) {
            [auth verifyKey:saved completion:^(BOOL ok, NSString *msg) {
                (void)msg;
                FinxBridgeSyncSettings(ok);
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[FinxMenuController shared] updateStatusLabel];
                });
            }];
        }

        // إظهار الزر العائم بعد جاهزية واجهة التطبيق
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[FinxMenuController shared] ensureOverlayWindow];
        });
    });
}

%ctor {
    @autoreleasepool {
        finx_bootstrap_once();
    }
}
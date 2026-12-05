//
//  PiPBarSettingsController.m
//  设置页主控制器（编译型 PreferenceLoader bundle，不依赖 Cephei）
//  直接读写全局 plist 文件（见 PiPBarPrefsBridge.h），与 Tweak.x 的 pipPref
//  命中同一物理文件，绕开 roothide per-app NSUserDefaults 容器隔离。
//
//  v0.46 重设计（只剩极简模式）：
//   * 顶部一张「手势示意图」：画中画各区域对应什么手势，关掉的功能显示为灰色。
//   * 分组：启用 / 进度条 / 点按 / 滑动与长按 / 诊断。外框相关 7 项全部删除。
//   * 步长改分段选择（5/10/15/30 秒）；滑块 cell 随之删除。
//   * 「诊断日志」一个开关（HIER 并入），默认关；新增「清空日志」按钮。
//
//  供 cell 方式沿用 v0.22 / v0.37g 已验证的定案：plist 写系统 cell 类型（保证框架当它是真行、
//  行映射正确），在 tableView:cellForRowAtIndexPath: 拦截并供自己的 cell，值直接读写全局 plist。
//  （PSSwitchCell 在 roothide 下不回调 setPreferenceValue:，见 PiPSwitchCell 注释。）
//
//  ⚠️ 屏幕可见中文全部来自 Root.plist（含示意图文案 pipDiagram），不写在 .m 里：
//  本工具链可能剥离二进制里的非 ASCII cstring。
//

#import "PiPBarSettingsController.h"
#import <UIKit/UIKit.h>
#import <Preferences/PSSpecifier.h>
#import "PiPBarPrefsBridge.h"

@interface PSListController (PiPPrefsBridge)
- (void)setPreferenceValue:(id)value forSpecifier:(PSSpecifier *)specifier;
- (UITableView *)table;
@end

#define PIP_LOG_TWEAK @"/var/mobile/Library/Logs/PiPBar.log"
#define PIP_LOG_PREFS @"/var/mobile/Library/Logs/PiPBarPrefs.log"

// 设置面板自己的文件日志（独立文件）。与 tweak 共用总开关（全局 plist 的 FileLog，v0.46 默认关）。
// force=YES 例外：只给「开关被拨动」那一行用，保证「关闭日志」这个动作本身留痕。
static void pipPrefsLogEx(BOOL force, NSString *line) {
    if (!force) {
        id v = pip_globalPrefs()[@"FileLog"];
        if (v == nil || [v boolValue] == NO) return;
    }
    @try {
        NSString *path = PIP_LOG_PREFS;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSDictionary *attr = [fm attributesOfItemAtPath:path error:nil];
        if (attr != nil && [attr fileSize] > 256 * 1024) {
            [fm removeItemAtPath:path error:nil];
        }
        static NSDateFormatter *df;
        if (df == nil) {
            df = [[NSDateFormatter alloc] init];
            df.dateFormat = @"HH:mm:ss";
        }
        NSString *out = [NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:[NSDate date]], line];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (fh == nil) {
            [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else {
            [fh seekToEndOfFile];
            [fh writeData:[out dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        }
        NSLog(@"[PiPBarPrefs] %@", line);
    } @catch (NSException *e) { /* 忽略 */ }
}

#define pipPrefsLog(fmt, ...)      pipPrefsLogEx(NO,  [NSString stringWithFormat:fmt, ##__VA_ARGS__])
#define pipPrefsLogForce(fmt, ...) pipPrefsLogEx(YES, [NSString stringWithFormat:fmt, ##__VA_ARGS__])

// 当前值：全局 plist 优先，没有就用 specifier 的 default
static id pipCurrentValue(PSSpecifier *spec) {
    NSString *key = [spec propertyForKey:@"key"];
    id cur = (key != nil) ? pip_globalPrefs()[key] : nil;
    if (cur == nil) cur = [spec propertyForKey:@"default"];
    return cur;
}

#pragma mark - 手势示意图

// 画中画示意：各区域 = 哪个手势；功能关掉的区域显示为灰色并标注「已关」。
// 分区与 Tweak.x 一致：顶部 1/3 = 两角(各 25%) 系统 + 中间播放暂停；下 2/3 = 左右各 35% 快退/快进，
// 中间 30% 双击全屏；底部一条进度条。
@interface PiPGestureDiagramView : UIView
@property (nonatomic, copy) NSDictionary *labels;   // 来自 Root.plist 的 pipDiagram
@end

@implementation PiPGestureDiagramView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (NSString *)pipText:(NSString *)key fallback:(NSString *)fb {
    NSString *s = self.labels[key];
    return s.length > 0 ? s : fb;
}

static BOOL pipPrefBool(NSDictionary *g, NSString *key, BOOL def) {
    id v = g[key];
    return v != nil ? [v boolValue] : def;
}

- (void)pipDrawZone:(CGRect)r text:(NSString *)text on:(BOOL)on system:(BOOL)system {
    UIColor *fill;
    if (system)  fill = [UIColor colorWithWhite:0.5 alpha:0.35];
    else if (on) fill = [UIColor colorWithRed:0.0 green:0.62 blue:0.70 alpha:0.85];
    else         fill = [UIColor colorWithWhite:0.5 alpha:0.15];
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(r, 1.5, 1.5) cornerRadius:6.0];
    [fill setFill];
    [p fill];
    NSString *t = text;
    if (!on && !system) t = [text stringByAppendingString:[self pipText:@"off" fallback:@" (off)"]];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.alignment = NSTextAlignmentCenter;
    ps.lineBreakMode = NSLineBreakByWordWrapping;
    UIColor *tc = (on && !system) ? UIColor.whiteColor : UIColor.secondaryLabelColor;
    NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium],
                            NSForegroundColorAttributeName: tc,
                            NSParagraphStyleAttributeName: ps};
    CGRect inner = CGRectInset(r, 4.0, 2.0);
    CGRect bound = [t boundingRectWithSize:inner.size options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:attrs context:nil];
    CGRect tr = CGRectMake(inner.origin.x, CGRectGetMidY(inner) - ceil(bound.size.height) / 2.0,
                           inner.size.width, ceil(bound.size.height));
    [t drawInRect:tr withAttributes:attrs];
}

- (void)drawRect:(CGRect)rect {
    NSDictionary *g = pip_globalPrefs();
    BOOL enabled = pipPrefBool(g, @"Enabled", YES);
    BOOL skip    = enabled && pipPrefBool(g, @"TapSkip", YES);
    BOOL play    = enabled && pipPrefBool(g, @"TapPlayPause", YES);
    BOOL restore = enabled && pipPrefBool(g, @"DoubleTapRestore", YES);
    BOOL prog    = enabled && pipPrefBool(g, @"ShowProgress", YES);
    BOOL ab      = enabled && pipPrefBool(g, @"ABRepeat", NO);
    BOOL freeOn  = enabled && pipPrefBool(g, @"FreeMove", YES);
    BOOL episode = enabled && pipPrefBool(g, @"EpisodeSwipe", NO);
    id sv = g[@"SkipSeconds"];
    NSString *secs = [NSString stringWithFormat:@"%ld", (long)(sv != nil ? [sv integerValue] : 10)];

    CGFloat W = CGRectGetWidth(self.bounds);
    CGFloat pw = MIN(320.0, W - 48.0);
    CGFloat ph = round(pw * 9.0 / 16.0);
    CGRect pip = CGRectMake(round((W - pw) / 2.0), 16.0, pw, ph);

    // 画中画外框
    UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:pip cornerRadius:14.0];
    [[UIColor colorWithWhite:0.08 alpha:1.0] setFill];
    [frame fill];

    CGFloat x0 = CGRectGetMinX(pip), y0 = CGRectGetMinY(pip);
    CGFloat topH = round(ph * 0.33);
    CGFloat barH = 22.0;
    CGFloat midH = ph - topH - barH;
    CGFloat cw = round(pw * 0.25);
    CGFloat sideW = round(pw * 0.35);

    [self pipDrawZone:CGRectMake(x0, y0, cw, topH) text:[self pipText:@"system" fallback:@"System"] on:YES system:YES];
    [self pipDrawZone:CGRectMake(x0 + pw - cw, y0, cw, topH) text:[self pipText:@"system" fallback:@"System"] on:YES system:YES];
    [self pipDrawZone:CGRectMake(x0 + cw, y0, pw - cw * 2.0, topH)
                 text:[self pipText:@"play" fallback:@"Tap: play/pause"] on:play system:NO];

    NSString *back = [[self pipText:@"back" fallback:@"Tap: -{s}s"] stringByReplacingOccurrencesOfString:@"{s}" withString:secs];
    NSString *fwd  = [[self pipText:@"fwd"  fallback:@"Tap: +{s}s"] stringByReplacingOccurrencesOfString:@"{s}" withString:secs];
    [self pipDrawZone:CGRectMake(x0, y0 + topH, sideW, midH) text:back on:skip system:NO];
    [self pipDrawZone:CGRectMake(x0 + pw - sideW, y0 + topH, sideW, midH) text:fwd on:skip system:NO];
    [self pipDrawZone:CGRectMake(x0 + sideW, y0 + topH, pw - sideW * 2.0, midH)
                 text:[self pipText:@"restore" fallback:@"Double-tap: fullscreen"] on:restore system:NO];

    NSString *barText = ab ? [self pipText:@"barAB" fallback:@"Progress · long-press A-B"]
                           : [self pipText:@"bar" fallback:@"Progress"];
    [self pipDrawZone:CGRectMake(x0, y0 + ph - barH, pw, barH) text:barText on:prog system:NO];

    // 画面外的两条整窗手势
    CGFloat ly = CGRectGetMaxY(pip) + 10.0;
    CGFloat half = (pw - 8.0) / 2.0;
    [self pipDrawZone:CGRectMake(x0, ly, half, 26.0)
                 text:[self pipText:@"free" fallback:@"Long-press: free move"] on:freeOn system:NO];
    [self pipDrawZone:CGRectMake(x0 + half + 8.0, ly, half, 26.0)
                 text:[self pipText:@"episode" fallback:@"Swipe up/down: episode"] on:episode system:NO];
}

@end

#pragma mark - 自定义开关 cell（v0.37g）
// PSSwitchCell 的改动在 roothide 下**不会**回调 setPreferenceValue:forSpecifier:（真机日志实证）
// ⇒ 拨了不落盘、下次进面板「弹回」。故由控制器供 PiPSwitchCell，值直接读写全局 plist。

@protocol PiPRowDelegate <NSObject>
- (void)pipRowChangedKey:(NSString *)key value:(id)value;
@end

@interface PiPSwitchCell : UITableViewCell
@property (nonatomic, retain) PSSpecifier *pipSpecifier;
- (void)pipRefresh;
@end

@implementation PiPSwitchCell {
    UILabel *_titleLabel;
    UISwitch *_sw;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.textLabel.hidden = YES;
        self.detailTextLabel.hidden = YES;
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:17.0];
        _titleLabel.textColor = UIColor.labelColor;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.minimumScaleFactor = 0.8;
        [self.contentView addSubview:_titleLabel];
        _sw = [[UISwitch alloc] init];
        [_sw addTarget:self action:@selector(pipSwitchFlipped:) forControlEvents:UIControlEventValueChanged];
        self.accessoryView = _sw;
    }
    return self;
}

- (void)pipSwitchFlipped:(UISwitch *)sw {
    id target = self.pipSpecifier.target;
    NSString *key = [self.pipSpecifier propertyForKey:@"key"];
    if (key != nil && [target conformsToProtocol:@protocol(PiPRowDelegate)]) {
        [(id<PiPRowDelegate>)target pipRowChangedKey:key value:@(sw.on)];
    }
}

- (void)pipRefresh {
    NSString *nm = self.pipSpecifier.name;
    if (nm.length == 0) nm = [self.pipSpecifier propertyForKey:@"label"];
    _titleLabel.text = nm;
    id cur = pipCurrentValue(self.pipSpecifier);
    _sw.on = cur ? [cur boolValue] : NO;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w < 10.0) return;
    CGFloat pad = 16.0;
    _titleLabel.frame = CGRectMake(pad, 0, w - pad * 2.0, CGRectGetHeight(self.contentView.bounds));
}

@end

#pragma mark - 分段选择 cell（v0.46：快进快退步长）
// 选项取自 specifier 的 validValues / validTitles（Root.plist 里写 PSSegmentCell）。

@interface PiPSegmentCell : UITableViewCell
@property (nonatomic, retain) PSSpecifier *pipSpecifier;
- (void)pipRefresh;
@end

@implementation PiPSegmentCell {
    UILabel *_titleLabel;
    UISegmentedControl *_seg;
    NSArray *_values;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.textLabel.hidden = YES;
        self.detailTextLabel.hidden = YES;
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:17.0];
        _titleLabel.textColor = UIColor.labelColor;
        [self.contentView addSubview:_titleLabel];
        _seg = [[UISegmentedControl alloc] initWithItems:@[]];
        [_seg addTarget:self action:@selector(pipSegChanged:) forControlEvents:UIControlEventValueChanged];
        [self.contentView addSubview:_seg];
    }
    return self;
}

- (void)pipRefresh {
    NSString *nm = self.pipSpecifier.name;
    if (nm.length == 0) nm = [self.pipSpecifier propertyForKey:@"label"];
    _titleLabel.text = nm;
    _values = [self.pipSpecifier propertyForKey:@"validValues"] ?: @[];
    NSArray *titles = [self.pipSpecifier propertyForKey:@"validTitles"];
    [_seg removeAllSegments];
    for (NSUInteger i = 0; i < _values.count; i++) {
        NSString *t = (i < titles.count) ? titles[i] : [_values[i] description];
        [_seg insertSegmentWithTitle:t atIndex:i animated:NO];
    }
    id cur = pipCurrentValue(self.pipSpecifier);
    NSInteger sel = UISegmentedControlNoSegment;
    for (NSUInteger i = 0; i < _values.count; i++) {
        if ([_values[i] doubleValue] == [cur doubleValue]) { sel = (NSInteger)i; break; }
    }
    _seg.selectedSegmentIndex = sel;
    [self setNeedsLayout];
}

- (void)pipSegChanged:(UISegmentedControl *)seg {
    NSInteger i = seg.selectedSegmentIndex;
    if (i < 0 || (NSUInteger)i >= _values.count) return;
    id target = self.pipSpecifier.target;
    NSString *key = [self.pipSpecifier propertyForKey:@"key"];
    if (key != nil && [target conformsToProtocol:@protocol(PiPRowDelegate)]) {
        [(id<PiPRowDelegate>)target pipRowChangedKey:key value:_values[(NSUInteger)i]];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = CGRectGetWidth(self.contentView.bounds);
    if (w < 10.0) return;
    CGFloat pad = 16.0;
    _titleLabel.frame = CGRectMake(pad, 10.0, w - pad * 2.0, 22.0);
    _seg.frame = CGRectMake(pad, 40.0, w - pad * 2.0, 32.0);
}

@end

#pragma mark - 主控制器

@interface PiPBarSettingsController () <PiPRowDelegate>
@end

@implementation PiPBarSettingsController {
    PiPGestureDiagramView *_diagram;
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

- (BOOL)pipIsSegmentKey:(NSString *)key {
    return [key isEqualToString:@"SkipSeconds"];
}

// 带 key 且不是分段的行 = 开关行（分组 / 按钮行无 key，被 key==nil 挡掉）
- (BOOL)pipIsSwitchKey:(NSString *)key {
    if (key == nil) return NO;
    return ![self pipIsSegmentKey:key];
}

- (PSSpecifier *)pipSpecAt:(NSIndexPath *)indexPath {
    @try {
        return [self specifierAtIndexPath:indexPath];
    } @catch (NSException *e) {
        return nil;
    }
}

#pragma mark - 示意图（tableHeaderView）

- (void)pipInstallDiagram {
    UITableView *tv = [self respondsToSelector:@selector(table)] ? [self table] : nil;
    if (tv == nil) return;
    CGFloat w = CGRectGetWidth(tv.bounds);
    if (w < 100.0) w = CGRectGetWidth(UIScreen.mainScreen.bounds);
    CGFloat pw = MIN(320.0, w - 48.0);
    CGFloat h = 16.0 + round(pw * 9.0 / 16.0) + 10.0 + 26.0 + 8.0;
    if (_diagram == nil) {
        _diagram = [[PiPGestureDiagramView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
        NSString *path = [[NSBundle bundleForClass:self.class] pathForResource:@"Root" ofType:@"plist"];
        NSDictionary *root = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
        _diagram.labels = root[@"pipDiagram"];
    }
    if (tv.tableHeaderView != _diagram || fabs(CGRectGetWidth(_diagram.frame) - w) > 0.5) {
        _diagram.frame = CGRectMake(0, 0, w, h);
        tv.tableHeaderView = _diagram;
    }
    [_diagram setNeedsDisplay];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self pipInstallDiagram];   // 横竖屏 / 首次布局后按真实宽度重排
}

#pragma mark - 供 cell

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self pipSpecAt:indexPath];
    NSString *key = [spec propertyForKey:@"key"];
    if (spec != nil && [self pipIsSegmentKey:key]) {
        PiPSegmentCell *cell = [tableView dequeueReusableCellWithIdentifier:@"PiPSegmentCell"];
        if (cell == nil) {
            cell = [[PiPSegmentCell alloc] initWithStyle:UITableViewCellStyleDefault
                                         reuseIdentifier:@"PiPSegmentCell"];
        }
        cell.pipSpecifier = spec;
        [cell pipRefresh];
        return cell;
    }
    if (spec != nil && [self pipIsSwitchKey:key]) {
        PiPSwitchCell *cell = [tableView dequeueReusableCellWithIdentifier:@"PiPSwitchCell"];
        if (cell == nil) {
            cell = [[PiPSwitchCell alloc] initWithStyle:UITableViewCellStyleDefault
                                        reuseIdentifier:@"PiPSwitchCell"];
        }
        cell.pipSpecifier = spec;
        [cell pipRefresh];
        return cell;
    }
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
}

- (CGFloat)tableView:(UITableView *)tableView
heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    PSSpecifier *spec = [self pipSpecAt:indexPath];
    if (spec != nil && [self pipIsSegmentKey:[spec propertyForKey:@"key"]]) return 84.0;
    return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

#pragma mark - 写入（全局 plist + darwin 通知，tweak 读同一物理文件）

- (void)pipRowChangedKey:(NSString *)key value:(id)value {
    if (key == nil) return;
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithContentsOfFile:kPIPGlobalPlist];
    if (d == nil) d = [NSMutableDictionary dictionary];
    if (value) d[key] = value; else [d removeObjectForKey:key];
    BOOL ok = [d writeToFile:kPIPGlobalPlist atomically:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kPIPReloadNotify, NULL, NULL, YES);
    pipPrefsLogForce(@"set %@ -> %@ write=%d", key, value, ok);
    [_diagram setNeedsDisplay];
}

// 兜底：框架自己的 cell（若拦截没生效）仍会走这里
- (void)setPreferenceValue:(id)value forSpecifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value forSpecifier:specifier];
    NSString *key = [specifier propertyForKey:@"key"];
    if (key == nil) return;
    [self pipRowChangedKey:key value:value];
}

#pragma mark - 按钮

- (void)pipClearLogs {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:PIP_LOG_TWEAK error:nil];
    [fm removeItemAtPath:PIP_LOG_PREFS error:nil];
    pipPrefsLogForce(@"logs cleared");
}

#pragma mark - 生命周期

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // v0.38b：设置进程也跑一次偏好迁移（幂等：新文件存在即不动）
    pipMigratePrefsOnce();
    if (!_specifiers) [self specifiers];
    [self pipInstallDiagram];
    // 权威源是全局 plist（tweak 只读它）⇒ 单向同步【全局 plist → suite】，只为让框架 cell 显示正确值；
    // **绝不**反向覆盖全局 plist（v0.25 教训）。
    NSDictionary *global = pip_globalPrefs();
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.zlhkf.pipbar"];
    for (PSSpecifier *spec in _specifiers) {
        NSString *key = [spec propertyForKey:@"key"];
        if (!key) continue;
        id val = global[key];
        if (val) [d setObject:val forKey:key];
    }
    [d synchronize];
    [[self table] reloadData];
}

@end

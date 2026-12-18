//
//  VLuaDebugHUD.m
//  VoidLink VLA debug layer
//

#import "VLuaDebugHUD.h"

@interface VLuaDebugHUD () <UIGestureRecognizerDelegate>
@end

@implementation VLuaDebugHUD {
    UIView *_panel;
    UIView *_header;
    UILabel *_titleLabel;
    UILabel *_contentLabel;
    UIButton *_toggleButton;
    UIButton *_clearButton;
    UIButton *_collapseButton;
    BOOL _collapsedByUser;
    BOOL _observing;
}

+ (VLuaDebugHUD *)shared {
    static VLuaDebugHUD *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[VLuaDebugHUD alloc] initWithFrame:CGRectZero];
    });
    return shared;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = YES;

        _panel = [[UIView alloc] initWithFrame:CGRectZero];
        _panel.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.74];
        _panel.layer.cornerRadius = 9;
        _panel.layer.borderWidth = 0.7;
        _panel.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
        _panel.clipsToBounds = YES;
        [self addSubview:_panel];

        _header = [[UIView alloc] initWithFrame:CGRectZero];
        _header.backgroundColor = [UIColor clearColor];
        _header.userInteractionEnabled = YES;
        [_panel addSubview:_header];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = @"发送指令";
        _titleLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
        if (@available(iOS 13.0, *)) {
            _titleLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
        } else {
            _titleLabel.font = [UIFont boldSystemFontOfSize:10];
        }
        _titleLabel.userInteractionEnabled = NO;
        [_header addSubview:_titleLabel];

        _toggleButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _toggleButton.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:9 weight:UIFontWeightBold];
        _toggleButton.layer.cornerRadius = 4;
        _toggleButton.clipsToBounds = YES;
        [_toggleButton addTarget:self action:@selector(toggleTapped) forControlEvents:UIControlEventTouchUpInside];
        [_header addSubview:_toggleButton];

        _clearButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_clearButton setTitle:@"清空" forState:UIControlStateNormal];
        [_clearButton setTitleColor:[UIColor colorWithWhite:0.9 alpha:1.0] forState:UIControlStateNormal];
        _clearButton.titleLabel.font = [UIFont systemFontOfSize:9 weight:UIFontWeightMedium];
        _clearButton.layer.cornerRadius = 4;
        _clearButton.layer.borderWidth = 0.5;
        _clearButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
        [_clearButton addTarget:self action:@selector(clearTapped) forControlEvents:UIControlEventTouchUpInside];
        [_header addSubview:_clearButton];

        _collapseButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_collapseButton setTitle:@"收起" forState:UIControlStateNormal];
        [_collapseButton setTitleColor:[UIColor colorWithWhite:0.9 alpha:1.0] forState:UIControlStateNormal];
        _collapseButton.titleLabel.font = [UIFont systemFontOfSize:9 weight:UIFontWeightMedium];
        _collapseButton.layer.cornerRadius = 4;
        _collapseButton.layer.borderWidth = 0.5;
        _collapseButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
        [_collapseButton addTarget:self action:@selector(collapseTapped) forControlEvents:UIControlEventTouchUpInside];
        [_header addSubview:_collapseButton];

        _contentLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _contentLabel.textColor = [UIColor colorWithRed:0.60 green:0.95 blue:0.70 alpha:1.0];
        if (@available(iOS 13.0, *)) {
            _contentLabel.font = [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightRegular];
        } else {
            _contentLabel.font = [UIFont fontWithName:@"Menlo" size:9.5] ?: [UIFont systemFontOfSize:9.5];
        }
        _contentLabel.numberOfLines = 0;
        _contentLabel.lineBreakMode = NSLineBreakByClipping;
        _contentLabel.userInteractionEnabled = NO;
        [_panel addSubview:_contentLabel];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
        pan.cancelsTouchesInView = NO;
        pan.delegate = self;
        [_header addGestureRecognizer:pan];

        UITapGestureRecognizer *pillTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pillTapped:)];
        pillTap.cancelsTouchesInView = NO;
        [self addGestureRecognizer:pillTap];

        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(logChanged) name:VLuaDebugLogDidChangeNotification object:nil];
        _observing = YES;

        _collapsedByUser = NO;
        [self applyLayout];
    }
    return self;
}

- (void)dealloc {
    if (_observing) [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)attachToView:(UIView *)view {
    if (!view) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.superview != view) {
            [self removeFromSuperview];
            [view addSubview:self];
        }
        self.hidden = NO;
        [view bringSubviewToFront:self];
        [self applyLayout];
        [self placeDefault];
        [self refresh];
    });
}

- (void)detach {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self removeFromSuperview];
    });
}

- (void)placeDefault {
    UIView *sv = self.superview;
    if (!sv) return;
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 0 || h <= 0) return;
    CGFloat safeTop = 8;
    if (@available(iOS 11.0, *)) {
        safeTop = sv.safeAreaInsets.top + 6;
    }
    self.frame = CGRectMake((sv.bounds.size.width - w) / 2.0, safeTop, w, h);
}

- (void)logChanged {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refresh];
    });
}

- (BOOL)isExpanded {
    return ([VLuaDebugLog shared].enabled && !_collapsedByUser);
}

- (void)applyLayout {
    BOOL expanded = [self isExpanded];
    CGRect oldFrame = self.frame;
    if (expanded) {
        CGFloat width = 300;
        CGFloat contentH = 12 * 12.5 + 4; // fixed height for 12 lines
        CGFloat height = 22 + contentH + 6;
        self.bounds = CGRectMake(0, 0, width, height);
        _panel.hidden = NO;
        _panel.frame = self.bounds;
        _header.frame = CGRectMake(0, 0, width, 22);
        _titleLabel.frame = CGRectMake(8, 3, 52, 16);
        _toggleButton.frame = CGRectMake(62, 3, 34, 16);
        _clearButton.frame = CGRectMake(width - 86, 3, 36, 16);
        _collapseButton.frame = CGRectMake(width - 46, 3, 38, 16);
        _contentLabel.hidden = NO;
        _contentLabel.frame = CGRectMake(8, 22, width - 14, contentH);
        if (oldFrame.size.width > 0 && oldFrame.size.height > 0) {
            self.frame = CGRectMake(oldFrame.origin.x, oldFrame.origin.y, width, height);
        } else {
            [self placeDefault];
        }
    } else {
        CGFloat width = 96;
        CGFloat height = 26;
        self.bounds = CGRectMake(0, 0, width, height);
        _panel.hidden = YES;
        if (oldFrame.size.width > 0 && oldFrame.size.height > 0) {
            self.frame = CGRectMake(oldFrame.origin.x, oldFrame.origin.y, width, height);
        } else {
            [self placeDefault];
        }
    }
    [self updateLabels];
    [self setNeedsDisplay];
    if (self.superview) [self.superview bringSubviewToFront:self];
}

- (void)refresh {
    BOOL logEnabled = [VLuaDebugLog shared].enabled;
    if (logEnabled) {
        [_toggleButton setTitle:@"ON" forState:UIControlStateNormal];
        [_toggleButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _toggleButton.backgroundColor = [UIColor colorWithRed:0.14 green:0.62 blue:0.32 alpha:1.0];
    } else {
        [_toggleButton setTitle:@"OFF" forState:UIControlStateNormal];
        [_toggleButton setTitleColor:[UIColor colorWithWhite:0.85 alpha:1.0] forState:UIControlStateNormal];
        _toggleButton.backgroundColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    }
    [self updateLabels];
    [self setNeedsDisplay];
}

- (void)updateLabels {
    BOOL logEnabled = [VLuaDebugLog shared].enabled;
    if (logEnabled) {
        [_toggleButton setTitle:@"ON" forState:UIControlStateNormal];
        [_toggleButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _toggleButton.backgroundColor = [UIColor colorWithRed:0.14 green:0.62 blue:0.32 alpha:1.0];
    } else {
        [_toggleButton setTitle:@"OFF" forState:UIControlStateNormal];
        [_toggleButton setTitleColor:[UIColor colorWithWhite:0.85 alpha:1.0] forState:UIControlStateNormal];
        _toggleButton.backgroundColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    }
    if (![self isExpanded]) return;
    NSArray<NSString *> *lines = [VLuaDebugLog shared].recentLines;
    NSUInteger maxLines = 12;
    NSArray<NSString *> *tail = lines.count > maxLines ? [lines subarrayWithRange:NSMakeRange(lines.count - maxLines, maxLines)] : lines;
    _contentLabel.text = tail.count > 0 ? [tail componentsJoinedByString:@"\n"] : @"（暂无指令，操作控件试试）";
}

- (void)drawRect:(CGRect)rect {
    if ([self isExpanded]) return;
    // collapsed pill: draw "DBG ●" + state
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:13];
    [[UIColor colorWithWhite:0.0 alpha:0.72] setFill];
    [path fill];
    [[UIColor colorWithWhite:1.0 alpha:0.25] setStroke];
    path.lineWidth = 0.7;
    [path stroke];

    BOOL on = [VLuaDebugLog shared].enabled;
    UIColor *dot = on ? [UIColor colorWithRed:0.25 green:0.85 blue:0.45 alpha:1.0] : [UIColor colorWithWhite:0.6 alpha:1.0];
    [dot setFill];
    UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(10, 9, 8, 8)];
    [circle fill];

    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:0.95 alpha:1.0],
    };
    NSString *text = on ? @"DBG ON" : @"DBG";
    [text drawInRect:CGRectMake(24, 4, self.bounds.size.width - 28, 18) withAttributes:attrs];
}

- (void)toggleTapped {
    BOOL newValue = ![VLuaDebugLog shared].enabled;
    _collapsedByUser = NO;
    [VLuaDebugLog shared].enabled = newValue;
    [self applyLayout];
}

- (void)pillTapped:(UITapGestureRecognizer *)gr {
    if ([self isExpanded]) return;
    CGPoint p = [gr locationInView:self];
    if (!CGRectContainsPoint(self.bounds, p)) return;
    [VLuaDebugLog shared].enabled = YES;
    _collapsedByUser = NO;
    [self applyLayout];
    [self setNeedsDisplay];
}

- (void)clearTapped {
    [[VLuaDebugLog shared] clear];
    [self refresh];
}

- (void)collapseTapped {
    _collapsedByUser = YES;
    [self applyLayout];
    [self setNeedsDisplay];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return NO;
}

- (void)handlePan:(UIPanGestureRecognizer *)gr {
    UIView *sv = self.superview;
    if (!sv) return;
    CGPoint t = [gr translationInView:sv];
    CGRect f = self.frame;
    f.origin.x += t.x;
    f.origin.y += t.y;
    // keep inside superview
    f.origin.x = MAX(0, MIN(f.origin.x, sv.bounds.size.width - f.size.width));
    f.origin.y = MAX(0, MIN(f.origin.y, sv.bounds.size.height - f.size.height));
    self.frame = f;
    [gr setTranslation:CGPointZero inView:sv];
}

@end

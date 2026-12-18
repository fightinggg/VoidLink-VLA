//
//  VLuaDebug.m
//  VoidLink VLA debug layer
//

#import "VLuaDebug.h"
#include <Limelight.h>
#include <string.h>
#include <stdio.h>

NSNotificationName const VLuaDebugLogDidChangeNotification = @"VLuaDebugLogDidChangeNotification";

#define VLuaDebugMaxLines 200

static const char *VLuaDebugKeyName(short keyCode);

@interface VLuaDebugLog ()
- (void)logKeyboardKeyCode:(short)keyCode action:(char)action modifiers:(char)modifiers;
- (void)logMouseButton:(int)button action:(char)action;
- (void)logMouseMoveX:(short)dx y:(short)dy;
@end

@implementation VLuaDebugLog {
    BOOL _enabled;
    NSMutableArray<NSString *> *_lines;
    short _accMoveX;
    short _accMoveY;
    BOOL _flushScheduled;
    NSDateFormatter *_timeFormatter;
}

+ (VLuaDebugLog *)shared {
    static VLuaDebugLog *shared = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [[VLuaDebugLog alloc] init];
    });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _lines = [NSMutableArray array];
        _timeFormatter = [[NSDateFormatter alloc] init];
        _timeFormatter.dateFormat = @"HH:mm:ss";
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        if ([ud objectForKey:@"vla.debug.enabled"] == nil) {
            _enabled = NO;
        } else {
            _enabled = [ud boolForKey:@"vla.debug.enabled"];
        }
    }
    return self;
}

- (void)setEnabled:(BOOL)enabled {
    @synchronized (self) {
        _enabled = enabled;
    }
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"vla.debug.enabled"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:VLuaDebugLogDidChangeNotification object:nil];
    });
}

- (BOOL)enabled {
    @synchronized (self) {
        return _enabled;
    }
}

- (NSArray<NSString *> *)recentLines {
    @synchronized (self) {
        return [_lines copy];
    }
}

- (NSString *)timestamp {
    return [_timeFormatter stringFromDate:[NSDate date]];
}

- (void)logLine:(NSString *)line {
    if (line.length == 0) return;
    if (!self.enabled) return;
    NSString *stamped = [NSString stringWithFormat:@"%@ %@", [self timestamp], line];
    @synchronized (self) {
        [_lines addObject:stamped];
        if (_lines.count > VLuaDebugMaxLines) {
            [_lines removeObjectsInRange:NSMakeRange(0, _lines.count - VLuaDebugMaxLines)];
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:VLuaDebugLogDidChangeNotification object:nil];
    });
}

- (void)clear {
    @synchronized (self) {
        [_lines removeAllObjects];
        _accMoveX = 0;
        _accMoveY = 0;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:VLuaDebugLogDidChangeNotification object:nil];
    });
}

// MARK: - Helpers used by the C wrappers (all take the lock internally)

- (void)logKeyboardKeyCode:(short)keyCode action:(char)action modifiers:(char)modifiers {
    if (!self.enabled) return;
    if (keyCode == 0xFF) return; // legacy placeholder key; never show as NULL garbage
    const char *keyName = VLuaDebugKeyName(keyCode);
    const char *actName = (action == KEY_ACTION_DOWN) ? "▼DOWN" : ((action == KEY_ACTION_UP) ? "▲UP" : "?");
    char modBuf[64];
    modBuf[0] = '\0';
    if (modifiers & MODIFIER_SHIFT) strlcat(modBuf, "+SHIFT", sizeof(modBuf));
    if (modifiers & MODIFIER_CTRL) strlcat(modBuf, "+CTRL", sizeof(modBuf));
    if (modifiers & MODIFIER_ALT) strlcat(modBuf, "+ALT", sizeof(modBuf));
    if (modifiers & MODIFIER_META) strlcat(modBuf, "+META", sizeof(modBuf));
    NSString *line = [NSString stringWithFormat:@"KEY %-5s %-6s %s", actName, keyName, modBuf];
    [self logLine:line];
}

- (void)logMouseButton:(int)button action:(char)action {
    if (!self.enabled) return;
    const char *btnName = "?";
    switch (button) {
        case BUTTON_LEFT: btnName = "LEFT"; break;
        case BUTTON_MIDDLE: btnName = "MIDDLE"; break;
        case BUTTON_RIGHT: btnName = "RIGHT"; break;
        case BUTTON_X1: btnName = "X1"; break;
        case BUTTON_X2: btnName = "X2"; break;
        default: break;
    }
    const char *actName = (action == BUTTON_ACTION_PRESS) ? "▼PRESS" : ((action == BUTTON_ACTION_RELEASE) ? "▲RELEASE" : "?");
    NSString *line = [NSString stringWithFormat:@"MOUSE %-8s %-6s (%d)", actName, btnName, button];
    [self logLine:line];
}

- (void)logMouseMoveX:(short)dx y:(short)dy {
    if (!self.enabled) return;
    BOOL schedule = NO;
    @synchronized (self) {
        _accMoveX += dx;
        _accMoveY += dy;
        if (!_flushScheduled) {
            _flushScheduled = YES;
            schedule = YES;
        }
    }
    if (schedule) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf flushMouseMove];
        });
    }
}

- (void)flushMouseMove {
    short x = 0;
    short y = 0;
    @synchronized (self) {
        x = _accMoveX;
        y = _accMoveY;
        _accMoveX = 0;
        _accMoveY = 0;
        _flushScheduled = NO;
    }
    if (!self.enabled || (x == 0 && y == 0)) return;
    NSString *line = [NSString stringWithFormat:@"MOVE  Δx=%+5d Δy=%+5d", x, y];
    [self logLine:line];
}

@end

void VLuaDebugAppendLog(const char *message) {
    if (!message) return;
    NSString *line = [NSString stringWithFormat:@"VLA  %s", message];
    [[VLuaDebugLog shared] logLine:line];
}

// MARK: - C wrappers

static const char *VLuaDebugKeyName(short keyCode) {
    static char buf[16];
    if (keyCode >= 'A' && keyCode <= 'Z') {
        buf[0] = (char)keyCode; buf[1] = '\0';
        return buf;
    }
    if (keyCode >= '0' && keyCode <= '9') {
        buf[0] = (char)keyCode; buf[1] = '\0';
        return buf;
    }
    if (keyCode >= 0x70 && keyCode <= 0x7B) { // F1..F12
        snprintf(buf, sizeof(buf), "F%d", keyCode - 0x70 + 1);
        return buf;
    }
    if (keyCode >= 0x60 && keyCode <= 0x69) { // numpad 0..9
        snprintf(buf, sizeof(buf), "NUM%d", keyCode - 0x60);
        return buf;
    }
    switch (keyCode) {
        case 0x1B: return "ESC";
        case 0x20: return "SPACE";
        case 0x0D: return "ENTER";
        case 0x09: return "TAB";
        case 0x08: return "BKSP";
        case 0x2E: return "DEL";
        case 0x2D: return "INS";
        case 0x24: return "HOME";
        case 0x23: return "END";
        case 0x21: return "PGUP";
        case 0x22: return "PGDN";
        case 0x26: return "UP";
        case 0x28: return "DOWN";
        case 0x25: return "LEFT";
        case 0x27: return "RIGHT";
        case 0x10: return "SHIFT";
        case 0xA0: return "LSHIFT";
        case 0xA1: return "RSHIFT";
        case 0x11: return "CTRL";
        case 0xA2: return "LCTRL";
        case 0xA3: return "RCTRL";
        case 0x12: return "ALT";
        case 0xA4: return "LALT";
        case 0xA5: return "RALT";
        case 0x5B: return "LWIN";
        case 0x5C: return "RWIN";
        case 0x14: return "CAPS";
        case 0x90: return "NUMLK";
        case 0x91: return "SCRLK";
        case 0x13: return "PAUSE";
        case 0x2C: return "PRTSC";
        case 0xBA: return ";";
        case 0xBB: return "=";
        case 0xBC: return ",";
        case 0xBD: return "-";
        case 0xBE: return ".";
        case 0xBF: return "/";
        case 0xC0: return "`";
        case 0xDB: return "[";
        case 0xDC: return "\\";
        case 0xDD: return "]";
        case 0xDE: return "'";
        case 0x6A: return "NUM*";
        case 0x6B: return "NUM+";
        case 0x6D: return "NUM-";
        case 0x6E: return "NUM.";
        case 0x6F: return "NUM/";
        case 0xFF: return "NULL";
        default: break;
    }
    snprintf(buf, sizeof(buf), "0x%02X", (unsigned short)keyCode);
    return buf;
}

int VLuaDebugSendKeyboardEvent(short keyCode, char keyAction, char modifiers) {
    VLuaDebugLog *log = [VLuaDebugLog shared];
    if (log.enabled) {
        [log logKeyboardKeyCode:keyCode action:keyAction modifiers:modifiers];
    }
    return LiSendKeyboardEvent(keyCode, keyAction, modifiers);
}

int VLuaDebugSendMouseButtonEvent(char action, int button) {
    VLuaDebugLog *log = [VLuaDebugLog shared];
    if (log.enabled) {
        [log logMouseButton:button action:action];
    }
    return LiSendMouseButtonEvent(action, button);
}

int VLuaDebugSendMouseMoveEvent(short deltaX, short deltaY) {
    VLuaDebugLog *log = [VLuaDebugLog shared];
    if (log.enabled) {
        [log logMouseMoveX:deltaX y:deltaY];
    }
    return LiSendMouseMoveEvent(deltaX, deltaY);
}

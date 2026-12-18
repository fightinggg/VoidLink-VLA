//
//  VLuaDebug.h
//  VoidLink VLA debug layer
//
//  Drop-in wrappers around the three moonlight-common-c input senders used by
//  the app (keyboard events, mouse button events, relative mouse moves).
//  Every call still goes straight to the real LiSend* function; when the debug
//  log is enabled it also records a human readable line for the on-screen HUD.
//

#ifndef VLuaDebug_h
#define VLuaDebug_h

#ifdef __cplusplus
extern "C" {
#endif

int VLuaDebugSendKeyboardEvent(short keyCode, char keyAction, char modifiers);
int VLuaDebugSendMouseButtonEvent(char action, int button);
int VLuaDebugSendMouseMoveEvent(short deltaX, short deltaY);
/// Append an arbitrary VLA log line (script errors, unknown commands) to the debug HUD log.
void VLuaDebugAppendLog(const char *message);

#ifdef __cplusplus
}
#endif

#ifdef __OBJC__
#import <Foundation/Foundation.h>

extern NSNotificationName const VLuaDebugLogDidChangeNotification;

@interface VLuaDebugLog : NSObject

@property (class, nonatomic, readonly) VLuaDebugLog *shared;
/// Persisted in NSUserDefaults (key: vla.debug.enabled).
@property (nonatomic) BOOL enabled;
/// Recent human readable lines, oldest first.
@property (nonatomic, readonly) NSArray<NSString *> *recentLines;

- (void)logLine:(NSString *)line;
- (void)clear;

@end
#endif

#endif /* VLuaDebug_h */

//
//  VLuaDebugHUD.h
//  VoidLink VLA debug layer
//
//  A small floating panel showing the exact input commands that are being sent
//  to the host (keyboard / mouse button / mouse move).  It stays collapsed as a
//  tiny "DBG" pill when the debug log is off; tap the pill to toggle.
//

#import <UIKit/UIKit.h>
#import "VLuaDebug.h"

@interface VLuaDebugHUD : UIView

@property (class, nonatomic, readonly) VLuaDebugHUD *shared;

/// Attach the HUD to a view (re-parents it if already attached elsewhere).
/// Safe to call from any thread.
- (void)attachToView:(UIView *)view;
- (void)detach;
- (void)refresh;

@end

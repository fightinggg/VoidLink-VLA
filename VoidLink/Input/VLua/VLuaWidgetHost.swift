//
//  VLuaWidgetHost.swift
//  VoidLink Lua Widget Runtime (VLA)
//
//  Device side of a Lua widget: sends input to the host PC through the
//  moonlight-common-c functions (same calls CommandManager uses) and drives the
//  widget's visual feedback.
//

import UIKit

final class VLuaWidgetHost: VLuaHost {

    weak var widget: OnScreenWidgetView?
    private var accumX: Double = 0
    private var accumY: Double = 0

    init(widget: OnScreenWidgetView) {
        self.widget = widget
    }

    // MARK: - VLuaHost

    func vluaMove(dx: Double, dy: Double) {
        // keep fractional pixels so slow drags (e.g. dx = 0.4pt) are not lost
        accumX += dx
        accumY += dy
        let ix = Int(accumX.rounded(.towardZero))
        let iy = Int(accumY.rounded(.towardZero))
        guard ix != 0 || iy != 0 else { return }
        accumX -= Double(ix)
        accumY -= Double(iy)
        let cx = Int16(clamping: ix)
        let cy = Int16(clamping: iy)
        VLuaDebugSendMouseMoveEvent(cx, cy)
    }

    func vluaKeyDown(_ command: String) {
        send(command, down: true)
    }

    func vluaKeyUp(_ command: String) {
        send(command, down: false)
    }

    func vluaTap(_ command: String, holdMs: Double) {
        let cmd = command.uppercased()
        let hold = max(0.0, holdMs) / 1000.0
        if let code = CommandManager.keyboardButtonMappings[cmd] {
            VLuaDebugSendKeyboardEvent(code, Int8(KEY_ACTION_DOWN), 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
                VLuaDebugSendKeyboardEvent(code, Int8(KEY_ACTION_UP), 0)
            }
        } else if let mcode = CommandManager.mouseButtonMappings[cmd] {
            VLuaDebugSendMouseButtonEvent(CChar(BUTTON_ACTION_PRESS), mcode)
            DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
                VLuaDebugSendMouseButtonEvent(CChar(BUTTON_ACTION_RELEASE), mcode)
            }
        } else {
            vluaLog("unknown command in tap(): \(command)")
        }
    }

    func vluaVibrate() {
        if Thread.isMainThread {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            DispatchQueue.main.async {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }

    func vluaHighlight(_ highlighted: Bool) {
        widget?.vluaSetHighlight(highlighted)
    }

    func vluaLog(_ message: String) {
        NSLog("[VLA] %@", message)
        message.withCString { VLuaDebugAppendLog($0) }
    }

    // MARK: - Private

    private func send(_ command: String, down: Bool) {
        let cmd = command.uppercased()
        if let code = CommandManager.keyboardButtonMappings[cmd] {
            VLuaDebugSendKeyboardEvent(code, Int8(down ? KEY_ACTION_DOWN : KEY_ACTION_UP), 0)
        } else if let mcode = CommandManager.mouseButtonMappings[cmd] {
            VLuaDebugSendMouseButtonEvent(CChar(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE), mcode)
        } else {
            vluaLog("unknown command: \(command)")
        }
    }
}

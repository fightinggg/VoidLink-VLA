//
//  VLuaVM.swift
//  VoidLink Lua Widget Runtime (VLA)
//
//  Pure Foundation + Lua C API. No UIKit here so the same file can be compiled
//  both into the iOS app (Lua symbols come from the bridging header) and into a
//  Linux SwiftPM test package (`import CLua`).
//
//  A widget's behaviour is a small Lua script with the callbacks below.  The
//  script talks to the device through the host commands.  Everything is driven
//  by the widget view: it calls callDown/callMove/callUp/callCancel and ticks
//  timers (`tick`).
//

import Foundation

#if canImport(CLua)
import CLua
#endif

/// Device side of a Lua widget.  Implemented by `VLuaWidgetHost` in the app
/// (LiSend* + CommandManager) and by a recorder in unit tests.
/// LUA_REGISTRYINDEX == -LUAI_MAXSTACK - 1000 (LUAI_MAXSTACK == 1_000_000);
/// Swift cannot import the macro, so we spell the constant out (only used to
/// compute lua_upvalueindex(i) = LUA_REGISTRYINDEX - i).
private let kLuaRegistryIndex: Int32 = -1_001_000
@inline(__always) private func luaUpvalueIndex(_ i: Int32) -> Int32 { return kLuaRegistryIndex - i }

public protocol VLuaHost: AnyObject {
    func vluaMove(dx: Double, dy: Double)
    func vluaKeyDown(_ command: String)
    func vluaKeyUp(_ command: String)
    func vluaTap(_ command: String, holdMs: Double)
    func vluaVibrate()
    func vluaHighlight(_ highlighted: Bool)
    func vluaLog(_ message: String)
}

public final class VLuaVM {

    // MARK: - Public state

    public let id: String
    public let width: Double
    public let height: Double

    /// Non-nil when the script failed to compile/load.  The widget is then a
    /// harmless no-op (never crashes, never sends anything).
    public private(set) var loadError: String?
    /// Last runtime error raised inside a callback.
    public private(set) var lastError: String?

    public var isLoaded: Bool { return L != nil && loadError == nil }

    // MARK: - Private state

    private var L: OpaquePointer?
    fileprivate weak var host: VLuaHost?

    private struct TimerEntry {
        let id: Int
        let due: Double
    }
    private var timers: [TimerEntry] = []
    private var nextTimerId: Int = 1

    /// Instruction budget for one callback (protects the streaming thread from
    /// runaway `while true do end` in AI generated scripts).
    fileprivate var instructionBudget: Int = 0
    private static let maxInstructionsPerCall = 400_000

    /// Absolute time helper in seconds (monotonic).
    fileprivate static func nowInSeconds() -> Double {
        return ProcessInfo.processInfo.systemUptime
    }

    // MARK: - Init / deinit

    public init(id: String, script: String, width: Double = 0, height: Double = 0, host: VLuaHost?) {
        self.id = id
        self.width = width
        self.height = height
        self.host = host
        self.L = luaL_newstate()
        guard let L = self.L else {
            self.loadError = "luaL_newstate failed"
            return
        }
        openLibraries(L)
        registerAPI(L)
        installHook(L)
        // Raw pointer to this VM in a global so the instruction hook (a plain C
        // function) can reach the instruction budget.  Scripts never need it.
        lua_pushlightuserdata(L, Unmanaged.passUnretained(self).toOpaque())
        lua_setglobal(L, "__VLuaVM")

        // Globals available to every script.
        lua_pushstring(L, id)
        lua_setglobal(L, "WIDGET_ID")
        lua_pushnumber(L, lua_Number(width))
        lua_setglobal(L, "WIDGET_WIDTH")
        lua_pushnumber(L, lua_Number(height))
        lua_setglobal(L, "WIDGET_HEIGHT")

        if let err = runLoad(L, source: VLuaVM.prelude, name: "=prelude") {
            self.loadError = err
            return
        }
        if let err = runLoad(L, source: script, name: "=widget:" + id) {
            self.loadError = err
            return
        }
    }

    deinit {
        if let L = L {
            lua_close(L)
        }
        L = nil
    }

    // MARK: - Public lifecycle

    @discardableResult
    public func callDown() -> Bool { return call("on_down", args: []) }

    @discardableResult
    public func callMove(dx: Double, dy: Double) -> Bool {
        return call("on_move", args: [.number(dx), .number(dy)])
    }

    @discardableResult
    public func callUp() -> Bool { return call("on_up", args: []) }

    @discardableResult
    public func callCancel() -> Bool { return call("on_cancel", args: []) }

    public var hasPendingTimers: Bool { return !timers.isEmpty }

    public func nextTimerDueTime() -> Double? {
        return timers.map { $0.due }.min()
    }

    /// Fire all timers that are due.  Returns the number of timers still
    /// pending after this call (0 = view can stop its ticker).
    @discardableResult
    public func tick(now: Double? = nil) -> Int {
        let t = now ?? VLuaVM.nowInSeconds()
        guard isLoaded, let L = L else { return 0 }
        while let idx = timers.firstIndex(where: { $0.due <= t }) {
            let t = timers.remove(at: idx)
            _ = invokeTimerFunction(L, id: t.id)
        }
        return timers.count
    }

    /// Test helper: schedule a timer function by global name (used by tests to
    /// inspect scheduling without touching Lua internals) – not needed by app.

    // MARK: - Lua setup

    private func openLibraries(_ L: OpaquePointer) {
        // Only the safe, deterministic libraries: no io/os/package/debug.
        luaL_requiref(L, "_G", luaopen_base, 1); lua_settop(L, -2)
        luaL_requiref(L, LUA_STRLIBNAME, luaopen_string, 1); lua_settop(L, -2)
        luaL_requiref(L, LUA_TABLIBNAME, luaopen_table, 1); lua_settop(L, -2)
        luaL_requiref(L, LUA_MATHLIBNAME, luaopen_math, 1); lua_settop(L, -2)
        luaL_requiref(L, LUA_UTF8LIBNAME, luaopen_utf8, 1); lua_settop(L, -2)
        luaL_requiref(L, LUA_COLIBNAME, luaopen_coroutine, 1); lua_settop(L, -2)
        // Hide the dangerous base functions even if present.
        for name in ["dofile", "loadfile", "load"] {
            lua_pushnil(L)
            lua_setglobal(L, name)
        }
    }

    private func registerAPI(_ L: OpaquePointer) {
        pushCFunction(L, "move", vlua_c_move)
        pushCFunction(L, "key_down", vlua_c_key_down)
        pushCFunction(L, "key_up", vlua_c_key_up)
        pushCFunction(L, "tap", vlua_c_tap)
        pushCFunction(L, "highlight", vlua_c_highlight)
        pushCFunction(L, "vibrate", vlua_c_vibrate)
        pushCFunction(L, "after", vlua_c_after)
        pushCFunction(L, "cancel_after", vlua_c_cancel_after)
        pushCFunction(L, "now", vlua_c_now)
        pushCFunction(L, "log", vlua_c_log)
    }

    /// Pushes `Unmanaged<VLuaVM>` as upvalue #1 and the C closure under `name` as a global.
    private func pushCFunction(_ L: OpaquePointer, _ name: String, _ fn: @convention(c) (OpaquePointer?) -> Int32) {
        lua_pushlightuserdata(L, Unmanaged.passUnretained(self).toOpaque())
        lua_pushcclosure(L, fn, 1)
        lua_setglobal(L, name)
    }

    private func installHook(_ L: OpaquePointer) {
        lua_sethook(L, vlua_instruction_hook, LUA_MASKCOUNT, 10_000)
    }

    /// Loads and runs a chunk.  Returns an error message or nil.
    private func runLoad(_ L: OpaquePointer, source: String, name: String) -> String? {
        let status = source.withCString { cstr -> Int32 in
            return luaL_loadbufferx(L, cstr, source.utf8.count, name, nil)
        }
        if status != LUA_OK {
            let msg = swiftString(L, index: -1) ?? "luaL_loadbufferx failed (\(status))"
            lua_settop(L, 0)
            return msg
        }
        let callStatus = lua_pcallk(L, 0, 0, 0, 0, nil)
        if callStatus != LUA_OK {
            let msg = swiftString(L, index: -1) ?? "lua_pcall failed (\(callStatus))"
            lua_settop(L, 0)
            return msg
        }
        lua_settop(L, 0)
        return nil
    }

    // MARK: - Calling into Lua

    private enum LuaArg {
        case number(Double)
        case string(String)
    }

    /// Calls a global function if it is defined.  Returns false on runtime error
    /// (the error is stored in `lastError` and swallowed).
    @discardableResult
    private func call(_ functionName: String, args: [LuaArg]) -> Bool {
        guard isLoaded, let L = L else { return false }
        let base = lua_gettop(L)
        defer { lua_settop(L, base) }
        lua_getglobal(L, functionName)
        if lua_type(L, -1) != LUA_TFUNCTION {
            lua_settop(L, base)
            return true // not defined: silently ignore
        }
        for arg in args {
            switch arg {
            case .number(let v): lua_pushnumber(L, lua_Number(v))
            case .string(let s): lua_pushstring(L, s)
            }
        }
        return protectedCall(L, nargs: Int32(args.count), what: functionName)
    }

    private func protectedCall(_ L: OpaquePointer, nargs: Int32, what: String) -> Bool {
        self.instructionBudget = VLuaVM.maxInstructionsPerCall
        let st = lua_pcallk(L, nargs, 0, 0, 0, nil)
        if st != LUA_OK {
            let msg = swiftString(L, index: -1) ?? "error \(st)"
            self.lastError = "\(what): \(msg)"
            self.host?.vluaLog("[VLua:\(id)] \(what): \(msg)")
            lua_settop(L, lua_gettop(L) - 1)
            return false
        }
        return true
    }

    // MARK: - Helpers

    private func swiftString(_ L: OpaquePointer, index: Int32) -> String? {
        var len: Int = 0
        if let p = lua_tolstring(L, index, &len), let base = p as UnsafePointer<CChar>? {
            return String(bytes: UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self), count: len), encoding: .utf8)
        }
        return nil
    }

    /// Implementation of `after(ms, fn)` -> returns an integer timer id.
    fileprivate func scheduleTimer(_ L: OpaquePointer) -> Int32 {
        let ms = luaL_checknumber(L, 1)
        luaL_checktype(L, 2, LUA_TFUNCTION)
        let id = nextTimerId
        nextTimerId += 1
        timers.append(TimerEntry(id: id, due: VLuaVM.nowInSeconds() + ms / 1000.0))
        // __VLuaTimers[id] = fn
        lua_getglobal(L, "__VLuaTimers")
        lua_pushinteger(L, lua_Integer(id))
        lua_pushvalue(L, 2)
        lua_settable(L, -3)
        lua_settop(L, lua_gettop(L) - 1)
        lua_pushinteger(L, lua_Integer(id))
        return 1
    }

    fileprivate func cancelTimer(_ L: OpaquePointer) -> Int32 {
        let id = Int(luaL_checkinteger(L, 1))
        timers.removeAll { $0.id == id }
        lua_getglobal(L, "__VLuaTimers")
        lua_pushinteger(L, lua_Integer(id))
        lua_pushnil(L)
        lua_settable(L, -3)
        lua_settop(L, lua_gettop(L) - 1)
        return 0
    }

    private func invokeTimerFunction(_ L: OpaquePointer, id: Int) -> Bool {
        let base = lua_gettop(L)
        defer { lua_settop(L, base) }
        lua_getglobal(L, "__VLuaTimers")
        lua_pushinteger(L, lua_Integer(id))
        lua_gettable(L, -2)
        if lua_type(L, -1) != LUA_TFUNCTION {
            lua_settop(L, base)
            return true
        }
        // remove the timer entry now that it fired
        lua_getglobal(L, "__VLuaTimers")
        lua_pushinteger(L, lua_Integer(id))
        lua_pushnil(L)
        lua_settable(L, -3)
        lua_settop(L, lua_gettop(L) - 1)
        // stack: [fn]
        return protectedCall(L, nargs: 0, what: "timer#\(id)")
    }

    // MARK: - Instruction budget

    fileprivate func consumeInstructions(_ count: Int32) {
        self.instructionBudget -= Int(count)
        if self.instructionBudget < 0 {
            // Raising from a hook: lua_error will longjmp back to pcallk.
            // We can't get L in the hook easily from Swift's convention; handled
            // in the hook function below through the global registry instead.
        }
    }

    fileprivate var budgetExceeded: Bool {
        return instructionBudget < 0
    }
}

// MARK: - Lua C closures (no captures allowed => file-private free functions)

private func vlua_vmFromUpvalue(_ L: OpaquePointer?) -> VLuaVM? {
    guard let L = L else { return nil }
    let idx = luaUpvalueIndex(1)
    if let p = lua_touserdata(L, idx) {
        return Unmanaged<VLuaVM>.fromOpaque(p).takeUnretainedValue()
    }
    return nil
}

private func vlua_c_move(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    let dx = luaL_checknumber(L, 1)
    let dy = luaL_checknumber(L, 2)
    vm.host?.vluaMove(dx: dx, dy: dy)
    return 0
}

private func vlua_c_key_down(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    if let s = luaL_checklstring(L, 1, nil) as UnsafePointer<CChar>? {
        vm.host?.vluaKeyDown(String(cString: s))
    }
    return 0
}

private func vlua_c_key_up(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    if let s = luaL_checklstring(L, 1, nil) as UnsafePointer<CChar>? {
        vm.host?.vluaKeyUp(String(cString: s))
    }
    return 0
}

private func vlua_c_tap(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    if let s = luaL_checklstring(L, 1, nil) as UnsafePointer<CChar>? {
        let cmd = String(cString: s)
        let hold = luaL_optnumber(L, 2, 80)
        vm.host?.vluaTap(cmd, holdMs: hold)
    }
    return 0
}

private func vlua_c_highlight(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    let on = lua_toboolean(L, 1) != 0
    vm.host?.vluaHighlight(on)
    return 0
}

private func vlua_c_vibrate(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    vm.host?.vluaVibrate()
    return 0
}

private func vlua_c_after(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    return vm.scheduleTimer(L)
}

private func vlua_c_cancel_after(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    return vm.cancelTimer(L)
}

private func vlua_c_now(_ L: OpaquePointer?) -> Int32 {
    guard let L = L else { return 0 }
    lua_pushnumber(L, lua_Number(ProcessInfo.processInfo.systemUptime))
    return 1
}

private func vlua_c_log(_ L: OpaquePointer?) -> Int32 {
    guard let L = L, let vm = vlua_vmFromUpvalue(L) else { return 0 }
    var parts: [String] = []
    let n = lua_gettop(L)
    for i in 1...max(n, 1) where n > 0 {
        if let s = luaL_tolstring(L, i, nil) {
            parts.append(String(cString: s))
            lua_settop(L, lua_gettop(L) - 1)
        }
    }
    vm.host?.vluaLog("[VLua:\(vm.id)] " + parts.joined(separator: " "))
    return 0
}

private func vlua_instruction_hook(_ L: OpaquePointer?, _ ar: UnsafeMutablePointer<lua_Debug>?) {
    guard let L = L else { return }
    // We keep the current VM in the Lua registry under light key "__VLuaVM".
    lua_getglobal(L, "__VLuaVM")
    if let p = lua_touserdata(L, -1) {
        let vm = Unmanaged<VLuaVM>.fromOpaque(p).takeUnretainedValue()
        lua_settop(L, lua_gettop(L) - 1)
        vm.consumeInstructions(10_000)
        if vm.budgetExceeded {
            lua_pushstring(L, "instruction budget exceeded (possible infinite loop)")
            _ = lua_error(L)
        }
    } else {
        lua_settop(L, lua_gettop(L) - 1)
    }
}

// MARK: - Lua prelude (helpers written in Lua; runs before every widget script)

extension VLuaVM {
    fileprivate static let prelude = """
    __VLuaTimers = {}

    -- press several keys together, release them after `ms`
    function combo(ms, ...)
        local cmds = {...}
        for i = 1, #cmds do key_down(cmds[i]) end
        after(ms or 80, function()
            for i = #cmds, 1, -1 do key_up(cmds[i]) end
        end)
    end

    -- helper: clamp a number
    function clamp(v, lo, hi)
        if v < lo then return lo end
        if v > hi then return hi end
        return v
    end
    """
}
import XCTest
@testable import VLuaCore

/// Records every host request in order so tests can assert the exact
/// "press -> drag -> release" behaviour of a script.
final class RecordingHost: VLuaHost {
    enum Event: Equatable {
        case move(Double, Double)
        case keyDown(String)
        case keyUp(String)
        case tap(String, Double)
        case vibrate
        case highlight(Bool)
        case log(String)
    }

    var events: [Event] = []

    /// Lua numbers are doubles, so `3 * 2.2` arrives as 6.6000000000000005; round to 1e-6 before recording.
    func vluaMove(dx: Double, dy: Double) {
        func r(_ v: Double) -> Double { return (v * 1_000_000).rounded() / 1_000_000 }
        events.append(.move(r(dx), r(dy)))
    }
    func vluaKeyDown(_ command: String) { events.append(.keyDown(command)) }
    func vluaKeyUp(_ command: String) { events.append(.keyUp(command)) }
    func vluaTap(_ command: String, holdMs: Double) { events.append(.tap(command, holdMs)) }
    func vluaVibrate() { events.append(.vibrate) }
    func vluaHighlight(_ highlighted: Bool) { events.append(.highlight(highlighted)) }
    func vluaLog(_ message: String) { events.append(.log(message)) }

    /// Only the gesture-relevant content, ignoring log noise.
    var wire: [Event] {
        return events.filter { ev in
            if case .log = ev { return false }
            return true
        }
    }
}

final class VLuaVMTests: XCTestCase {

    // MARK: helpers

    private func makeVM(_ script: String, id: String = "test") -> (VLuaVM, RecordingHost) {
        let host = RecordingHost()
        let vm = VLuaVM(id: id, script: script, width: 96, height: 96, host: host)
        return (vm, host)
    }

    // MARK: lifecycle / robustness

    func testSyntaxErrorIsReportedAndNoop() {
        let host = RecordingHost()
        let vm = VLuaVM(id: "broken", script: "function on_down(  -- missing end", host: host)
        XCTAssertNotNil(vm.loadError)
        XCTAssertFalse(vm.isLoaded)
        XCTAssertFalse(vm.callDown())
        XCTAssertFalse(vm.callMove(dx: 3, dy: 4))
        XCTAssertFalse(vm.callUp())
        XCTAssertEqual(host.events.count, 0)
    }

    func testMissingCallbacksAreSilentlyIgnored() {
        let (vm, host) = makeVM("local x = 1")
        XCTAssertNil(vm.loadError)
        XCTAssertTrue(vm.callDown())
        XCTAssertTrue(vm.callMove(dx: 1, dy: 1))
        XCTAssertTrue(vm.callUp())
        XCTAssertEqual(host.events.count, 0)
        XCTAssertNil(vm.lastError)
    }

    func testRuntimeErrorDoesNotCrashAndIsRecorded() {
        let (vm, host) = makeVM("function on_down() error('boom') end")
        XCTAssertFalse(vm.callDown())
        XCTAssertNotNil(vm.lastError)
        XCTAssertTrue(host.events.contains { if case .log = $0 { return true } else { return false } })
    }

    func testInfiniteLoopIsStoppedByInstructionBudget() {
        let (vm, _) = makeVM("function on_down() while true do end end")
        // Must return (with error) instead of hanging.
        XCTAssertFalse(vm.callDown())
        XCTAssertNotNil(vm.lastError)
        // The VM must remain usable afterwards.
        let (vm2, host2) = makeVM("function on_up() tap('M_RIGHT') end")
        _ = vm2.callUp()
        XCTAssertEqual(host2.wire, [.tap("M_RIGHT", 80)])
    }

    // MARK: the Yasuo Q wheel script

    /// 按下只高亮、不发送任何按键；拖动只移动光标；松手才点一下右键（亚索 Q = WASD Ability1 = MB2）。
    func testYasuoQWheelPressDragRelease() {
        let script = """
        local SENS = 2.2
        function on_down()
            highlight(true)
        end
        function on_move(dx, dy)
            move(dx * SENS, dy * SENS)
        end
        function on_up()
            highlight(false)
            tap("M_RIGHT", 80)
        end
        """
        let (vm, host) = makeVM(script, id: "yasuo_q_wheel")
        XCTAssertNil(vm.loadError, "\(vm.loadError ?? "")")

        // 1) finger down: NOTHING is sent to the PC (no key yet)
        _ = vm.callDown()
        XCTAssertEqual(host.wire, [.highlight(true)], "按下阶段不应该发送任何按键")

        // 2) drag: only relative mouse moves
        _ = vm.callMove(dx: 3, dy: -2)
        _ = vm.callMove(dx: 10, dy: 5)
        XCTAssertEqual(host.wire, [
            .highlight(true),
            .move(6.6, -4.4),
            .move(22.0, 11.0)
        ])

        // 3) finger up: now (and only now) tap right mouse button => 斩钢闪 in LoL WASD mode
        _ = vm.callUp()
        XCTAssertEqual(host.wire.last, .tap("M_RIGHT", 80))
        XCTAssertEqual(host.wire.filter { if case .tap = $0 { return true } else { return false } }.count, 1)
        XCTAssertEqual(host.wire.filter { if case .keyDown = $0 { return true } else { return false } }.count, 0,
                       "松手之前不允许出现任何 key_down")
    }

    /// 平A（左键）轮盘：同样的“按下只移光标、松手点击左键”。
    func testAutoAttackWheel() {
        let script = """
        function on_down() highlight(true) end
        function on_move(dx, dy) move(dx, dy) end
        function on_up() highlight(false) tap("M_LEFT") end
        """
        let (vm, host) = makeVM(script, id: "aa_wheel")
        _ = vm.callDown()
        XCTAssertEqual(host.wire, [.highlight(true)])
        _ = vm.callMove(dx: 1, dy: 2)
        XCTAssertEqual(host.wire.last, .move(1, 2))
        _ = vm.callUp()
        XCTAssertEqual(host.wire.last, .tap("M_LEFT", 80)) // default hold 80ms
    }

    // MARK: generic API

    func testKeyDownKeyUpTapExplicitHold() {
        let script = """
        function on_down()
            key_down("SHIFT")
            key_down("E")
        end
        function on_up()
            key_up("E")
            key_up("SHIFT")
            tap("R", 120)
        end
        """
        let (vm, host) = makeVM(script)
        _ = vm.callDown()
        _ = vm.callUp()
        XCTAssertEqual(host.wire, [.keyDown("SHIFT"), .keyDown("E"), .keyUp("E"), .keyUp("SHIFT"), .tap("R", 120)])
    }

    func testComboHelperPressesTogetherAndReleasesReverse() {
        let script = """
        function on_down()
            combo(50, "SHIFT", "R")
        end
        """
        let (vm, host) = makeVM(script)
        _ = vm.callDown()
        XCTAssertEqual(host.wire, [.keyDown("SHIFT"), .keyDown("R")])
        XCTAssertTrue(vm.hasPendingTimers)

        _ = vm.tick(now: ProcessInfo.processInfo.systemUptime + 0.060)
        XCTAssertEqual(host.wire, [.keyDown("SHIFT"), .keyDown("R"), .keyUp("R"), .keyUp("SHIFT")])
        XCTAssertFalse(vm.hasPendingTimers)
    }

    func testAfterCancelAndMultipleTimers() {
        let script = """
        local id2
        function on_down()
            after(100, function() tap("A") end)
            id2 = after(50, function() tap("B") end)
            after(200, function() tap("C") end)
        end
        function on_up()
            cancel_after(id2)
        end
        """
        let (vm, host) = makeVM(script)
        let t0 = ProcessInfo.processInfo.systemUptime
        _ = vm.callDown()
        XCTAssertEqual(vm.nextTimerDueTime() != nil, true)
        _ = vm.callUp() // cancels the 50ms timer

        _ = vm.tick(now: t0 + 0.120)
        XCTAssertEqual(host.wire, [.tap("A", 80)])
        _ = vm.tick(now: t0 + 0.260)
        XCTAssertEqual(host.wire, [.tap("A", 80), .tap("C", 80)])
    }

    func testVibrateAndLogAndNow() {
        let script = """
        function on_down()
            vibrate()
            log("hello", 42, WIDGET_ID, WIDGET_WIDTH, WIDGET_HEIGHT)
            log(now() > 0)
        end
        """
        let (vm, host) = makeVM(script, id: "w1")
        _ = vm.callDown()
        XCTAssertTrue(host.events.contains(.vibrate))
        let logs = host.events.compactMap { ev -> String? in
            if case .log(let s) = ev { return s } else { return nil }
        }
        XCTAssertEqual(logs.count, 2)
        XCTAssertTrue(logs[0].contains("hello 42 w1 96.0 96.0"), logs[0])
        XCTAssertTrue(logs[1].contains("true"), logs[1])
    }

    func testScriptsAreIsolatedPerWidget() {
        let (vm1, host1) = makeVM("counter = 0; function on_down() counter = counter + 1; if counter == 2 then tap('M_LEFT') end end", id: "a")
        let (vm2, host2) = makeVM("counter = 0; function on_down() counter = counter + 1; if counter == 2 then tap('M_LEFT') end end", id: "b")
        _ = vm1.callDown(); _ = vm1.callDown()
        _ = vm2.callDown()
        XCTAssertEqual(host1.wire, [.tap("M_LEFT", 80)])
        XCTAssertEqual(host2.wire, [])
    }

    func testSafeLibrariesOnly() {
        // os / io / load / dofile must be unreachable from AI generated scripts.
        let script = """
        function on_down()
            if os ~= nil then error('os leaked') end
            if io ~= nil then error('io leaked') end
            if load ~= nil then error('load leaked') end
            if dofile ~= nil then error('dofile leaked') end
            if loadfile ~= nil then error('loadfile leaked') end
        end
        """
        let (vm, _) = makeVM(script)
        XCTAssertTrue(vm.callDown())
        XCTAssertNil(vm.lastError)
    }

    func testCancelCallback() {
        let (vm, host) = makeVM("function on_cancel() key_up('M_RIGHT') end")
        _ = vm.callCancel()
        XCTAssertEqual(host.wire, [.keyUp("M_RIGHT")])
    }

    func testDefaultTapHoldIs80() {
        let (vm, host) = makeVM("function on_down() tap('Q') end")
        _ = vm.callDown()
        XCTAssertEqual(host.wire, [.tap("Q", 80)])
    }
}
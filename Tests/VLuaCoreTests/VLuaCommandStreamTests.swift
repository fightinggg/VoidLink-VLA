import XCTest
@testable import VLuaCore

/// Full-stack (touch tracker -> Lua VM -> host command stream) tests using the
/// REAL Yasuo widget scripts shipped in tools/vla/scripts.  Failures print the
/// exact debug-HUD style command stream so they can be compared against what
/// the on-device DBG panel shows.
final class VLuaCommandStreamTests: XCTestCase {

    private final class DummyTouch {}
    private let touchA = DummyTouch()
    private let touchB = DummyTouch()

    // MARK: helpers

    private func repoRoot() -> URL {
        // .../VoidLink-VLA/Tests/VLuaCoreTests/VLuaCommandStreamTests.swift
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func loadScript(_ filename: String) throws -> String {
        let url = repoRoot().appendingPathComponent("tools/vla/scripts/\(filename)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func makeVM(scriptFile: String) throws -> (VLuaVM, RecordingHost) {
        let script = try loadScript(scriptFile)
        let host = RecordingHost()
        let vm = VLuaVM(id: scriptFile, script: script, width: 96, height: 96, host: host)
        XCTAssertNil(vm.loadError, "\(scriptFile) load error: \(vm.loadError ?? "")")
        return (vm, host)
    }

    /// Formats host events exactly like the on-device DBG HUD / mock debug log.
    private func debugStream(_ events: [RecordingHost.Event]) -> [String] {
        var lines: [String] = []
        for ev in events {
            switch ev {
            case .highlight(let on):
                lines.append(on ? "HIGHLIGHT ON" : "HIGHLIGHT OFF")
            case .move(let dx, let dy):
                lines.append(String(format: "MOVE   Δx=%+d Δy=%+d", Int(dx.rounded()), Int(dy.rounded())))
            case .tap(let cmd, let ms):
                if cmd.hasPrefix("M_") {
                    let button = String(cmd.dropFirst(2))
                    lines.append("MOUSE  ▼PRESS \(button)")
                    lines.append("MOUSE  ▲RELEASE \(button) (+\(Int(ms))ms)")
                } else {
                    lines.append("KEY    ▼DOWN \(cmd)")
                    lines.append("KEY    ▲UP \(cmd) (+\(Int(ms))ms)")
                }
            case .keyDown(let cmd):
                lines.append("KEY    ▼DOWN \(cmd)")
            case .keyUp(let cmd):
                lines.append("KEY    ▲UP \(cmd)")
            case .vibrate:
                lines.append("VIBRATE")
            case .log(let msg):
                lines.append("LOG    \(msg)")
            }
        }
        return lines
    }

    private func runTouchSequence(_ scriptFile: String,
                                  moves: [(Double, Double)] = []) throws -> (VLuaVM, RecordingHost, VLuaGestureTracker) {
        let (vm, host) = try makeVM(scriptFile: scriptFile)
        let tracker = VLuaGestureTracker()
        let id = ObjectIdentifier(touchA)
        var px = 100.0, py = 200.0
        XCTAssertTrue(tracker.began(id, x: px, y: py))
        XCTAssertTrue(vm.callDown(), vm.lastError ?? "")
        for (dx, dy) in moves {
            px += dx; py += dy
            if let delta = tracker.moved(id, x: px, y: py) {
                XCTAssertTrue(vm.callMove(dx: delta.dx, dy: delta.dy))
            }
        }
        XCTAssertTrue(tracker.ended(id))
        XCTAssertTrue(vm.callUp(), vm.lastError ?? "")
        return (vm, host, tracker)
    }

    // MARK: actual Yasuo scripts — exact command stream

    func testYasuoQDebugCommandStream() throws {
        let (vm, host) = try makeVM(scriptFile: "yasuo_q.lua")
        let tracker = VLuaGestureTracker()
        let id = ObjectIdentifier(touchA)

        // finger down: highlight only, NO command sent yet
        XCTAssertTrue(tracker.began(id, x: 100, y: 200))
        XCTAssertTrue(vm.callDown())
        XCTAssertEqual(host.wire, [.highlight(true)])

        // drag right 10, up 5 -> SENS 4.0 -> move (+40, -20)
        if let delta = tracker.moved(id, x: 110, y: 195) {
            XCTAssertTrue(vm.callMove(dx: delta.dx, dy: delta.dy))
        } else { XCTFail("move not tracked") }
        XCTAssertEqual(host.wire, [.highlight(true), .move(40, -20)])

        // duplicate move with no movement -> no extra command
        XCTAssertNil(tracker.moved(id, x: 110, y: 195))

        // release: highlight off then short right click (WASD Ability 1)
        XCTAssertTrue(tracker.ended(id))
        XCTAssertTrue(vm.callUp())
        XCTAssertEqual(host.wire, [
            .highlight(true),
            .move(40, -20),
            .highlight(false),
            .tap("M_RIGHT", 70)
        ])
        // No right click may appear before release
        let tapIndices = host.wire.enumerated().compactMap { $0.element == .tap("M_RIGHT", 70) ? $0.offset : nil }
        XCTAssertEqual(tapIndices, [3])
        print("=== Q DEBUG STREAM ===")
        debugStream(host.wire).forEach { print($0) }
    }

    func testYasuoADebugCommandStream() throws {
        let (_, host, _) = try runTouchSequence("yasuo_a.lua", moves: [(5, -2)])
        XCTAssertEqual(host.wire, [
            .highlight(true),
            .move(20, -8),
            .highlight(false),
            .tap("M_LEFT", 70)
        ])
        XCTAssertEqual(debugStream(host.wire), [
            "HIGHLIGHT ON",
            "MOVE   Δx=+20 Δy=-8",
            "HIGHLIGHT OFF",
            "MOUSE  ▼PRESS LEFT",
            "MOUSE  ▲RELEASE LEFT (+70ms)"
        ])
        print("=== A DEBUG STREAM ===")
        debugStream(host.wire).forEach { print($0) }
    }

    func testActualYasuoEScriptsDebugStreams() throws {
        let expectations: [(String, [(Double, Double)], [RecordingHost.Event], [String])] = [
            ("yasuo_e.lua", [(10, 5)], [
                .highlight(true), .move(40, 20), .highlight(false), .tap("E", 60)
            ], [
                "HIGHLIGHT ON", "MOVE   Δx=+40 Δy=+20", "HIGHLIGHT OFF",
                "KEY    ▼DOWN E", "KEY    ▲UP E (+60ms)"
            ]),
            ("yasuo_r.lua", [], [
                .highlight(true), .highlight(false), .tap("R", 60)
            ], [
                "HIGHLIGHT ON", "HIGHLIGHT OFF",
                "KEY    ▼DOWN R", "KEY    ▲UP R (+60ms)"
            ]),
            ("yasuo_flash.lua", [(1, 1)], [
                .highlight(true), .move(4, 4), .highlight(false), .tap("Q", 60)
            ], [
                "HIGHLIGHT ON", "MOVE   Δx=+4 Δy=+4", "HIGHLIGHT OFF",
                "KEY    ▼DOWN Q", "KEY    ▲UP Q (+60ms)"
            ]),
            ("yasuo_ignite.lua", [], [
                .highlight(true), .highlight(false), .tap("F", 60)
            ], [
                "HIGHLIGHT ON", "HIGHLIGHT OFF",
                "KEY    ▼DOWN F", "KEY    ▲UP F (+60ms)"
            ])
        ]
        for (file, moves, expectedEvents, expectedLines) in expectations {
            let (_, host, _) = try runTouchSequence(file, moves: moves)
            XCTAssertEqual(host.wire, expectedEvents, "\(file) event mismatch")
            XCTAssertEqual(debugStream(host.wire), expectedLines, "\(file) debug stream mismatch")
            print("=== \(file) DEBUG STREAM ===")
            debugStream(host.wire).forEach { print($0) }
        }
    }

    func testEscFiresOnPressDebugStream() throws {
        let (vm, host) = try makeVM(scriptFile: "esc.lua")
        let tracker = VLuaGestureTracker()
        let id = ObjectIdentifier(touchA)
        XCTAssertTrue(tracker.began(id, x: 10, y: 10))
        XCTAssertTrue(vm.callDown())
        XCTAssertEqual(debugStream(host.wire), [
            "HIGHLIGHT ON", "KEY    ▼DOWN ESC", "KEY    ▲UP ESC (+60ms)"
        ])
        XCTAssertTrue(tracker.ended(id))
        XCTAssertTrue(vm.callUp())
        XCTAssertEqual(host.wire, [.highlight(true), .tap("ESC", 60), .highlight(false)])
    }

    // MARK: gesture tracker contract / V2 regression

    func testV2RegressionEndWithoutBeginNeverFiresUp() throws {
        // In V2 touchesBegan was not routed to Lua, so the tracker stayed empty
        // and touchesEnded could not reach on_up() -> Q wheel was completely dead.
        let (vm, host) = try makeVM(scriptFile: "yasuo_q.lua")
        let tracker = VLuaGestureTracker()
        let id = ObjectIdentifier(touchA)
        XCTAssertTrue(tracker.isEmpty)
        XCTAssertFalse(tracker.ended(id), "ended() must not report last-touch without began()")
        // The actual view now calls vluaTouchesBegan in touchesBegan; verify that wiring in source.
        let source = try String(contentsOf: repoRoot().appendingPathComponent("VoidLink/Input/OnScreenWidgetView.swift"), encoding: .utf8)
        let marker = """
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
                if vluaVM != nil && !OnScreenWidgetView.editMode {
                    vluaTouchesBegan(touches)
                    return
                }
        """
        XCTAssertTrue(source.contains(marker), "touchesBegan must route to Lua before legacy handling")
        _ = vm
        XCTAssertTrue(host.wire.isEmpty)
    }

    func testMultiTouchOnlyEndsWhenLastFingerLifts() throws {
        let (vm, host) = try makeVM(scriptFile: "yasuo_q.lua")
        let tracker = VLuaGestureTracker()
        let a = ObjectIdentifier(touchA)
        let b = ObjectIdentifier(touchB)

        XCTAssertTrue(tracker.began(a, x: 100, y: 100))
        _ = vm.callDown()
        XCTAssertFalse(tracker.began(b, x: 100, y: 100), "second finger must not fire on_down again")
        XCTAssertEqual(tracker.count, 2)

        // Both fingers move; their deltas are summed by the view before callMove.
        let da = tracker.moved(a, x: 110, y: 100)!
        let db = tracker.moved(b, x: 100, y: 105)!
        _ = vm.callMove(dx: da.dx + db.dx, dy: da.dy + db.dy) // (+10, +5) -> (+40, +20)

        XCTAssertFalse(tracker.ended(a), "first finger up must not fire on_up")
        XCTAssertEqual(host.wire, [.highlight(true), .move(40, 20)])
        XCTAssertTrue(tracker.ended(b), "last finger up fires on_up")
        _ = vm.callUp()
        XCTAssertEqual(host.wire, [
            .highlight(true), .move(40, 20), .highlight(false), .tap("M_RIGHT", 70)
        ])
    }

    func testCancelFiresCancelNotUp() throws {
        let (vm, host) = try makeVM(scriptFile: "yasuo_q.lua")
        let tracker = VLuaGestureTracker()
        let a = ObjectIdentifier(touchA)
        XCTAssertTrue(tracker.began(a, x: 10, y: 10))
        _ = vm.callDown()
        XCTAssertTrue(tracker.cancelled(a))
        _ = vm.callCancel()
        XCTAssertEqual(host.wire, [.highlight(true), .highlight(false)])
        XCTAssertFalse(host.wire.contains(.tap("M_RIGHT", 70)))
    }

    func testLayoutJSONReferencesAllScriptFiles() throws {
        let url = repoRoot().appendingPathComponent("tools/vla/layout_yasuo.json")
        let data = try Data(contentsOf: url)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let widgets = json["widgets"] as! [[String: Any]]
        let scripts = widgets.compactMap { $0["script"] as? String }
        XCTAssertEqual(Set(scripts), Set([
            "yasuo_q.lua", "yasuo_a.lua", "yasuo_e.lua", "yasuo_r.lua",
            "yasuo_flash.lua", "yasuo_ignite.lua", "esc.lua"
        ]))
    }
}

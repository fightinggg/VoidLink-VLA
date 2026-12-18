import Foundation
import XCTest
@testable import VLuaCore

/// Guards the parts that cannot run UIKit on Linux:
///  - every OnScreenWidgetView touch phase is wired to the Lua router,
///  - the bundled profile templates contain the Yasuo layout + real scripts,
///  - onboarding/tips stay disabled in the VLA build.
final class VLAIntegrationContractTests: XCTestCase {

    private func repoRoot() -> URL {
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    // MARK: - Keyed archive helpers (binary plist + NSKeyedArchiver)

    private func uidIndex(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if value is String || value is Data || value is NSNumber { return nil }
        for child in Mirror(reflecting: value).children where child.label == "value" {
            if let n = child.value as? NSNumber { return n.intValue }
            if let i = child.value as? Int { return i }
        }
        return nil
    }

    private func stringDict(_ value: Any?) -> [String: Any]? {
        guard let d = value as? [AnyHashable: Any] else { return nil }
        var out: [String: Any] = [:]
        for (k, v) in d {
            if let key = k as? String { out[key] = v }
        }
        return out
    }

    private func parseArchive(_ data: Data) throws -> (objects: [Any], root: [String: Any]) {
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let top = try XCTUnwrap(stringDict(plist), "archive root must be a dictionary")
        let objects = try XCTUnwrap(top["$objects"] as? [Any])
        let topDict = try XCTUnwrap(stringDict(top["$top"]))
        let rootIndex = try XCTUnwrap(uidIndex(topDict["root"]))
        let root = try XCTUnwrap(stringDict(objects[rootIndex]))
        return (objects, root)
    }

    private func resolve(_ value: Any?, objects: [Any]) -> Any? {
        if let idx = uidIndex(value), idx >= 0, idx < objects.count {
            return objects[idx]
        }
        return value
    }

    private func intValue(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if let n = value as? NSNumber { return n.intValue }
        if let i = value as? Int { return i }
        return nil
    }

    private func dataOfState(_ value: Any?, objects: [Any]) throws -> Data {
        let resolved = try XCTUnwrap(resolve(value, objects: objects))
        if let data = resolved as? Data { return data }
        let dict = try XCTUnwrap(stringDict(resolved), "state should be Data or NSMutableData")
        return try XCTUnwrap(dict["NS.data"] as? Data)
    }

    // MARK: - Touch routing contract (all four UIKit entry points)

    func testAllFourTouchPhasesRouteToLuaBeforeLegacyHandling() throws {
        let source = try source("VoidLink/Input/OnScreenWidgetView.swift")
        let expected: [(String, String)] = [
            ("touchesBegan", "vluaTouchesBegan"),
            ("touchesMoved", "vluaTouchesMoved"),
            ("touchesEnded", "vluaTouchesEnded"),
            ("touchesCancelled", "vluaTouchesCancelled"),
        ]
        for (method, helper) in expected {
            let marker = "override func \(method)(_ touches: Set<UITouch>, with event: UIEvent?) {"
            let range = try XCTUnwrap(source.range(of: marker), "missing \(method)")
            let head = String(source[range.lowerBound...].prefix(260))
            XCTAssertTrue(head.contains("if vluaVM != nil && !OnScreenWidgetView.editMode"),
                          "\(method) must skip Lua routing in edit mode")
            XCTAssertTrue(head.contains("\(helper)(touches)"),
                          "\(method) must call \(helper)(touches)")
            let helperMarker = "private func \(helper)(_ touches: Set<UITouch>) {"
            XCTAssertNotNil(source.range(of: helperMarker), "missing \(helper) implementation")
        }
        // The gesture tracker keeps its own private dictionary, so a reload or
        // edit-mode switch must be able to reset it without touching UIView state.
        XCTAssertTrue(source.contains("private let vluaGestureTracker = VLuaGestureTracker()"))
    }

    // MARK: - Bundled default template contains the Yasuo layout

    func testBothBundledTemplatesEmbedYasuoLayoutWithRealScripts() throws {
        let scripts: [String: String] = [
            "Q": "yasuo_q.lua",
            "A": "yasuo_a.lua",
            "E": "yasuo_e.lua",
            "R": "yasuo_r.lua",
            "闪": "yasuo_flash.lua",
            "燃": "yasuo_ignite.lua",
            "Esc": "esc.lua",
        ]
        for templateName in ["widgetTemplatesIPhone.bin", "widgetTemplates.bin"] {
            let url = repoRoot().appendingPathComponent("VoidLink/PresetConfigs/\(templateName)")
            let raw = try Data(contentsOf: url)
            XCTAssertEqual(String(data: raw.prefix(8), encoding: .ascii), "bplist00",
                           "\(templateName) should be an uncompressed bplist accepted by ProfileFileContainer")

            let outer = try parseArchive(raw)
            let profileRefs = try XCTUnwrap(outer.root["NS.objects"] as? [Any])
            let firstProfileRaw = try XCTUnwrap(resolve(profileRefs.first, objects: outer.objects))
            let profileData: Data
            if let d = firstProfileRaw as? Data {
                profileData = d
            } else {
                let dict = try XCTUnwrap(stringDict(firstProfileRaw))
                profileData = try XCTUnwrap(dict["NS.data"] as? Data)
            }
            let profile = try parseArchive(profileData)
            XCTAssertEqual(resolve(profile.root["name"], objects: profile.objects) as? String, "Default",
                           "\(templateName) first profile must be Default")

            let statesArray = try XCTUnwrap(asStringDictLike(resolve(profile.root["buttonStates"], objects: profile.objects)))
            let stateRefs = try XCTUnwrap(statesArray["NS.objects"] as? [Any])
            XCTAssertEqual(stateRefs.count, 9, "\(templateName) Default should have exactly 9 VLA widgets")

            var byAlias: [String: (objects: [Any], root: [String: Any])] = [:]
            var sequences: [Int: String] = [:]
            for ref in stateRefs {
                let state = try parseArchive(try dataOfState(ref, objects: profile.objects))
                let alias = try XCTUnwrap(resolve(state.root["alias"], objects: state.objects) as? String)
                let seq = try XCTUnwrap(intValue(resolve(state.root["sequence"], objects: state.objects)))
                byAlias[alias] = state
                sequences[seq] = alias
            }
            XCTAssertEqual(Set(sequences.keys), Set(0...8), "\(templateName) sequences must be contiguous 0...8")

            // folder: seq 0, no parent
            let folder = try XCTUnwrap(byAlias["收起"], "\(templateName) missing folder 收起")
            XCTAssertEqual(resolve(folder.root["name"], objects: folder.objects) as? String, "LABELEDFOLDER")
            XCTAssertEqual(intValue(resolve(folder.root["parentSequence"], objects: folder.objects)), -1)
            XCTAssertEqual(intValue(resolve(folder.root["slideMode"], objects: folder.objects)), 0,
                           "\(templateName) 收起 folder must use slideToToggle so a tap folds and another tap unfolds")

            // WASD legacy pad sits inside the folder
            let wasd = try XCTUnwrap(byAlias["移动"], "\(templateName) missing WASD pad")
            XCTAssertEqual(resolve(wasd.root["name"], objects: wasd.objects) as? String, "WASDPAD")
            XCTAssertEqual(intValue(resolve(wasd.root["parentSequence"], objects: wasd.objects)), 0)

            // The seven Lua widgets carry the exact current script from tools/vla/scripts
            for (alias, scriptFile) in scripts {
                let state = try XCTUnwrap(byAlias[alias], "\(templateName) missing widget \(alias)")
                let embedded = try XCTUnwrap(resolve(state.root["vluaScript"], objects: state.objects) as? String,
                                             "\(templateName) widget \(alias) has no vluaScript")
                let expectedScript = try source("tools/vla/scripts/\(scriptFile)")
                XCTAssertEqual(embedded, expectedScript,
                               "\(templateName) widget \(alias) script differs from \(scriptFile)")
                let parent = intValue(resolve(state.root["parentSequence"], objects: state.objects))
                XCTAssertEqual(parent, alias == "Esc" ? -1 : 0,
                               "\(templateName) widget \(alias) parentSequence mismatch")
            }
        }
    }

    private func asStringDictLike(_ value: Any?) -> [String: Any]? {
        return stringDict(value)
    }

    // MARK: - Runtime fallback for old/custom profiles without vluaScript

    func testBuiltinScriptLibraryMatchesBundledLuaFiles() throws {
        let scripts: [(String, String)] = [
            ("Q", "yasuo_q.lua"),
            ("A", "yasuo_a.lua"),
            ("E", "yasuo_e.lua"),
            ("R", "yasuo_r.lua"),
            ("闪", "yasuo_flash.lua"),
            ("燃", "yasuo_ignite.lua"),
            ("Esc", "esc.lua"),
        ]
        for (alias, file) in scripts {
            let expected = try source("tools/vla/scripts/\(file)")
            XCTAssertEqual(VLuaScriptLibrary.script(forAlias: alias), expected,
                           "builtin fallback for \(alias) must match \(file)")
            XCTAssertEqual(VLuaScriptLibrary.script(forAlias: alias.lowercased()), expected,
                           "alias matching should be case-insensitive")
            XCTAssertEqual(VLuaScriptLibrary.script(forAlias: " \(alias) "), expected,
                           "alias matching should trim whitespace")
        }
        XCTAssertNil(VLuaScriptLibrary.script(forAlias: "W"))
        XCTAssertNil(VLuaScriptLibrary.script(forAlias: ""))
    }

    func testOldProfilesGetRuntimeScriptFallbackAndSavesKeepScript() throws {
        let widget = try source("VoidLink/Input/OnScreenWidgetView.swift")
        XCTAssertTrue(widget.contains("@objc public var vluaScript: String?"),
                      "widget must retain its script so profile saves do not drop it")
        XCTAssertTrue(widget.contains("public func setupVLua(withScript script: String?)"),
                      "setup must tolerate a nil/empty script so it can fall back by alias")
        XCTAssertTrue(widget.contains("VLuaScriptLibrary.script(forAlias: self.widgetLabel)"),
                      "setup must fall back to the builtin alias script")
        XCTAssertTrue(widget.contains("LUA OK \\(self.widgetLabel)"),
                      "setup must report attached scripts in the debug HUD")
        XCTAssertTrue(widget.contains("LUA MISS \\(self.widgetLabel)"),
                      "touch path must report a missing attachment in the debug HUD")

        let stream = try source("VoidLink/Input/StreamView.m")
        XCTAssertFalse(stream.contains("if (buttonState.vluaScript.length > 0) [widgetView setupVLuaWithScript:buttonState.vluaScript]"),
                       "custom widgets must call setup even when the saved state has no script")
        XCTAssertFalse(stream.contains("if (state.vluaScript.length > 0) [widget setupVLuaWithScript:state.vluaScript]"),
                       "embedded layout widgets must call setup even when the saved state has no script")
        XCTAssertTrue(stream.contains("newButtonState.vluaScript = widget.vluaScript"),
                      "saving streaming profile changes must migrate/keep the script")

        let manager = try source("VoidLink/Input/CustomOSC/OSCProfilesManager.swift")
        XCTAssertTrue(manager.contains("buttonState.vluaScript = widgetView.vluaScript"),
                      "layout editor saves must keep the attached Lua script")
        XCTAssertTrue(widget.contains("widgetView.buttonMode = .slideToToggle"),
                      "old profiles must normalize the 收起 folder to tap-to-toggle at runtime")
    }

    func testDebugHudDoesNotSpamLegacyNullKeyEvents() throws {
        let debug = try source("VoidLink/Input/VLua/VLuaDebug.m")
        XCTAssertTrue(debug.contains("if (keyCode == 0xFF) return;"),
                      "0xFF placeholder key-ups must never reach the debug HUD")
        let frame = try source("VoidLink/ViewControllers/StreamFrameViewController.m")
        XCTAssertFalse(frame.contains("VLuaDebugSendKeyboardEvent(0xFF"),
                       "the per-frame 0xFF key-up probe must not be sent or logged")
    }

    func testVersionAndIconAreBumpedForV4() throws {
        let project = try source("VoidLink.xcodeproj/project.pbxproj")
        XCTAssertFalse(project.contains("MARKETING_VERSION = 0.0.1;"))
        XCTAssertTrue(project.contains("MARKETING_VERSION = 4.0.0;"))
        XCTAssertTrue(project.contains("CURRENT_PROJECT_VERSION = 4;"))
        XCTAssertTrue(project.contains("VLuaScriptLibrary.swift in Sources"))
        // Verify the 1024 icon still exists and has a sane size.
        let icon = repoRoot().appendingPathComponent("VoidLink/Images.xcassets/AppIcon.appiconset/1024x icon.png")
        let data = try Data(contentsOf: icon)
        XCTAssertGreaterThan(data.count, 20_000)
    }

    func testWidgetProfileUpdateKeyBumpedSoExistingInstallsRefreshDefault() throws {
        let manager = try source("VoidLink/Input/CustomOSC/OSCProfilesManager.swift")
        XCTAssertTrue(manager.contains("private static let widgetProfileUpdatedKey = \"widgetProfileUpdated-20261219-v3b\""),
                      "existing installs only re-import Default when this key changes")
    }

    // MARK: - Onboarding / one-time tips stay off

    func testOnboardingEntryPointsRemainDisabled() throws {
        let onboarding = try source("VoidLink/Onboarding.swift")
        let disabledSignatures: [(String, String)] = [
            ("static func install(on card: HostCardView) {", "return // VLA 定制版"),
            ("private static func allowsAutomaticLessons(defaults: UserDefaults = .standard) -> Bool {", "return false"),
            ("static func needsEdgeLesson(defaults: UserDefaults = .standard) -> Bool {", "return false"),
            ("static func shouldSuppressGamepadOverlay(widgetProfileName: String?, embedWithDefaultLayout: Bool, in view: UIView?) -> Bool {", "return false"),
            ("static func prepareWidgetRestart(profileName: String?, embedWithDefaultLayout: Bool, in view: UIView?) -> Bool {", "return false"),
            ("static func prepareWidgetRestartLayout(in view: UIView) -> Bool {", "return false"),
            ("closeSettings: @escaping () -> Void) -> StreamViewOnboarding? {", "return nil"),
            ("static func beginIfNeeded(on widget: OnScreenWidgetView) -> Bool {", "return false"),
            ("static func install(using provider: LayoutEditorOnboardingGeometryProvider, restarting: Bool = false) -> LayoutEditorOnboarding? {", "return nil"),
        ]
        for (signature, ret) in disabledSignatures {
            let range = try XCTUnwrap(onboarding.range(of: signature), "missing onboarding signature: \(signature)")
            let body = String(onboarding[range.upperBound...].prefix(120))
            XCTAssertTrue(body.contains(ret), "onboarding entry still enabled: \(signature)")
        }

        let tips = try source("VoidLink/ViewControllers/TipDialogCoordinator.swift")
        for signature in [
            "static func probeStream(_ tip: Tip, in presenter: UIViewController?) {",
            "func probeCapsule(_ tip: Tip, in presenter: UIViewController) {",
            "nonisolated static var needsUSBTip: Bool {",
            "func showUSBTip(in host: MainFrameViewController, onNever: @escaping () -> Void) {",
        ] {
            let range = try XCTUnwrap(tips.range(of: signature), "missing tip signature: \(signature)")
            let body = String(tips[range.upperBound...].prefix(100))
            XCTAssertTrue(body.contains("return"), "tip entry still enabled: \(signature)")
        }

        let utils = try source("VoidLink/Utility/GenericUtils.swift")
        for signature in [
            "static func handleKeyboardOrMouseConnectionTip(in vc: UIViewController?) {",
            "static func isFirstTappingGameProfileSelectorFromMainFrame() -> Bool {",
            "static func isFirstTappingSlideAndHoldFolderButton() -> Bool {",
            "static func handleSlideAndHoldFolderButtonTip(in vc: UIViewController?) {",
            "static func isFirstTappingWidgetPanel() -> Bool {",
            "static func handleWidgetPanelTip(in vc: UIViewController?) {",
            "static func handleRedirectMicEnabledTip(in vc: UIViewController?) {",
        ] {
            let range = try XCTUnwrap(utils.range(of: signature), "missing generic tip signature: \(signature)")
            let body = String(utils[range.upperBound...].prefix(100))
            XCTAssertTrue(body.contains("return"), "generic tip entry still enabled: \(signature)")
        }
    }
}

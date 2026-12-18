//
//  VLuaScriptLibrary.swift
//  VoidLink Lua Widget Runtime (VLA)
//
//  Built-in Lua scripts keyed by the visible alias of the Yasuo WASD layout.
//  The scripts are also embedded in the bundled Default profile, but older
//  imported/custom profiles (and profiles saved before vluaScript existed)
//  often carry the same widgets without vluaScript.  At widget setup time we
//  fall back to this table by alias so the buttons work without re-importing
//  or resetting the profile.
//

import Foundation

public enum VLuaScriptLibrary {

    private static let scriptsByAlias: [String: String] = [
        "Q": """
-- Yasuo Q / 斩钢闪 wheel (LoL WASD mode: Ability1 = Right Mouse Button)
-- Press  : highlight only, nothing is sent to the PC
-- Drag   : move the cursor by dx*SENS
-- Release: cursor stays where you aimed, then a short right click is sent
local SENS = 4.0
local HOLD = 70

function on_down()
    highlight(true)
end

function on_move(dx, dy)
    move(dx * SENS, dy * SENS)
end

function on_up()
    highlight(false)
    tap("M_RIGHT", HOLD)
end

function on_cancel()
    highlight(false)
end

""",
        "A": """
-- Yasuo auto attack wheel (LoL WASD mode: basic attack = Left Mouse Button)
-- Press  : highlight only
-- Drag   : move the cursor by dx*SENS
-- Release: short left click at the current cursor position
local SENS = 4.0
local HOLD = 70

function on_down()
    highlight(true)
end

function on_move(dx, dy)
    move(dx * SENS, dy * SENS)
end

function on_up()
    highlight(false)
    tap("M_LEFT", HOLD)
end

function on_cancel()
    highlight(false)
end

""",
        "E": """
-- Yasuo E / 踏前斩 wheel (keyboard E). Aim by dragging, then release to cast.
local SENS = 4.0
local HOLD = 60

function on_down()
    highlight(true)
end

function on_move(dx, dy)
    move(dx * SENS, dy * SENS)
end

function on_up()
    highlight(false)
    tap("E", HOLD)
end

function on_cancel()
    highlight(false)
end

""",
        "R": """
-- Yasuo R / 狂风绝息斩 button (keyboard R). No aiming needed.
function on_down()
    highlight(true)
end

function on_up()
    highlight(false)
    tap("R", 60)
end

function on_cancel()
    highlight(false)
end

""",
        "闪": """
-- Summoner 1 = "Q" in LoL WASD mode (Flash). Drag to aim, release to cast.
local SENS = 4.0
local HOLD = 60

function on_down()
    highlight(true)
end

function on_move(dx, dy)
    move(dx * SENS, dy * SENS)
end

function on_up()
    highlight(false)
    tap("Q", HOLD)
end

function on_cancel()
    highlight(false)
end

""",
        "燃": """
-- Summoner 2 = "F" in LoL WASD mode (Ignite). Drag to pick the target, release to cast.
local SENS = 4.0
local HOLD = 60

function on_down()
    highlight(true)
end

function on_move(dx, dy)
    move(dx * SENS, dy * SENS)
end

function on_up()
    highlight(false)
    tap("F", HOLD)
end

function on_cancel()
    highlight(false)
end

""",
        "Esc": """
-- ESC button: opens the LoL menu. Fires on press.
function on_down()
    highlight(true)
    tap("ESC", 60)
end

function on_up()
    highlight(false)
end

function on_cancel()
    highlight(false)
end

""",
    ]

    /// Returns the bundled script for a widget alias. Matching is
    /// case-insensitive and ignores surrounding whitespace.
    public static func script(forAlias alias: String) -> String? {
        let key = alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.isEmpty { return nil }
        if let exact = scriptsByAlias.first(where: { $0.key.lowercased() == key })?.value {
            return exact
        }
        if key == "esc" { return scriptsByAlias["Esc"] }
        return nil
    }

    public static var knownAliases: [String] { Array(scriptsByAlias.keys).sorted() }
}

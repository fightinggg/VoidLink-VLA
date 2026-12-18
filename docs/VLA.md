# VLA — VoidLink Lua Widgets (AI-facing)

VLA replaces the fixed "button/touchpad" widgets with **tiny Lua scripts attached to on-screen widgets**.
A widget is just a rectangle on screen; what it does is defined by a Lua script stored in the profile
(`vluaScript` field of `OnScreenButtonState`). Layouts are described by a **JSON file** and compiled into
a VoidLink `.bin` profile by `tools/vla/gen_profile.py`. Both formats are meant to be written by an AI,
not edited by hand in the app.

```
layout JSON  +  scripts/*.lua  --(tools/vla/gen_profile.py)-->  profile .bin  --(VoidLink > Profiles > Import)-->  phone
```

## 1. Lua API (what a widget script can do)

Callbacks (all optional; missing ones are silently ignored):

| callback | when |
|---|---|
| `on_down()` | first finger touches the widget |
| `on_move(dx, dy)` | finger moves; `dx,dy` are points since the previous move (+x right, +y down) |
| `on_up()` | last finger lifts |
| `on_cancel()` | gesture cancelled by the system |

Host commands:

| function | effect |
|---|---|
| `move(dx, dy)` | relative mouse move (mouse counts, Int16). PC cursor moves **immediately** |
| `key_down("W")` / `key_up("W")` | press / release a key or mouse button |
| `tap("M_RIGHT" [, ms=80])` | press + release after `ms` milliseconds |
| `highlight(true/false)` | widget visual highlight |
| `vibrate()` | light haptic |
| `after(ms, fn)` -> id | run `fn` once after `ms`; `cancel_after(id)` cancels it |
| `now()` | monotonic seconds |
| `log(...)` | NSLog |
| `combo(ms, "SHIFT", "E")` | helper: tap several commands with `ms` spacing |

Command names (case-insensitive):

* Keyboard tokens from `CommandManager.keyboardButtonMappings`: `A`–`Z`, `0`–`9`, `ESC`, `SPACE`, `ENTER`, `TAB`, `SHIFT`, `CTRL`, `ALT`, `F1`…`F12` …
* Mouse buttons: `M_LEFT` / `MLEFT`, `M_RIGHT` / `MRIGHT`, `M_MIDDLE` / `MMIDDLE`, `M_X1`, `M_X2`.

Safety: each callback has an instruction budget (400k Lua instructions). Runaway loops raise a Lua error
that is caught; the widget keeps running and `lastError` is recorded. `dofile/loadfile/load` are removed.

### Example: "press = aim, release = cast" wheel

```lua
local SENS = 4.0
local HOLD = 70
function on_down()  highlight(true) end
function on_move(dx, dy)  move(dx * SENS, dy * SENS) end
function on_up()  highlight(false); tap("M_RIGHT", HOLD) end
function on_cancel()  highlight(false) end
```

In LoL WASD mode this is Yasuo Q (斩钢闪): while the finger is down only the cursor moves, and the key is
sent on release.

## 2. Layout JSON

See `tools/vla/layout_yasuo.json` for a full example.

```jsonc
{
  "name": "profile name shown in the app",
  "screen_ref": { "width": 852, "height": 393 },   // reference screen (points), landscape
  "folder": { "alias": "收起", "position": [x, y], "size_pt": [w, h] },  // optional container
  "widgets": [
    {
      "id": "q_wheel",
      "type": "vla",            // "vla" = Lua widget, "legacy" = original VoidLink widget (e.g. WASDPAD)
      "shape": "round",        // "round" uses size_pt[0] as diameter; "square" uses [w, h]
      "alias": "Q",            // label drawn on the widget
      "position": [0.752, 0.83], // center, normalized to screen width / height
      "size_pt": [92, 92],     // size in points on the reference screen
      "script": "yasuo_q.lua", // filename inside --scripts dir
      "in_folder": true        // hidden when the folder is collapsed
    },
    { "id": "wasd", "type": "legacy", "cmd": "WASDPAD", "alias": "移动",
      "position": [0.16, 0.60], "size_pt": [230, 213], "in_folder": true }
  ]
}
```

Conversion: `widthFactor = size_pt.w / screen_ref.width * 10000` (the app multiplies back by
`longSide / 10000`). `position` is normalized: `x = px / screen_width`, `y = py / screen_height`.
`autoDockTimer` of the folder is forced to 0 so the folder never auto-hides.

## 3. Generating a profile

```bash
python3 tools/vla/gen_profile.py \
  --layout tools/vla/layout_yasuo.json \
  --scripts tools/vla/scripts \
  --template VoidLink/PresetConfigs/widgetTemplatesIPhone.bin \
  --out VoidLink/VLA-Profiles/Yasuo-VLA-iphone.bin
```

Then copy the `.bin` to the iPhone (AirDrop / Files / iCloud) and in VoidLink:
**Profiles (档案) → Import → pick the .bin**. The profile appears as `英雄联盟·亚索 VLA`.

## 4. How it is wired in the app

* `VoidLink/Input/VLua/VLuaVM.swift` — Lua 5.4 VM, no UIKit dependency (same file is unit-tested on Linux with SwiftPM).
* `VoidLink/Input/VLua/VLuaWidgetHost.swift` — iOS host: `LiSendMouseMoveEvent`, `LiSendKeyboardEvent`,
  `LiSendMouseButtonEvent`, haptics, highlight.
* `VoidLink/Input/OnScreenWidgetView.swift` — if `vluaVM != nil` (and not in layout edit mode), touches are
  routed to the script; a 60 Hz timer ticks `after()` timers while needed. In edit mode the widget behaves
  like a normal movable widget.
* `VoidLink/Input/CustomOSC/OnScreenButtonState.{h,m}` — new `vluaScript` property (archived key `vluaScript`).
* `VoidLink/Input/StreamView.m` — after creating a widget: `if (buttonState.vluaScript.length > 0) [widgetView setupVLuaWithScript:...]`.
* `VoidLink/Input/VLua/lua/` — vendored Lua 5.4.7 C sources (compiled into the MoonPad target).

## 5. Unit tests (Linux, no Xcode needed)

```bash
export PATH=/home/user/work/vendor/swift-6.0.3-RELEASE-ubuntu22.04/usr/bin:$PATH
export CC=$PATH/.../clang     # see Package.swift
swift test
```

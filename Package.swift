// swift-tools-version:5.9
//
//  VLuaCore — Linux/CI test package for VoidLink's Lua widget runtime (VLA).
//  The same Swift/C sources are compiled into the iOS app by MoonPad.xcodeproj;
//  here we only build the platform independent core + unit tests so that
//  `swift test` can run on Linux.
//
import PackageDescription

let luaSources: [String] = [
    "lapi.c", "lauxlib.c", "lbaselib.c", "lcode.c", "lcorolib.c", "lctype.c",
    "ldblib.c", "ldebug.c", "ldo.c", "ldump.c", "lfunc.c", "lgc.c", "linit.c",
    "liolib.c", "llex.c", "lmathlib.c", "lmem.c", "loadlib.c", "lobject.c",
    "lopcodes.c", "loslib.c", "lparser.c", "lstate.c", "lstring.c", "lstrlib.c",
    "ltable.c", "ltablib.c", "ltm.c", "lundump.c", "lutf8lib.c", "lvm.c", "lzio.c"
]

let package = Package(
    name: "VLuaCore",
    products: [
        .library(name: "VLuaCore", targets: ["VLuaCore"])
    ],
    targets: [
        .target(
            name: "CLua",
            path: "VoidLink/Input/VLua/lua",
            sources: luaSources,
            publicHeadersPath: ".",
            cSettings: [
                .define("LUA_USE_POSIX")
            ]
        ),
        .target(
            name: "VLuaCore",
            dependencies: ["CLua"],
            path: "VoidLink/Input/VLua",
            exclude: [
                "lua",
                "VLuaWidgetHost.swift",
                "VLuaDebug.h",
                "VLuaDebug.m",
                "VLuaDebugHUD.h",
                "VLuaDebugHUD.m"
            ]
        ),
        .testTarget(
            name: "VLuaCoreTests",
            dependencies: ["VLuaCore", "CLua"],
            path: "Tests/VLuaCoreTests"
        )
    ]
)
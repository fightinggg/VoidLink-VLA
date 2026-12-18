//
//  VLuaGestureTracker.swift
//  VoidLink Lua Widget Runtime (VLA)
//
//  Pure Foundation touch bookkeeping for a Lua widget.  Touch identities enter
//  as ObjectIdentifier (UITouch on iOS, plain objects in unit tests), so the
//  whole "down -> move -> up/cancel" contract can be tested on Linux without
//  UIKit.  OnScreenWidgetView feeds every touchesBegan/Moved/Ended/Cancelled
//  event through this tracker before calling the Lua VM.
//

import Foundation

public final class VLuaGestureTracker {
    private var points: [ObjectIdentifier: (x: Double, y: Double)] = [:]

    public init() {}

    public var isEmpty: Bool { return points.isEmpty }
    public var count: Int { return points.count }

    public func reset() {
        points.removeAll()
    }

    /// Records a new touch. Returns true only when this is the first active touch,
    /// i.e. when the widget's Lua `on_down()` callback should run.
    @discardableResult
    public func began(_ id: ObjectIdentifier, x: Double, y: Double) -> Bool {
        let wasEmpty = points.isEmpty
        points[id] = (x, y)
        return wasEmpty && !points.isEmpty
    }

    /// Updates an active touch and returns the delta since its last position.
    /// Unknown touches are ignored (returns nil), matching UIKit multi-touch.
    public func moved(_ id: ObjectIdentifier, x: Double, y: Double) -> (dx: Double, dy: Double)? {
        guard let last = points[id] else { return nil }
        points[id] = (x, y)
        let dx = x - last.x
        let dy = y - last.y
        guard dx != 0 || dy != 0 else { return nil }
        return (dx, dy)
    }

    /// Removes a touch. Returns true only when it was active and the last active
    /// touch ended, i.e. when the widget's Lua `on_up()` callback should run.
    @discardableResult
    public func ended(_ id: ObjectIdentifier) -> Bool {
        let wasActive = !points.isEmpty
        points.removeValue(forKey: id)
        return wasActive && points.isEmpty
    }

    /// Same bookkeeping for system-cancelled touches (`on_cancel()`).
    @discardableResult
    public func cancelled(_ id: ObjectIdentifier) -> Bool {
        return ended(id)
    }
}

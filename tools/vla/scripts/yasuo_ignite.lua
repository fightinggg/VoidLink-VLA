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

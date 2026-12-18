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

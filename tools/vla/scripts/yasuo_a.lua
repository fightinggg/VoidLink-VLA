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

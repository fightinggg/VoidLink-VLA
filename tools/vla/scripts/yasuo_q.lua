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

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

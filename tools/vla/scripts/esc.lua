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

local buttons = 0
local device = {}

function device.reset()
    buttons = 0
end

function device.on_event(event)
    if event.up then buttons = buttons | 0x01 end
    if event.down then buttons = buttons | 0x02 end
    if event.left then buttons = buttons | 0x04 end
    if event.right then buttons = buttons | 0x08 end
    if event.a then buttons = buttons | 0x10 end
end

function device.read(offset)
    return buttons
end

function device.peek(offset)
    return buttons
end

return device

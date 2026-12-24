local buttons = 0
local device = {}

function device.reset()
    buttons = 0
end

function device.read(offset)
    return buttons
end

function device.peek(offset)
    return buttons
end

function device.write(offset, value)
    buttons = value
end

return device

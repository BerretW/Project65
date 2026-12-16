local state = 0
local device = {}

function device.reset()
    state = 0
end

function device.read(offset)
    return state
end

function device.write(offset, value)
    state = value
end

return device

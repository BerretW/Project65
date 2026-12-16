local state = 0
local device = {}

function device.reset()
    state = 0
end

function device.set(bits)
    state = bits
end

function device.read(offset)
    return state
end

function device.peek(offset)
    return state
end

return device

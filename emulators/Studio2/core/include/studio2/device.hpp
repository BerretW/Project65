#pragma once

#include "studio2/system_bus.hpp"
#include <cstdint>
#include <string>
#include <vector>

namespace studio2 {

enum class DeviceCapability : std::uint8_t {
    MemoryMappedIo,
    MemoryProvider,
    BusMaster,
    BusObserver,
    SignalEndpoint,
    HostConsumer,
    StandalonePeripheral
};

struct DeviceMetadata {
    std::string typeId;
    std::string name;
    std::string vendor;
    std::string version;
    std::uint32_t abiVersion = 1;
    std::vector<DeviceCapability> capabilities;
};

class IDevice {
public:
    virtual ~IDevice() = default;
    virtual const DeviceMetadata& metadata() const = 0;
    virtual bool initialize() = 0;
    virtual void reset() = 0;
    virtual void start() {}
    virtual void pause() {}
    virtual void resume() {}
    virtual void shutdown() {}
};

}

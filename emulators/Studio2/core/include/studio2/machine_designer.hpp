#pragma once

#include "studio2/address_decoder.hpp"
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace studio2 {

struct DesignerDevice {
    std::string instanceId;
    std::string typeId;
    std::uint32_t baseAddress = 0;
    std::uint32_t size = 0;
    std::string packageId;
};

struct DesignerMemory {
    std::string instanceId;
    std::string typeId;
    std::uint32_t baseAddress = 0;
    std::uint32_t size = 0;
};

struct DesignerProfile {
    std::string id;
    std::string name;
    std::uint32_t addressBits = 16;
    std::uint32_t cpuFrequency = 4000000;
    std::uint32_t ramBase = 0;
    std::uint32_t ramSize = 0;
    std::uint32_t romBase = 0;
    std::uint32_t romSize = 0;
    std::vector<DesignerDevice> devices;
    std::vector<DesignerMemory> memory;
};

struct DesignerValidation {
    bool valid = false;
    std::vector<std::string> errors;
};

class MachineDesigner {
public:
    void setProfile(DesignerProfile profile);
    const DesignerProfile& profile() const;
    DesignerProfile& profile();
    bool addDevice(const DesignerDevice& device);
    bool removeDevice(const std::string& instanceId);
    DesignerValidation validate() const;
    bool saveJson(const std::string& path) const;

private:
    DesignerProfile profile_;
};

}

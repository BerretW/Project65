#pragma once

#include "studio2/device.hpp"
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

namespace studio2 {

class DeviceRegistry {
public:
    bool add(std::string instanceId, std::unique_ptr<IDevice> device);
    bool remove(const std::string& instanceId);
    IDevice* find(const std::string& instanceId);
    const IDevice* find(const std::string& instanceId) const;
    std::vector<std::string> ids() const;

private:
    std::unordered_map<std::string, std::unique_ptr<IDevice>> devices_;
};

}

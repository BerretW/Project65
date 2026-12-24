#include "studio2/device_registry.hpp"

namespace studio2 {

bool DeviceRegistry::add(std::string instanceId, std::unique_ptr<IDevice> device) {
    if (!device || devices_.contains(instanceId))
        return false;
    devices_.emplace(std::move(instanceId), std::move(device));
    return true;
}

bool DeviceRegistry::remove(const std::string& instanceId) {
    return devices_.erase(instanceId) != 0;
}

IDevice* DeviceRegistry::find(const std::string& instanceId) {
    const auto it = devices_.find(instanceId);
    return it == devices_.end() ? nullptr : it->second.get();
}

const IDevice* DeviceRegistry::find(const std::string& instanceId) const {
    const auto it = devices_.find(instanceId);
    return it == devices_.end() ? nullptr : it->second.get();
}

std::vector<std::string> DeviceRegistry::ids() const {
    std::vector<std::string> result;
    result.reserve(devices_.size());
    for (const auto& [id, device] : devices_)
        result.push_back(id);
    return result;
}

}

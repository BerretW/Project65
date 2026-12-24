#include "device_manager.hpp"

#include <algorithm>

namespace studio2 {

bool DeviceManager::addLuaInstance(const std::string& instanceId,
                                   const DevicePackageInfo& package,
                                   std::string_view script,
                                   std::string& error) {
    if (instances_.contains(instanceId)) {
        error = "Duplicate device instance id";
        return false;
    }
    auto runtime = std::make_unique<LuaRuntime>();
    const auto result = runtime->load(script);
    if (!result.ok) {
        error = result.error;
        return false;
    }
    instances_.emplace(instanceId,
                       DeviceInstance{instanceId, package, std::move(runtime)});
    return true;
}

bool DeviceManager::removeInstance(const std::string& instanceId) {
    return instances_.erase(instanceId) != 0;
}

bool DeviceManager::reloadLuaInstance(const std::string& instanceId,
                                      std::string_view replacementScript,
                                      std::string& error) {
    const auto it = instances_.find(instanceId);
    if (it == instances_.end()) {
        error = "Device instance not found";
        return false;
    }
    auto replacement = std::make_unique<LuaRuntime>();
    const auto result = replacement->load(replacementScript);
    if (!result.ok) {
        error = result.error;
        return false;
    }
    it->second.runtime = std::move(replacement);
    return true;
}

LuaRuntime* DeviceManager::findLuaRuntime(const std::string& instanceId) {
    const auto it = instances_.find(instanceId);
    return it == instances_.end() ? nullptr : it->second.runtime.get();
}

std::vector<std::string> DeviceManager::instanceIds() const {
    std::vector<std::string> ids;
    ids.reserve(instances_.size());
    for (const auto& [id, instance] : instances_)
        ids.push_back(id);
    return ids;
}

}

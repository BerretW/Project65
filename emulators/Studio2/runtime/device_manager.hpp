#pragma once

#include "device_package.hpp"
#include "lua_runtime.hpp"
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

namespace studio2 {

struct DeviceInstance {
    std::string instanceId;
    DevicePackageInfo package;
    std::unique_ptr<LuaRuntime> runtime;
};

class DeviceManager {
public:
    bool addLuaInstance(const std::string& instanceId,
                        const DevicePackageInfo& package,
                        std::string_view script,
                        std::string& error);
    bool removeInstance(const std::string& instanceId);
    bool reloadLuaInstance(const std::string& instanceId,
                           std::string_view replacementScript,
                           std::string& error);
    LuaRuntime* findLuaRuntime(const std::string& instanceId);
    std::vector<std::string> instanceIds() const;

private:
    std::unordered_map<std::string, DeviceInstance> instances_;
};

}

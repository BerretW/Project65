#include "studio2/machine_designer.hpp"

#include <nlohmann/json.hpp>
#include <fstream>
#include <unordered_set>

namespace studio2 {

void MachineDesigner::setProfile(DesignerProfile profile) {
    profile_ = std::move(profile);
}

const DesignerProfile& MachineDesigner::profile() const { return profile_; }
DesignerProfile& MachineDesigner::profile() { return profile_; }

bool MachineDesigner::addDevice(const DesignerDevice& device) {
    if (device.instanceId.empty())
        return false;
    for (const auto& existing : profile_.devices)
        if (existing.instanceId == device.instanceId)
            return false;
    profile_.devices.push_back(device);
    return true;
}

bool MachineDesigner::removeDevice(const std::string& instanceId) {
    for (auto it = profile_.devices.begin(); it != profile_.devices.end(); ++it) {
        if (it->instanceId == instanceId) {
            profile_.devices.erase(it);
            return true;
        }
    }
    return false;
}

DesignerValidation MachineDesigner::validate() const {
    DesignerValidation result;
    if (profile_.id.empty())
        result.errors.push_back("Profile id is required");
    if (profile_.name.empty())
        result.errors.push_back("Profile name is required");
    if (profile_.addressBits < 8 || profile_.addressBits > 32)
        result.errors.push_back("Address width must be 8-32 bits");
    if (profile_.cpuFrequency == 0)
        result.errors.push_back("CPU frequency must be positive");

    std::unordered_set<std::string> ids;
    for (const auto& device : profile_.devices) {
        if (device.instanceId.empty())
            result.errors.push_back("Device instance id is required");
        if (!ids.insert(device.instanceId).second)
            result.errors.push_back("Duplicate device instance id: " + device.instanceId);
        if (device.size == 0)
            result.errors.push_back("Device size must be positive: " + device.instanceId);
        if (device.typeId == "p65.lua_device" && device.packageId.empty())
            result.errors.push_back("Lua device package id is required: " + device.instanceId);
        if (std::uint64_t(device.baseAddress) + device.size >
            (profile_.addressBits >= 32
                 ? 0x100000000ULL
                 : std::uint64_t{1} << profile_.addressBits))
            result.errors.push_back("Device address overflow: " + device.instanceId);
    }

    for (std::size_t i = 0; i < profile_.devices.size(); ++i) {
        const auto& a = profile_.devices[i];
        for (std::size_t j = i + 1; j < profile_.devices.size(); ++j) {
            const auto& b = profile_.devices[j];
            const std::uint64_t aEnd = std::uint64_t(a.baseAddress) + a.size;
            const std::uint64_t bEnd = std::uint64_t(b.baseAddress) + b.size;
            if (std::uint64_t(a.baseAddress) < bEnd &&
                std::uint64_t(b.baseAddress) < aEnd)
                result.errors.push_back("Device mapping overlap: " +
                                        a.instanceId + " / " + b.instanceId);
        }
    }
    result.valid = result.errors.empty();
    return result;
}

bool MachineDesigner::saveJson(const std::string& path) const {
    nlohmann::json json;
    json["format_version"] = 1;
    json["id"] = profile_.id;
    json["name"] = profile_.name;
    json["cpu"] = {{"type", "cpu.w65c02"},
                   {"frequency", profile_.cpuFrequency}};
    json["bus"] = {{"address_bits", profile_.addressBits},
                   {"data_bits", 8},
                   {"open_bus_value", 255}};
    json["memory"] = nlohmann::json::array();
    if (!profile_.memory.empty()) {
        for (const auto& memory : profile_.memory)
            json["memory"].push_back({
                {"instance", memory.instanceId},
                {"type", memory.typeId},
                {"base", memory.baseAddress},
                {"size", memory.size}});
    } else {
        if (profile_.ramSize != 0)
            json["memory"].push_back({
                {"instance", "main_ram"},
                {"type", "memory.ram"},
                {"base", profile_.ramBase},
                {"size", profile_.ramSize}});
        if (profile_.romSize != 0)
            json["memory"].push_back({
                {"instance", "system_rom"},
                {"type", "memory.rom"},
                {"base", profile_.romBase},
                {"size", profile_.romSize}});
    }
    json["devices"] = nlohmann::json::array();
    for (const auto& device : profile_.devices) {
        nlohmann::json entry = {
            {"instance", device.instanceId},
            {"type", device.typeId},
            {"base", device.baseAddress},
            {"size", device.size}};
        if (!device.packageId.empty())
            entry["package"] = device.packageId;
        json["devices"].push_back(std::move(entry));
    }

    std::ofstream file(path, std::ios::binary);
    if (!file)
        return false;
    file << json.dump(2);
    return true;
}

}

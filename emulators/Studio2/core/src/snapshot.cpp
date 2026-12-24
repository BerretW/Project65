#include "studio2/snapshot.hpp"

#include <fstream>
#include <nlohmann/json.hpp>

namespace studio2 {

bool saveSnapshot(const SystemBus& bus, std::string_view path,
                  std::string_view profileId) {
    nlohmann::json json;
    json["format_version"] = 1;
    json["profile_id"] = std::string(profileId);
    json["address_width"] = bus.addressWidth();
    json["memory"] = nlohmann::json::array();
    for (std::uint32_t address = 0; address < 0x10000; ++address) {
        const auto value = bus.peek(address);
        if (value)
            json["memory"].push_back({{"address", address}, {"value", *value}});
    }
    std::ofstream file(std::string(path), std::ios::binary);
    if (!file)
        return false;
    file << json.dump(2);
    return true;
}

bool loadSnapshot(SystemBus& bus, std::string_view path) {
    std::ifstream file(std::string(path), std::ios::binary);
    if (!file)
        return false;
    nlohmann::json json;
    try {
        file >> json;
    } catch (const nlohmann::json::exception&) {
        return false;
    }
    if (!json.contains("memory") || !json["memory"].is_array())
        return false;
    for (const auto& item : json["memory"]) {
        if (!item.contains("address") || !item.contains("value"))
            return false;
        if (!item["address"].is_number_unsigned() || !item["value"].is_number_unsigned())
            return false;
        const auto address = item["address"].get<std::uint32_t>();
        const auto value = item["value"].get<std::uint32_t>();
        if (value > 0xff)
            return false;
        if (bus.peek(address))
            bus.writeRam(address, static_cast<std::uint8_t>(value));
    }
    return true;
}

}

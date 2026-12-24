#include "studio2/profile_loader.hpp"

#include <filesystem>
#include <fstream>
#include <sstream>
#include <nlohmann/json.hpp>

namespace studio2 {

ProfileLoadResult loadProfile(std::string_view path) {
    const std::filesystem::path file(path);
    std::ifstream stream(file, std::ios::binary);
    if (!stream)
        return {false, {}, "Cannot open profile: " + file.string()};

    std::ostringstream body;
    body << stream.rdbuf();
    if (body.str().empty())
        return {false, {}, "Profile is empty: " + file.string()};

    nlohmann::json profile;
    try {
        profile = nlohmann::json::parse(body.str());
    } catch (const nlohmann::json::parse_error& error) {
        return {false, {}, "Malformed JSON profile: " + std::string(error.what())};
    }
    if (!profile.contains("id") || !profile["id"].is_string())
        return {false, {}, "Malformed profile: missing required \"id\" string"};
    if (!profile.contains("name") || !profile["name"].is_string())
        return {false, {}, "Malformed profile: missing required \"name\" string"};
    if (!profile.contains("format_version") || !profile["format_version"].is_number_integer())
        return {false, {}, "Malformed profile: missing positive \"format_version\" integer"};
    if (!profile.contains("cpu") || !profile["cpu"].is_object())
        return {false, {}, "Malformed profile: \"cpu\" and \"bus\" objects are required"};
    if (!profile.contains("bus") || !profile["bus"].is_object())
        return {false, {}, "Malformed profile: \"cpu\" and \"bus\" objects are required"};
    return {true, profile["id"].get<std::string>(), {}};
}

}

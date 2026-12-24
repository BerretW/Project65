#include "device_package.hpp"

#include <fstream>
#include <nlohmann/json.hpp>

namespace studio2 {

bool DevicePackageLoader::load(const std::filesystem::path& directory,
                               DevicePackageInfo& info,
                               std::string& error) {
    std::error_code fileError;
    const auto packageRoot = std::filesystem::canonical(directory, fileError);
    if (fileError || !std::filesystem::is_directory(packageRoot, fileError) ||
        fileError) {
        error = "Device package directory is unavailable";
        return false;
    }
    const auto manifestPath =
        std::filesystem::canonical(packageRoot / "device.json", fileError);
    if (fileError || manifestPath.parent_path() != packageRoot ||
        !std::filesystem::is_regular_file(manifestPath, fileError) || fileError) {
        error = "Device manifest must be a regular file inside its package directory";
        return false;
    }
    const auto manifestSize = std::filesystem::file_size(manifestPath, fileError);
    if (fileError || manifestSize > 64 * 1024) {
        error = "Device manifest is unavailable or exceeds the 64 KiB limit";
        return false;
    }
    std::ifstream file(manifestPath, std::ios::binary);
    if (!file) {
        error = "Cannot open device.json";
        return false;
    }
    nlohmann::json manifest;
    std::string body(static_cast<std::size_t>(manifestSize), '\0');
    if (manifestSize != 0) {
        file.read(body.data(), static_cast<std::streamsize>(manifestSize));
        if (!file || file.gcount() != static_cast<std::streamsize>(manifestSize)) {
            error = "Device manifest changed or could not be read completely";
            return false;
        }
    }
    char extra = 0;
    if (file.get(extra)) {
        error = "Device manifest grew beyond the 64 KiB limit while being read";
        return false;
    }
    if (file.bad()) {
        error = "Device manifest read failed";
        return false;
    }
    try {
        manifest = nlohmann::json::parse(body);
    } catch (const nlohmann::json::exception& exception) {
        error = exception.what();
        return false;
    }
    if (!manifest.contains("id") || !manifest["id"].is_string()) {
        error = "Missing device manifest id";
        return false;
    }
    if (!manifest.contains("runtime") || !manifest["runtime"].is_string()) {
        error = "Missing device runtime";
        return false;
    }
    if (!manifest.contains("entry") || !manifest["entry"].is_string()) {
        error = "Missing device entry";
        return false;
    }
    if (manifest["id"].get_ref<const std::string&>().empty() ||
        manifest["id"].get_ref<const std::string&>().size() > 128 ||
        (manifest.contains("name") && !manifest["name"].is_string()) ||
        (manifest.contains("register_count") &&
         (!manifest["register_count"].is_number_unsigned() &&
          !manifest["register_count"].is_number_integer()))) {
        error = "Device manifest contains an invalid id, name, or register_count";
        return false;
    }
    try {
        info.id = manifest["id"].get<std::string>();
        info.name = manifest.value("name", info.id);
        info.runtime = manifest["runtime"].get<std::string>();
        info.entry = manifest["entry"].get<std::string>();
        info.registerCount = manifest.value("register_count", 0u);
    } catch (const nlohmann::json::exception& exception) {
        error = exception.what();
        return false;
    }
    if (info.name.size() > 256 || info.registerCount > 256) {
        error = "Device name or register_count exceeds its supported limit";
        return false;
    }
    if (info.runtime != "lua" && info.runtime != "native" && info.runtime != "hybrid") {
        error = "Unsupported device runtime";
        return false;
    }
    const std::filesystem::path entry(info.entry);
    if (entry.empty() || entry.is_absolute() || entry.filename() != entry ||
        info.entry == "." || info.entry == "..") {
        error = "Device entry must be a file name inside its package directory";
        return false;
    }
    const auto entryPath = std::filesystem::canonical(packageRoot / entry, fileError);
    if (fileError || entryPath.parent_path() != packageRoot ||
        !std::filesystem::is_regular_file(entryPath, fileError) || fileError) {
        error = "Device entry file must resolve inside its package directory";
        return false;
    }
    return true;
}

}

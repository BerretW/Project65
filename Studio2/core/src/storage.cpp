#include "studio2/storage.hpp"

#include <fstream>
#include <sstream>

namespace studio2 {

ControlledStorage::ControlledStorage(std::filesystem::path root)
    : root_(std::filesystem::weakly_canonical(root)) {}

std::filesystem::path ControlledStorage::resolve(const std::string& relativePath) const {
    const auto candidate = root_ / relativePath;
    auto weak = std::filesystem::weakly_canonical(candidate);
    const auto root = std::filesystem::weakly_canonical(root_);
    if (weak.string().size() < root.string().size())
        return {};
    if (weak.string().compare(0, root.string().size(), root.string()) != 0)
        return {};
    return weak;
}

bool ControlledStorage::contains(const std::string& relativePath) const {
    return !resolve(relativePath).empty();
}

bool ControlledStorage::readText(const std::string& relativePath, std::string& output) const {
    const auto path = resolve(relativePath);
    if (path.empty())
        return false;
    std::ifstream file(path, std::ios::binary);
    if (!file)
        return false;
    std::ostringstream stream;
    stream << file.rdbuf();
    output = stream.str();
    return true;
}

bool ControlledStorage::writeText(const std::string& relativePath, const std::string& input) {
    const auto path = resolve(relativePath);
    if (path.empty())
        return false;
    std::filesystem::create_directories(path.parent_path());
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    if (!file)
        return false;
    file << input;
    return true;
}

}

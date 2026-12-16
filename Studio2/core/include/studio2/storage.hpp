#pragma once

#include <filesystem>
#include <string>

namespace studio2 {

class ControlledStorage {
public:
    explicit ControlledStorage(std::filesystem::path root);
    bool readText(const std::string& relativePath, std::string& output) const;
    bool writeText(const std::string& relativePath, const std::string& input);
    bool contains(const std::string& relativePath) const;

private:
    std::filesystem::path root_;
    std::filesystem::path resolve(const std::string& relativePath) const;
};

}

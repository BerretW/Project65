#pragma once

#include <string>
#include <string_view>

namespace studio2 {

struct ProfileLoadResult {
    bool valid = false;
    std::string profileId;
    std::string error;
};

ProfileLoadResult loadProfile(std::string_view path);

}

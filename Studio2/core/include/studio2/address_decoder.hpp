#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace studio2 {

struct DecodeRange {
    std::uint32_t first;
    std::uint32_t last;
    std::string deviceId;
    std::string chipSelect;
    std::uint32_t mirrorSize = 0;
};

struct DecodeResult {
    std::optional<DecodeRange> range;
    std::uint32_t offset = 0;
    bool conflict = false;
};

class AddressDecoder {
public:
    void addRange(DecodeRange range);
    void clear();
    DecodeResult decode(std::uint32_t address) const;
    const std::vector<DecodeRange>& ranges() const;

private:
    std::vector<DecodeRange> ranges_;
};

}

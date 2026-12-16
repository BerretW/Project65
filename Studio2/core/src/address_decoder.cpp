#include "studio2/address_decoder.hpp"

namespace studio2 {

void AddressDecoder::addRange(DecodeRange range) { ranges_.push_back(std::move(range)); }
void AddressDecoder::clear() { ranges_.clear(); }

DecodeResult AddressDecoder::decode(std::uint32_t address) const {
    std::optional<DecodeRange> match;
    bool conflict = false;
    for (const auto& range : ranges_) {
        if (address < range.first || address > range.last)
            continue;
        if (match) {
            conflict = true;
            continue;
        }
        match = range;
    }
    if (!match)
        return {};

    const std::uint32_t span = match->last - match->first + 1;
    const std::uint32_t offset = match->mirrorSize == 0
        ? address - match->first
        : (address - match->first) % match->mirrorSize;
    return {match, offset, conflict};
}

const std::vector<DecodeRange>& AddressDecoder::ranges() const { return ranges_; }

}

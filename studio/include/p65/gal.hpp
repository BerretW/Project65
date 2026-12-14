#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace p65 {

class GalConfiguration final {
public:
    static std::string_view defaultSource() noexcept;
    static GalConfiguration parse(std::string_view source);

    void validateV11() const;
    std::array<bool, 24> simulate(std::span<const bool> pinLevels) const;
    std::string_view name() const noexcept { return name_; }
    std::string_view source() const noexcept { return source_; }

private:
    enum class Operation { Constant, Signal, Not, And, Or };
    struct Node {
        Operation operation = Operation::Constant;
        std::string signal;
        bool value = false;
        std::size_t left = 0;
        std::size_t right = 0;
        std::uint8_t depth = 1;
    };
    struct Pin {
        unsigned number = 0;
        std::string signal;
        bool inverted = false;
    };

    std::string source_;
    std::string name_;
    std::string device_;
    std::vector<Node> nodes_;
    std::unordered_map<std::string, std::size_t> equations_;
    std::vector<Pin> pins_;
};

}

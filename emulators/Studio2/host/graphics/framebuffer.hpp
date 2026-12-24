#pragma once

#include <cstdint>
#include <vector>

namespace studio2 {

enum class PixelFormat : std::uint8_t { Indexed8, Rgba8888 };

class Framebuffer {
public:
    Framebuffer(std::uint32_t width, std::uint32_t height, PixelFormat format);
    std::uint32_t width() const;
    std::uint32_t height() const;
    PixelFormat format() const;
    std::uint8_t* data();
    const std::uint8_t* data() const;
    std::size_t size() const;

private:
    std::uint32_t width_;
    std::uint32_t height_;
    PixelFormat format_;
    std::vector<std::uint8_t> data_;
};

}

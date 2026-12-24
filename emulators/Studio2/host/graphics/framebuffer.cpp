#include "framebuffer.hpp"

namespace studio2 {

Framebuffer::Framebuffer(std::uint32_t width, std::uint32_t height, PixelFormat format)
    : width_(width), height_(height), format_(format),
      data_(std::size_t(width) * height *
            (format == PixelFormat::Rgba8888 ? 4 : 1), 0) {}

std::uint32_t Framebuffer::width() const { return width_; }
std::uint32_t Framebuffer::height() const { return height_; }
PixelFormat Framebuffer::format() const { return format_; }
std::uint8_t* Framebuffer::data() { return data_.data(); }
const std::uint8_t* Framebuffer::data() const { return data_.data(); }
std::size_t Framebuffer::size() const { return data_.size(); }

}

#pragma once

#include "p65/pga_sd_service.hpp"

#include <cstdint>
#include <memory>
#include <span>
#include <string>
#include <string_view>

namespace p65 {

struct PgaFatEntry {
    std::uint8_t attributes = 0;
    std::uint32_t size = 0;
    std::string name;
};

class PgaFatVolume {
public:
    enum class OpenMode { Read, Create, Append };
    explicit PgaFatVolume(PgaSdImage& image);
    ~PgaFatVolume();
    PgaFatVolume(const PgaFatVolume&) = delete;
    PgaFatVolume& operator=(const PgaFatVolume&) = delete;

    std::uint8_t format(bool fat32 = false);
    std::uint8_t mount(bool& unsupported);
    std::uint8_t unmount();
    void discard();
    std::uint8_t open(std::string_view path, OpenMode mode);
    std::uint8_t close();
    std::uint8_t sync();
    std::uint8_t read(std::span<std::uint8_t> data, std::uint16_t& count, bool& eof);
    std::uint8_t write(std::span<const std::uint8_t> data, std::uint16_t& count);
    std::uint8_t seek(std::uint32_t offset);
    std::uint8_t unlink(std::string_view path);
    std::uint8_t mkdir(std::string_view path);
    std::uint8_t rename(std::string_view source, std::string_view destination);
    std::uint32_t fileSize() const;
    std::uint32_t filePosition() const;
    std::uint8_t stat(std::string_view path, PgaFatEntry& entry);
    std::uint8_t openDirectory(std::string_view path);
    std::uint8_t nextDirectory(PgaFatEntry& entry, bool& end);
    std::uint8_t closeDirectory();
    bool fileOpen() const;
    bool directoryOpen() const;

private:
    struct State;
    std::unique_ptr<State> state_;
};

}

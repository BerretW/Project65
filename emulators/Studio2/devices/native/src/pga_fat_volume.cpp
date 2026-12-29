#include "pga_fat_volume.hpp"

#include "ff.h"
#include "diskio.h"

#include <array>
#include <limits>
#include <mutex>
#include <new>
#include <stdexcept>

namespace {
std::mutex fatMutex;
std::array<p65::PgaSdImage*, FF_VOLUMES> disks{};

p65::PgaSdImage* disk(BYTE drive) {
    return drive < disks.size() ? disks[drive] : nullptr;
}

bool portableName(std::string_view name) {
    const auto dot = name.find('.');
    const auto base = name.substr(0, dot);
    const auto ext = dot == std::string_view::npos ? std::string_view{} : name.substr(dot+1);
    constexpr std::string_view allowed =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-$~!#%&'()@^`{}";
    return !base.empty() && base.size() <= 12 && ext.size() <= 3 &&
        (dot == std::string_view::npos || !ext.empty()) &&
        base.find_first_not_of(allowed) == std::string_view::npos &&
        ext.find_first_not_of(allowed) == std::string_view::npos;
}
p65::PgaFatEntry entry(const FILINFO& info) {
    const char* name = portableName(info.fname) || !info.altname[0] ? info.fname : info.altname;
    return {info.fattrib, static_cast<std::uint32_t>(info.fsize), name};
}
}

extern "C" DSTATUS disk_initialize(BYTE drive) {
    return disk(drive) ? 0 : STA_NOINIT;
}

extern "C" DSTATUS disk_status(BYTE drive) {
    return disk(drive) ? 0 : STA_NOINIT;
}

extern "C" DRESULT disk_read(BYTE drive, BYTE* bytes, LBA_t sector, UINT count) {
    auto* image = disk(drive);
    if (!image) return RES_NOTRDY;
    if (!bytes || !count || count > (std::numeric_limits<std::size_t>::max)() / 512)
        return RES_PARERR;
    return image->read(sector, std::span(bytes, std::size_t{count} * 512))
        ? RES_OK : RES_PARERR;
}

extern "C" DRESULT disk_write(BYTE drive, const BYTE* bytes, LBA_t sector, UINT count) {
    auto* image = disk(drive);
    if (!image) return RES_NOTRDY;
    if (!bytes || !count || count > (std::numeric_limits<std::size_t>::max)() / 512)
        return RES_PARERR;
    try {
        return image->write(sector, std::span(bytes, std::size_t{count} * 512))
            ? RES_OK : RES_PARERR;
    } catch (const std::bad_alloc&) {
        return RES_ERROR;
    }
}

extern "C" DRESULT disk_ioctl(BYTE drive, BYTE command, void* data) {
    auto* image = disk(drive);
    if (!image) return RES_NOTRDY;
    if (command == CTRL_SYNC) return RES_OK;
    if (!data) return RES_PARERR;
    if (command == GET_SECTOR_COUNT) {
        *static_cast<LBA_t*>(data) = image->sectorCount();
        return RES_OK;
    }
    if (command == GET_SECTOR_SIZE) {
        *static_cast<WORD*>(data) = 512;
        return RES_OK;
    }
    if (command == GET_BLOCK_SIZE) {
        *static_cast<DWORD*>(data) = 1;
        return RES_OK;
    }
    return RES_PARERR;
}

namespace p65 {
struct PgaFatVolume::State {
    FATFS fs{};
    FIL file{};
    DIR directory{};
    unsigned slot = 0;
    bool mounted = false, fileOpen = false, directoryOpen = false;
    std::string drive() const { return std::to_string(slot) + ":"; }
    std::string path(std::string_view value) const { return drive() + std::string(value); }
};

PgaFatVolume::PgaFatVolume(PgaSdImage& image) : state_(std::make_unique<State>()) {
    std::lock_guard lock(fatMutex);
    for (unsigned i = 0; i < disks.size(); ++i) {
        if (!disks[i]) {
            disks[i] = &image;
            state_->slot = i;
            return;
        }
    }
    throw std::runtime_error("No FatFs volume slot available");
}

PgaFatVolume::~PgaFatVolume() {
    std::lock_guard lock(fatMutex);
    f_mount(nullptr, state_->drive().c_str(), 0);
    disks[state_->slot] = nullptr;
}

std::uint8_t PgaFatVolume::format(bool fat32) {
    std::lock_guard lock(fatMutex);
    if (state_->mounted) return FR_LOCKED;
    std::array<std::uint8_t, 512> work{};
    const MKFS_PARM options{static_cast<BYTE>((fat32 ? FM_FAT32 : FM_FAT | FM_FAT32) | FM_SFD), 0, 0, 0, 0};
    return f_mkfs(state_->drive().c_str(), &options, work.data(), work.size());
}

std::uint8_t PgaFatVolume::mount(bool& unsupported) {
    std::lock_guard lock(fatMutex);
    unsupported = false;
    const auto result = f_mount(&state_->fs, state_->drive().c_str(), 1);
    if (result != FR_OK) {
        f_mount(nullptr, state_->drive().c_str(), 0);
        return result;
    }
    if (state_->fs.fs_type != FS_FAT16 && state_->fs.fs_type != FS_FAT32) {
        unsupported = true;
        f_mount(nullptr, state_->drive().c_str(), 0);
        return FR_OK;
    }
    state_->mounted = true;
    return FR_OK;
}

std::uint8_t PgaFatVolume::unmount() {
    std::lock_guard lock(fatMutex);
    if (state_->fileOpen) {
        auto result = f_sync(&state_->file);
        if (result != FR_OK) return result;
        result = f_close(&state_->file);
        if (result != FR_OK) return result;
        state_->fileOpen = false;
    }
    if (state_->directoryOpen) {
        const auto result = f_closedir(&state_->directory);
        if (result != FR_OK) return result;
        state_->directoryOpen = false;
    }
    const auto result = f_mount(nullptr, state_->drive().c_str(), 0);
    if (result == FR_OK) state_->mounted = false;
    return result;
}

void PgaFatVolume::discard() {
    std::lock_guard lock(fatMutex);
    f_mount(nullptr, state_->drive().c_str(), 0);
    state_->mounted = state_->fileOpen = state_->directoryOpen = false;
}

std::uint8_t PgaFatVolume::open(std::string_view path, OpenMode mode) {
    std::lock_guard lock(fatMutex);
    const BYTE flags = mode == OpenMode::Read ? FA_READ :
        static_cast<BYTE>(FA_WRITE | (mode == OpenMode::Create ? FA_CREATE_NEW : FA_OPEN_APPEND));
    const auto result = f_open(&state_->file, state_->path(path).c_str(), flags);
    if (result == FR_OK) state_->fileOpen = true;
    return result;
}

std::uint8_t PgaFatVolume::close() {
    std::lock_guard lock(fatMutex);
    auto result = f_sync(&state_->file);
    if (result == FR_OK) result = f_close(&state_->file);
    if (result == FR_OK) state_->fileOpen = false;
    return result;
}

std::uint8_t PgaFatVolume::sync() {
    std::lock_guard lock(fatMutex);
    return f_sync(&state_->file);
}

std::uint8_t PgaFatVolume::read(std::span<std::uint8_t> data, std::uint16_t& count, bool& eof) {
    std::lock_guard lock(fatMutex);
    UINT transferred = 0;
    const auto result = f_read(&state_->file, data.data(), static_cast<UINT>(data.size()), &transferred);
    count = static_cast<std::uint16_t>(transferred);
    eof = result == FR_OK && f_eof(&state_->file);
    return result;
}

std::uint8_t PgaFatVolume::write(std::span<const std::uint8_t> data, std::uint16_t& count) {
    std::lock_guard lock(fatMutex);
    UINT transferred = 0;
    const auto result = f_write(&state_->file, data.data(), static_cast<UINT>(data.size()), &transferred);
    count = static_cast<std::uint16_t>(transferred);
    return result;
}

std::uint8_t PgaFatVolume::seek(std::uint32_t offset) {
    std::lock_guard lock(fatMutex);
    return f_lseek(&state_->file, offset);
}

std::uint8_t PgaFatVolume::unlink(std::string_view path) {
    std::lock_guard lock(fatMutex);
    return f_unlink(state_->path(path).c_str());
}

std::uint8_t PgaFatVolume::mkdir(std::string_view path) {
    std::lock_guard lock(fatMutex);
    return f_mkdir(state_->path(path).c_str());
}

std::uint8_t PgaFatVolume::rename(std::string_view source, std::string_view destination) {
    std::lock_guard lock(fatMutex);
    return f_rename(state_->path(source).c_str(), state_->path(destination).c_str());
}

std::uint32_t PgaFatVolume::fileSize() const { return f_size(&state_->file); }
std::uint32_t PgaFatVolume::filePosition() const { return f_tell(&state_->file); }
bool PgaFatVolume::fileOpen() const { return state_->fileOpen; }
bool PgaFatVolume::directoryOpen() const { return state_->directoryOpen; }

std::uint8_t PgaFatVolume::stat(std::string_view path, PgaFatEntry& value) {
    std::lock_guard lock(fatMutex);
    FILINFO info{};
    const auto result = f_stat(state_->path(path).c_str(), &info);
    if (result == FR_OK) value = entry(info);
    return result;
}

std::uint8_t PgaFatVolume::openDirectory(std::string_view path) {
    std::lock_guard lock(fatMutex);
    const auto result = f_opendir(&state_->directory, state_->path(path).c_str());
    if (result == FR_OK) state_->directoryOpen = true;
    return result;
}

std::uint8_t PgaFatVolume::nextDirectory(PgaFatEntry& value, bool& end) {
    std::lock_guard lock(fatMutex);
    FILINFO info{};
    const auto result = f_readdir(&state_->directory, &info);
    end = result == FR_OK && !info.fname[0];
    if (result == FR_OK && !end) value = entry(info);
    return result;
}

std::uint8_t PgaFatVolume::closeDirectory() {
    std::lock_guard lock(fatMutex);
    const auto result = f_closedir(&state_->directory);
    if (result == FR_OK) state_->directoryOpen = false;
    return result;
}
}

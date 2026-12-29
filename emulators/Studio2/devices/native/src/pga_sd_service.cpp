#include "p65/pga_sd_service.hpp"
#include "pga_fat_volume.hpp"

#include <algorithm>
#include <stdexcept>
#include <string_view>

namespace p65 {
namespace {
constexpr std::uint8_t malformed = 1, wrongOwner = 2, rangeError = 3, incomplete = 4;
constexpr std::uint8_t invalidPath = 5, invalidHandle = 6, ioError = 7, fatError = 8;
constexpr std::uint8_t isDirectory = 12;

std::uint16_t word(std::span<const std::uint8_t> bytes) {
    return static_cast<std::uint16_t>(bytes[0] | (std::uint16_t{bytes[1]} << 8));
}

std::uint32_t dword(std::span<const std::uint8_t> bytes) {
    return word(bytes) | (std::uint32_t{word(bytes.subspan(2))} << 16);
}

bool validPath(std::span<const std::uint8_t> path, bool rootAllowed) {
    if (path.empty() || path.size() > 96 || path[0] != '/') return false;
    if (path.size() == 1) return rootAllowed;
    std::size_t base = 0, ext = 0;
    bool dot = false;
    for (std::size_t i = 1; i <= path.size(); ++i) {
        const auto c = i == path.size() ? '/' : path[i];
        if (c == '/') {
            if (!base || base > 12 || ext > 3 || (dot && !ext)) return false;
            base = ext = 0;
            dot = false;
        } else if (c == '.') {
            if (dot || !base) return false;
            dot = true;
        } else {
            const bool allowed = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                (c >= '0' && c <= '9') ||
                std::string_view("_-$~!#%&'()@^`{}").find(static_cast<char>(c)) != std::string_view::npos;
            if (!allowed) return false;
            if (dot) ++ext; else ++base;
        }
    }
    return true;
}
}

PgaSdImage::PgaSdImage(std::uint32_t sectorCount) : sectorCount_(sectorCount) {
    if (!sectorCount)
        throw std::invalid_argument("SD image must contain at least one sector");
}

bool PgaSdImage::inRange(std::uint32_t lba, std::size_t bytes) const {
    return bytes != 0 && bytes % sectorSize == 0 &&
           lba < sectorCount_ && bytes / sectorSize <= sectorCount_ - lba;
}

bool PgaSdImage::read(std::uint32_t lba, std::span<std::uint8_t> bytes) const {
    if (!inRange(lba, bytes.size())) return false;
    for (std::size_t offset = 0; offset < bytes.size(); offset += sectorSize, ++lba) {
        const auto found = sectors_.find(lba);
        auto dest = bytes.subspan(offset, sectorSize);
        if (found == sectors_.end()) std::fill(dest.begin(), dest.end(), 0);
        else std::copy(found->second.begin(), found->second.end(), dest.begin());
    }
    return true;
}

bool PgaSdImage::write(std::uint32_t lba, std::span<const std::uint8_t> bytes) {
    if (!inRange(lba, bytes.size())) return false;
    for (std::size_t offset = 0; offset < bytes.size(); offset += sectorSize, ++lba) {
        auto& sector = sectors_[lba];
        std::copy_n(bytes.begin() + offset, sectorSize, sector.begin());
    }
    return true;
}

PgaSdService::PgaSdService(std::uint32_t sectorCount) : image_(sectorCount) {}
PgaSdService::~PgaSdService() = default;

void PgaSdService::reset() {
    volume_.reset();
    phase_ = Phase::Idle;
    owner_ = Owner::None;
    uploading_ = rejected_ = malformed_ = false;
    request_.clear();
    coverage_.reset();
    error_ = data_ = flags_ = fatResult_ = 0;
    fileAccess_ = FileAccess::None;
    length_ = count_ = cursor_ = 0;
}

std::uint8_t PgaSdService::response(std::uint8_t bank) const {
    if (bank == 4)
        return static_cast<std::uint8_t>(static_cast<std::uint8_t>(phase_) |
               (static_cast<std::uint8_t>(owner_) << 2) | (rejected_ ? 0x80 : 0));
    if (bank == 5) return error_;
    if (bank == 6) return data_;
    return 0;
}

std::uint8_t PgaSdService::metadata(std::uint8_t index) const {
    switch (index) {
    case 0: return static_cast<std::uint8_t>(length_);
    case 1: return static_cast<std::uint8_t>(length_ >> 8);
    case 2: return static_cast<std::uint8_t>(count_);
    case 3: return static_cast<std::uint8_t>(count_ >> 8);
    case 4: return flags_;
    case 5: return fatResult_;
    default: return 0;
    }
}

void PgaSdService::submit(std::uint8_t opcode, std::span<const std::uint8_t> payload) {
    if (phase_ == Phase::Done || phase_ == Phase::Error) {
        if (opcode == 0 && payload.empty()) {
            phase_ = Phase::Idle;
            rejected_ = false;
            error_ = data_ = flags_ = fatResult_ = 0;
        } else if (opcode == 1 && payload.size() == 2 && word(payload) < length_) {
            cursor_ = word(payload);
            data_ = buffer_[cursor_];
        } else if (opcode == 2 && payload.empty() && cursor_ + 1 < length_) {
            data_ = buffer_[++cursor_];
        } else if (opcode == 3 && payload.size() == 1 && payload[0] <= 6) {
            data_ = metadata(payload[0]);
        } else {
            rejected_ = true;
        }
        return;
    }
    if (phase_ == Phase::Busy) {
        rejected_ = true;
        return;
    }
    opcode_ = opcode;
    malformed_ = payload.size() > 130;
    request_.clear();
    if (!malformed_)
        request_.assign(payload.begin(), payload.end());
    phase_ = Phase::Busy;
}

void PgaSdService::poll() {
    if (phase_ != Phase::Busy) return;
    error_ = data_ = 0;
    length_ = count_ = cursor_ = 0;
    error_ = malformed_ ? malformed : execute();
    phase_ = error_ ? Phase::Error : Phase::Done;
    if (length_)
        data_ = buffer_[0];
}

std::uint8_t PgaSdService::execute() {
    const std::span<const std::uint8_t> payload(request_);
    const auto fatStatus = [this](std::uint8_t result) -> std::uint8_t {
        fatResult_ = result;
        if (!result) return 0;
        if (result == 1 || result == 3) {
            volume_->discard();
            volume_.reset();
            owner_ = Owner::None;
            fileAccess_ = FileAccess::None;
            uploading_ = false;
            return ioError;
        }
        return fatError;
    };
    const auto capacity = [this] {
        for (unsigned i = 0; i < 4; ++i)
            buffer_[i] = static_cast<std::uint8_t>(image_.sectorCount() >> (8 * i));
        length_ = 4;
    };
    const auto record = [this](const PgaFatEntry& entry) {
        buffer_[0] = entry.attributes;
        for (unsigned i = 0; i < 4; ++i)
            buffer_[1 + i] = static_cast<std::uint8_t>(entry.size >> (8 * i));
        std::copy(entry.name.begin(), entry.name.end(), buffer_.begin() + 5);
        length_ = static_cast<std::uint16_t>(5 + entry.name.size());
    };
    switch (opcode_) {
    case 16:
    case 17:
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::None) return wrongOwner;
        if (opcode_ == 17) owner_ = Owner::Raw;
        capacity();
        return 0;
    case 18:
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::Raw) return wrongOwner;
        owner_ = Owner::None;
        uploading_ = false;
        coverage_.reset();
        return 0;
    case 19:
    case 20: {
        if (payload.size() != 4) return malformed;
        if (owner_ != Owner::Raw) return wrongOwner;
        const auto lba = dword(payload);
        if (lba >= image_.sectorCount()) return rangeError;
        if (opcode_ == 20) {
            if (!uploading_ || !coverage_.all()) return incomplete;
            uploading_ = false;
            if (!image_.write(lba, buffer_)) return rangeError;
        } else {
            uploading_ = false;
            if (!image_.read(lba, buffer_)) return rangeError;
            length_ = sectorSize;
        }
        count_ = sectorSize;
        return 0;
    }
    case 24:
        if (!payload.empty()) return malformed;
        if (owner_ == Owner::None) return wrongOwner;
        coverage_.reset();
        uploading_ = true;
        return 0;
    case 25: {
        if (payload.size() < 3) return malformed;
        if (owner_ == Owner::None) return wrongOwner;
        if (!uploading_) return incomplete;
        const auto offset = word(payload);
        const auto size = payload.size() - 2;
        if (offset > sectorSize || size > sectorSize - offset) return rangeError;
        std::copy(payload.begin() + 2, payload.end(), buffer_.begin() + offset);
        for (std::size_t i = offset; i < offset + size; ++i)
            coverage_.set(i);
        return 0;
    }
    case 32: {
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::None) return wrongOwner;
        try {
            volume_ = std::make_unique<PgaFatVolume>(image_);
        } catch (const std::runtime_error&) {
            return ioError;
        }
        bool unsupported = false;
        const auto result = volume_->mount(unsupported);
        if (result) {
            const auto error = fatStatus(result);
            volume_.reset();
            return error;
        }
        if (unsupported) {
            volume_.reset();
            return 9;
        }
        owner_ = Owner::File;
        capacity();
        return 0;
    }
    case 33: {
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::File) return wrongOwner;
        const auto result = fatStatus(volume_->unmount());
        if (result) return result;
        owner_ = Owner::None;
        fileAccess_ = FileAccess::None;
        uploading_ = false;
        volume_.reset();
        return 0;
    }
    case 34: case 35: case 36: {
        if (owner_ != Owner::File) return wrongOwner;
        if (!validPath(payload, false)) return invalidPath;
        if (volume_->fileOpen()) return invalidHandle;
        const auto mode = opcode_ == 34 ? PgaFatVolume::OpenMode::Read :
            opcode_ == 35 ? PgaFatVolume::OpenMode::Create : PgaFatVolume::OpenMode::Append;
        const auto result = fatStatus(volume_->open(
            std::string_view(reinterpret_cast<const char*>(payload.data()), payload.size()), mode));
        if (result) return result;
        fileAccess_ = opcode_ == 34 ? FileAccess::Read : opcode_ == 35 ? FileAccess::Write : FileAccess::Append;
        uploading_ = false;
        return 0;
    }
    case 37: case 38: {
        if (payload.size() != 2) return malformed;
        if (owner_ != Owner::File) return wrongOwner;
        if (!volume_->fileOpen() || (opcode_ == 37 && fileAccess_ != FileAccess::Read) ||
            (opcode_ == 38 && fileAccess_ == FileAccess::Read)) return invalidHandle;
        const auto size = word(payload);
        if (!size || size > sectorSize) return rangeError;
        if (opcode_ == 37) {
            uploading_ = false;
            bool eof = false;
            const auto result = fatStatus(volume_->read(std::span(buffer_).first(size), count_, eof));
            if (result) return result;
            length_ = count_;
            flags_ = eof ? 1 : 0;
            return 0;
        }
        if (!uploading_) return incomplete;
        for (std::size_t i = 0; i < size; ++i)
            if (!coverage_.test(i)) return incomplete;
        uploading_ = false;
        const auto result = fatStatus(volume_->write(std::span(buffer_).first(size), count_));
        if (result) return result;
        return count_ == size ? 0 : count_ ? 11 : 10;
    }
    case 39: {
        if (payload.size() != 4) return malformed;
        if (owner_ != Owner::File) return wrongOwner;
        if (!volume_->fileOpen()) return invalidHandle;
        const auto offset = dword(payload);
        if (offset > volume_->fileSize() ||
            (fileAccess_ == FileAccess::Append && offset != volume_->fileSize())) return rangeError;
        return fatStatus(volume_->seek(offset));
    }
    case 40: case 41:
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::File) return wrongOwner;
        if (!volume_->fileOpen()) return invalidHandle;
        if (opcode_ == 40) return fatStatus(volume_->sync());
        if (const auto result = fatStatus(volume_->close())) return result;
        fileAccess_ = FileAccess::None;
        uploading_ = false;
        return 0;
    case 42: case 43: {
        if (owner_ != Owner::File) return wrongOwner;
        if (!validPath(payload, opcode_ == 43)) return invalidPath;
        const auto path = std::string_view(reinterpret_cast<const char*>(payload.data()), payload.size());
        if (opcode_ == 43) {
            if (volume_->directoryOpen()) return invalidHandle;
            return fatStatus(volume_->openDirectory(path));
        }
        PgaFatEntry entry;
        const auto result = fatStatus(volume_->stat(path, entry));
        uploading_ = false;
        if (!result) record(entry);
        return result;
    }
    case 44: {
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::File) return wrongOwner;
        if (!volume_->directoryOpen()) return invalidHandle;
        PgaFatEntry entry;
        bool end = false;
        const auto result = fatStatus(volume_->nextDirectory(entry, end));
        uploading_ = false;
        if (result) return result;
        if (end) flags_ = 2; else record(entry);
        return 0;
    }
    case 45:
        if (!payload.empty()) return malformed;
        if (owner_ != Owner::File) return wrongOwner;
        if (!volume_->directoryOpen()) return invalidHandle;
        return fatStatus(volume_->closeDirectory());
    case 46: {
        if (owner_ != Owner::File) return wrongOwner;
        if (!validPath(payload, false)) return invalidPath;
        if (volume_->fileOpen() || volume_->directoryOpen()) return invalidHandle;
        const auto path = std::string_view(reinterpret_cast<const char*>(payload.data()), payload.size());
        PgaFatEntry entry;
        const auto result = fatStatus(volume_->stat(path, entry));
        if (result) return result;
        if (entry.attributes & 0x10) return isDirectory;
        uploading_ = false;
        return fatStatus(volume_->unlink(path));
    }
    case 48: case 49: {
        if (owner_ != Owner::File) return wrongOwner;
        if (!validPath(payload, false)) return invalidPath;
        if (volume_->fileOpen() || volume_->directoryOpen()) return invalidHandle;
        const auto path = std::string_view(reinterpret_cast<const char*>(payload.data()), payload.size());
        uploading_ = false;
        if (opcode_ == 48) return fatStatus(volume_->mkdir(path));
        PgaFatEntry entry;
        const auto result = fatStatus(volume_->stat(path, entry));
        if (result) return result;
        if (!(entry.attributes & 0x10)) return invalidPath;
        return fatStatus(volume_->unlink(path));
    }
    case 47: {
        if (owner_ != Owner::File) return wrongOwner;
        if (volume_->fileOpen() || volume_->directoryOpen()) return invalidHandle;
        const auto sep = std::find(payload.begin(), payload.end(), 0);
        if (sep == payload.end()) return invalidPath;
        const auto oldBytes = payload.first(static_cast<std::size_t>(sep - payload.begin()));
        const auto newBytes = payload.subspan(oldBytes.size() + 1);
        if (!validPath(oldBytes, false) || !validPath(newBytes, false)) return invalidPath;
        const std::string_view source(reinterpret_cast<const char*>(oldBytes.data()), oldBytes.size());
        const std::string_view destination(reinterpret_cast<const char*>(newBytes.data()), newBytes.size());
        PgaFatEntry entry;
        const auto oldResult = volume_->stat(source, entry);
        if (oldResult) return fatStatus(oldResult);
        if (entry.attributes & 0x10) return isDirectory;
        if (entry.attributes & 1) return fatStatus(7);
        const auto newResult = volume_->stat(destination, entry);
        if (!newResult) return fatStatus(8);
        if (newResult != 4) return fatStatus(newResult);
        uploading_ = false;
        return fatStatus(volume_->rename(source, destination));
    }
    default:
        return malformed;
    }
}

void PgaSdPacketDecoder::begin() {
    if (active())
        throw std::logic_error("SD packet already in progress");
    state_ = State::Opcode;
    received_ = 0;
}

void PgaSdPacketDecoder::reset() {
    state_ = State::Idle;
    received_ = 0;
}

bool PgaSdPacketDecoder::active() const {
    return state_ != State::Idle;
}

bool PgaSdPacketDecoder::receive(std::uint8_t byte, PgaSdService& service) {
    switch (state_) {
    case State::Idle:
        throw std::logic_error("No SD packet in progress");
    case State::Opcode:
        opcode_ = byte;
        state_ = State::Length;
        return false;
    case State::Length:
        length_ = byte;
        if (length_) {
            state_ = State::Payload;
            return false;
        }
        break;
    case State::Payload:
        payload_[received_++] = byte;
        if (received_ != length_)
            return false;
        break;
    }
    if (!intercept || intercept(opcode_, std::span(payload_).first(received_)))
        service.submit(opcode_, std::span(payload_).first(received_));
    reset();
    return true;
}

}

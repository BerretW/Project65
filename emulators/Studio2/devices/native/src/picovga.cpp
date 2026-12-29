#include "p65/picovga.hpp"
#include "picovga_font.hpp"

#include <algorithm>
#include <stdexcept>

namespace p65 {

BoardPicoVga::BoardPicoVga() { reset(); }
void BoardPicoVga::initializePgaPalette() {
    static constexpr std::array<std::uint16_t, 8> colors{
        0x000, 0x700, 0x070, 0x770, 0x007, 0x707, 0x077, 0x777};
    for (auto& palette : pgaPalette_) {
        std::copy(colors.begin(), colors.end(), palette.begin());
        for (std::uint16_t shade = 0; shade < 8; ++shade) {
            const auto level = static_cast<std::uint16_t>(shade);
            palette[shade + 8] = static_cast<std::uint16_t>((level << 8) | (level << 4) | level);
        }
    }
}
void BoardPicoVga::reset() {
    characters.fill(' '); attributes.fill(2); characters80.fill(' '); attributes80.fill(2);
    std::fill(sprites.begin(), sprites.end(), BoardPicoSprite{});
    for (auto& sprite : sprites) sprite.width = sprite.height = 16;
    address = 0; x = y = 0; color = 2; control = 5; colorMemory = false;
    opcode_.reset(); spriteEvent_.reset(); packet_.clear(); started_ = std::chrono::steady_clock::now();
    sdEscape_ = false; responseBank_ = 0; sdDecoder_.reset();
    initializePgaPalette();
    spritePalettes_.fill(0);
    pgaStagedScrollX_.fill(0); pgaStagedScrollY_.fill(0);
    pgaScrollX_.fill(0); pgaScrollY_.fill(0);
    pgaStagedConfig_.fill(0); pgaConfig_.fill(0);
    pgaCursor_ = 0; pgaTarget_ = pgaGroup_ = pgaOpcode_ = pgaPacketLength_ = 0;
    pgaPacketPosition_ = pgaPalettePosition_ = pgaStatus_ = pgaResult_ = 0;
    pgaResponseBank_ = pgaTextPalette_ = 0;
    apiEcho_ = 0xa6; windowRegister_ = 0;
    pgaTransformStatus_ = pgaCollisionResult_ = 0;
    pgaGraphicsEnabled_ = pgaEscapePending_ = false;
    pgaPacketState_ = ExtendedPacketState::Idle;
    cache_.reset();
    if (sd_) sd_->reset();
}
void BoardPicoVga::enablePgaSd(std::uint32_t sectorCount) {
    attachPgaSd(std::make_unique<PgaSdService>(sectorCount));
}
void BoardPicoVga::attachPgaSd(std::unique_ptr<PgaSdService> service) {
    if (!service) throw std::invalid_argument("PGA SD service is required");
    sd_ = std::move(service);
    sdEscape_ = false; responseBank_ = 0; sdDecoder_.reset();
    opcode_.reset(); packet_.clear();
    cache_.reset();
}
void BoardPicoVga::tick() {
    if (!sd_) return;
    sd_->poll();
    cache_.step([this](std::uint8_t reg, std::uint8_t value) { apply(reg, value); },
        [this] { return liveResponse(); });
}
void BoardPicoVga::injectSdFault(SdFault fault, std::uint8_t opcode) {
    fault_ = {fault, opcode};
    sdDecoder_.intercept = [this](std::uint8_t actual, std::span<std::uint8_t> payload) {
        if (!fault_ || fault_->second != actual) return true;
        const auto kind = fault_->first;
        fault_.reset();
        if (kind == SdFault::Reset) {
            reset();
            return false;
        }
        if (payload.size() >= 2 && payload[0] > 1) --payload[0];
        return true;
    };
}
void BoardPicoVga::apply(std::uint8_t reg, std::uint8_t value) {
    if (reg == 0) put(value);
    else writeLogical(reg, value);
}
void BoardPicoVga::writeLogical(std::uint8_t reg, std::uint8_t value) {
    if (reg == 14) {
        if (value <= 11 || (value == 12 && text80Supported)) {
            pgaResponseBank_ = value;
            responseBank_ = value;
        }
    } else if (reg == 15) {
        if (value < 16) pgaTextPalette_ = value;
        else if (value >= 0xf0 && value <= 0xf2 && cache_.fence) {
            if (sd_) cache_.acknowledgeFence(value, liveResponse());
            else apiEcho_ = value == 0xf2 ? 0xa6 : value;
        }
    }
}
std::uint8_t BoardPicoVga::readLogical(std::uint8_t reg) const {
    if (reg == 14) return sd_ ? cache_.response() : liveResponse();
    if (reg == 15) return sd_ ? cache_.id() : cache_.fence ? apiEcho_ : 0xa5;
    return 0xff;
}
std::uint8_t BoardPicoVga::liveResponse() const {
    const auto bank = sd_ ? responseBank_ : pgaResponseBank_;
    if (sd_ && bank >= 4 && bank <= 6) return sd_->response(bank);
    switch (bank) {
    case 0: return 255;
    case 1: return pgaStatus_;
    case 2: return pgaResult_;
    case 3: return 0;
    case 9: return 83;
    case 10: return pgaTransformStatus_;
    case 11: return pgaCollisionResult_;
    case 12: return text80Supported ? 0xc8 : 0xff;
    default: return 0xff;
    }
}
bool BoardPicoVga::cursorVisible() const {
    const auto us = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now() - started_).count();
    return (us / 266667) % 2 == 1;
}
void BoardPicoVga::setSpriteProtocol(bool enabled) {
    if (spriteProtocol != enabled) {
        spriteProtocol = enabled; opcode_.reset(); spriteEvent_.reset(); packet_.clear();
        std::fill(sprites.begin(), sprites.end(), BoardPicoSprite{});
        for (auto& sprite : sprites) sprite.width = sprite.height = 16;
        sdEscape_ = false;
    }
}
bool BoardPicoVga::editCell(std::size_t i, std::uint8_t ch, std::uint8_t attr) {
    if (i >= activeCharacters().size()) return false;
    activeCharacters()[i] = ch; activeAttributes()[i] = attr; return true;
}
std::uint8_t BoardPicoVga::pgaTileMapByte(std::size_t layer, std::size_t offset) const {
    return layer < 2 && offset < pgaTileMapBytes
        ? pgaTileMaps_[layer * pgaTileMapBytes + offset] : 0xff;
}
std::uint8_t BoardPicoVga::pgaTilesetByte(std::size_t offset) const {
    return offset < pgaTileset_.size() ? pgaTileset_[offset] : 0xff;
}
std::uint8_t BoardPicoVga::pgaBitmapByte(std::size_t offset) const {
    return offset < pgaBitmap_.size() ? pgaBitmap_[offset] : 0xff;
}
std::uint8_t* BoardPicoVga::pgaTarget(std::uint8_t target, std::size_t& size) {
    switch (target) {
    case 0:
        size = pgaStagedConfig_[0] == 1 ? 320 * 240 * 2
            : pgaStagedConfig_[0] == 2 ? pgaBitmap_.size() : 0;
        return pgaBitmap_.data();
    case 1: case 2:
        size = pgaTileMapBytes;
        return pgaTileMaps_.data() + (target - 1) * pgaTileMapBytes;
    case 3: size = pgaTileset_.size(); return pgaTileset_.data();
    default: size = 0; return nullptr;
    }
}
const std::uint8_t* BoardPicoVga::pgaTarget(std::uint8_t target, std::size_t& size) const {
    switch (target) {
    case 0:
        size = pgaStagedConfig_[0] == 1 ? 320 * 240 * 2
            : pgaStagedConfig_[0] == 2 ? pgaBitmap_.size() : 0;
        return pgaBitmap_.data();
    case 1: case 2:
        size = pgaTileMapBytes;
        return pgaTileMaps_.data() + (target - 1) * pgaTileMapBytes;
    case 3: size = pgaTileset_.size(); return pgaTileset_.data();
    default: size = 0; return nullptr;
    }
}
std::uint8_t BoardPicoVga::attribute() const { return (color & 0x77) | ((control & 2) ? 8 : 0); }
void BoardPicoVga::clear() {
    auto chars = activeCharacters(), attrs = activeAttributes();
    std::fill(chars.begin(), chars.end(), ' ');
    std::fill(attrs.begin(), attrs.end(), color & 0x77);
    x = y = 0;
}
void BoardPicoVga::nextRow() {
    if (y < 24) { ++y; return; }
    auto chars = activeCharacters(), attrs = activeAttributes();
    auto width = columns();
    std::move(chars.begin() + width, chars.end(), chars.begin());
    std::move(attrs.begin() + width, attrs.end(), attrs.begin());
    std::fill(chars.end() - width, chars.end(), ' ');
    std::fill(attrs.end() - width, attrs.end(), static_cast<std::uint8_t>(color & 0x77));
}
void BoardPicoVga::right() { if (++x == columns()) { x = 0; nextRow(); } }
void BoardPicoVga::left() { if (x) --x; else if (y) { x = columns() - 1; --y; } }
void BoardPicoVga::advance() { if (++address >= activeCharacters().size()) address = 0; }
std::uint8_t BoardPicoVga::peek(std::uint16_t reg) const {
    const auto index = reg & 15;
    if (index >= 14) return readLogical(index);
    if (index == 3 && windowRegister_) return readLogical(windowRegister_);
    if (sd_ && index >= 8) return 0xff;
    switch (index & 7) {
    case 0: {
        const auto us = std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now() - started_).count();
        return static_cast<std::uint8_t>(0x80 | (us % 16667 >= 15238 ? 1 : 0));
    }
    case 1: return static_cast<std::uint8_t>(address);
    case 2: return ((address >> 8) & (columns() == 80 ? 7 : 3)) | (colorMemory ? 0x80 : 0);
    case 3: return address < activeCharacters().size() ? (colorMemory ? activeAttributes()[address] : activeCharacters()[address]) : 0;
    case 4: return x; case 5: return y; case 6: return color; default: return control;
    }
}
std::uint8_t BoardPicoVga::read(std::uint16_t reg) {
    auto value = peek(reg);
    if (!windowRegister_ && (!sd_ || (reg & 15) < 8) && (reg & 7) == 3) advance();
    if (sd_ && (reg & 15) >= 14) tick();
    return value;
}
void BoardPicoVga::write(std::uint16_t reg, std::uint8_t value) {
    const auto index = reg & 15;
    if (sd_) {
        if (index == 0 || index >= 14) {
            cache_.write(static_cast<std::uint8_t>(index), value);
            return;
        }
        if (index >= 8) return;
        cache_.flush([this](std::uint8_t r, std::uint8_t v) { apply(r, v); },
            [this] { return liveResponse(); });
    }
    if (index >= 14) { writeLogical(index, value); return; }
    switch (index & 7) {
    case 0: put(value); break;
    case 1: windowRegister_ = 0; address = (address & (columns() == 80 ? 0x700 : 0x300)) | value; break;
    case 2: windowRegister_ = 0; address = (address & 0xff) | ((value & (columns() == 80 ? 7 : 3)) << 8); colorMemory = value & 0x80; break;
    case 3:
        if (address < activeCharacters().size()) {
            if (colorMemory) activeAttributes()[address] = value;
            else { activeCharacters()[address] = value; activeAttributes()[address] = attribute(); }
        }
        advance(); break;
    case 4: if (value < columns()) x = value; break;
    case 5: if (value < 25) y = value; break;
    case 6: color = value; break;
    case 7: {
        const auto oldWidth = columns();
        if (value != 0x80) control = value & 0x7f;
        if (oldWidth != columns()) { address = 0; colorMemory = false; clear(); }
        else if (value & 0x80) clear();
        break;
    }
    }
}
std::optional<BoardSpriteCommand> BoardPicoVga::takeSpriteEvent() {
    auto event = spriteEvent_; spriteEvent_.reset(); return event;
}
bool BoardPicoVga::receiveSprite(std::uint8_t v) {
    if (!opcode_) { if (v != 0x1b) return false; opcode_ = std::uint8_t{0}; return true; }
    if (*opcode_ == 0) {
        if (v != 1 && v != 2 && v != 3 && v != 11 && v != 12) {
            BoardSpriteCommand e; e.opcode = v; e.status = 2; spriteEvent_ = e;
            opcode_.reset();
        } else {
            opcode_ = v;
        }
        packet_.clear(); return true;
    }
    packet_.push_back(v);
    const auto op = *opcode_;
    const std::size_t size = op == 1 ? 38 : op == 2 ? 5 : op == 3 ? 133 : op == 11 ? 4 : 2;
    if (packet_.size() == size) {
        if (op == 11) {
            BoardSpriteCommand e;
            e.opcode = op; e.sprite = packet_[0]; e.status = 1;
            spriteEvent_ = e;
            const bool idValid = packet_[0] < sprites.size();
            const bool widthValid = packet_[1] == 8 || packet_[1] == 16 || packet_[1] == 32;
            const bool heightValid = packet_[2] == 8 || packet_[2] == 16 || packet_[2] == 32;
            const bool flagsValid = packet_[3] <= 3;
            if (!idValid || !widthValid || !heightValid || !flagsValid) {
                pgaTransformStatus_ = 1;
                opcode_.reset();
                return true;
            }
            auto& sprite = sprites[packet_[0]];
            sprite.width = packet_[1]; sprite.height = packet_[2]; sprite.flip = packet_[3];
            pgaTransformStatus_ = 0;
            opcode_.reset();
            return true;
        }
        if (op == 12) {
            BoardSpriteCommand e;
            e.opcode = op; e.sprite = packet_[0]; e.status = 1;
            spriteEvent_ = e;
            pgaCollisionResult_ = 0;
            if (packet_[0] < sprites.size() && packet_[1] < sprites.size()) {
                const auto& a = sprites[packet_[0]];
                const auto& b = sprites[packet_[1]];
                if (packet_[0] != packet_[1] && a.enabled && b.enabled) {
                    const auto overlap =
                        a.x < b.x + b.width && b.x < a.x + a.width &&
                        a.y < b.y + b.height && b.y < a.y + a.height;
                    if (overlap) {
                        auto sourceIndex = [](const BoardPicoSprite& s, std::size_t dx, std::size_t dy) {
                            std::size_t sx = dx * 16 / s.width;
                            std::size_t sy = dy * 16 / s.height;
                            if ((s.flip & 1) != 0) sx = 15 - sx;
                            if ((s.flip & 2) != 0) sy = 15 - sy;
                            return sy * 16 + sx;
                        };
                        const std::uint16_t ax0 = a.x;
                        const std::uint16_t ay0 = a.y;
                        const std::uint16_t bx0 = b.x;
                        const std::uint16_t by0 = b.y;
                        const std::uint16_t x0 = ax0 > bx0 ? ax0 : bx0;
                        const std::uint16_t y0 = ay0 > by0 ? ay0 : by0;
                        const std::uint16_t ax1 = static_cast<std::uint16_t>(ax0 + a.width);
                        const std::uint16_t ay1 = static_cast<std::uint16_t>(ay0 + a.height);
                        const std::uint16_t bx1 = static_cast<std::uint16_t>(bx0 + b.width);
                        const std::uint16_t by1 = static_cast<std::uint16_t>(by0 + b.height);
                        const std::uint16_t x1 = ax1 < bx1 ? ax1 : bx1;
                        const std::uint16_t y1 = ay1 < by1 ? ay1 : by1;
                        for (std::uint16_t y = y0; y < y1 && !pgaCollisionResult_; ++y) {
                            for (std::uint16_t x = x0; x < x1; ++x) {
                                const auto ai = sourceIndex(a, x - ax0, y - ay0);
                                const auto bi = sourceIndex(b, x - bx0, y - by0);
                                auto opaque = [](const BoardPicoSprite& s, std::size_t i) {
                                    if (!s.multicolor) {
                                        const auto sx = i % 16, sy = i / 16;
                                        return (s.bitmap[sy * 2 + sx / 8] & (0x80 >> (sx % 8))) != 0;
                                    }
                                    const auto byte = s.bitmap[(i / 16) * 8 + (i % 16) / 2];
                                    const auto index = (i % 16) % 2 == 0 ? byte >> 4 : byte & 15;
                                    return index != 0;
                                };
                                if (opaque(a, ai) && opaque(b, bi)) pgaCollisionResult_ = 1;
                            }
                        }
                    }
                }
            }
            opcode_.reset();
            return true;
        }
        const auto px = std::uint16_t(packet_[1] | (packet_[2] << 8));
        const bool valid = packet_[2] <= 1
            && px < 320 && packet_[3] < 240;
        BoardSpriteCommand e;
        e.opcode = op; e.sprite = packet_[0]; e.x = px; e.y = packet_[3];
        e.color = op == 1 ? packet_[4] : 0;
        e.visible = packet_[op == 1 ? 37 : op == 2 ? 4 : 132];
        e.status = valid ? 1 : 3;
        e.bitmapLength = op == 1 ? 32 : op == 3 ? 128 : 0;
        if (e.bitmapLength) std::copy_n(packet_.begin() + (op == 1 ? 5 : 4), e.bitmapLength, e.bitmap.begin());
        spriteEvent_ = e;
        if (valid) {
            auto& s = sprites[packet_[0]]; s.x = px; s.y = packet_[3];
            s.palette = spritePalettes_[packet_[0]];
            if (op == 1) {
                s.multicolor = false; s.color = packet_[4] & 15;
                std::copy_n(packet_.begin() + 5, 32, s.bitmap.begin()); s.enabled = packet_[37] != 0;
            } else if (op == 2) s.enabled = packet_[4] != 0;
            else {
                s.multicolor = true; std::copy_n(packet_.begin() + 4, 128, s.bitmap.begin());
                s.enabled = packet_[132] != 0;
            }
        }
        opcode_.reset();
    }
    return true;
}
void BoardPicoVga::receiveExtendedByte(std::uint8_t value) {
    if (pgaPacketState_ == ExtendedPacketState::Opcode) {
        pgaOpcode_ = value;
        pgaPacketState_ = ExtendedPacketState::Length;
        return;
    }
    if (pgaPacketState_ == ExtendedPacketState::Length) {
        pgaPacketLength_ = value;
        pgaPacketPosition_ = 0;
        if (value == 0) {
            applyExtendedPacket();
            pgaPacketState_ = ExtendedPacketState::Idle;
        } else {
            pgaPacketState_ = ExtendedPacketState::Payload;
        }
        return;
    }
    if (pgaPacketState_ == ExtendedPacketState::RegisterPayload) {
        pgaPalettePacket_[pgaPalettePosition_++] = value;
        if (pgaPalettePosition_ == (pgaOpcode_ == 13 ? 2 : 1)) {
            if (pgaOpcode_ == 13) writeLogical(pgaPalettePacket_[0], pgaPalettePacket_[1]);
            else if (pgaPalettePacket_[0] >= 8 && pgaPalettePacket_[0] <= 15)
                windowRegister_ = pgaPalettePacket_[0];
            pgaPacketState_ = ExtendedPacketState::Idle;
        }
        return;
    }
    if (pgaPacketState_ == ExtendedPacketState::PalettePayload) {
        const auto expected = pgaOpcode_ == 6 ? 4 : 2;
        if (pgaPalettePosition_ < pgaPalettePacket_.size())
            pgaPalettePacket_[pgaPalettePosition_] = value;
        ++pgaPalettePosition_;
        if (pgaPalettePosition_ == expected) {
            if (pgaOpcode_ == 6 && pgaPalettePacket_[0] < 16 && pgaPalettePacket_[1] < 16
                && (pgaPalettePacket_[2] & 0x88) == 0 && (pgaPalettePacket_[3] & 0xf8) == 0) {
                pgaPalette_[pgaPalettePacket_[0]][pgaPalettePacket_[1]]
                    = static_cast<std::uint16_t>((pgaPalettePacket_[3] << 8) | pgaPalettePacket_[2]);
            } else if (pgaOpcode_ == 7 && pgaPalettePacket_[1] < 16) {
                spritePalettes_[pgaPalettePacket_[0]] = pgaPalettePacket_[1];
                sprites[pgaPalettePacket_[0]].palette = pgaPalettePacket_[1];
            } else {
                pgaStatus_ = 2;
            }
            pgaPacketState_ = ExtendedPacketState::Idle;
        }
        return;
    }
    if (pgaPacketPosition_ < pgaPacket_.size())
        pgaPacket_[pgaPacketPosition_] = value;
    ++pgaPacketPosition_;
    if (pgaPacketPosition_ == pgaPacketLength_) {
        applyExtendedPacket();
        pgaPacketState_ = ExtendedPacketState::Idle;
    }
}
void BoardPicoVga::applyExtendedPacket() {
    pgaStatus_ = 0;
    if (pgaGroup_ != 8) return;
    const auto length = pgaPacketLength_;
    const auto byteAt = [this](std::size_t index) { return pgaPacket_[index]; };
    switch (pgaOpcode_) {
    case 0:
        if (length != 3 || byteAt(0) > 2 || byteAt(1) > 63 || byteAt(2) > 1) {
            pgaStatus_ = 2;
            return;
        }
        std::copy_n(pgaPacket_.begin(), 3, pgaStagedConfig_.begin());
        break;
    case 1:
        if (length != 5 || byteAt(0) > 1) {
            pgaStatus_ = 2;
            return;
        }
        {
            const auto scrollX = static_cast<std::uint16_t>(byteAt(1) | (byteAt(2) << 8));
            const auto scrollY = static_cast<std::uint16_t>(byteAt(3) | (byteAt(4) << 8));
            if (scrollX > 511 || scrollY > 511) {
                pgaStatus_ = 2;
                return;
            }
            pgaStagedScrollX_[byteAt(0)] = scrollX;
            pgaStagedScrollY_[byteAt(0)] = scrollY;
        }
        break;
    case 2:
        if (length != 0) {
            pgaStatus_ = 2;
            return;
        }
        pgaConfig_ = pgaStagedConfig_;
        pgaScrollX_ = pgaStagedScrollX_;
        pgaScrollY_ = pgaStagedScrollY_;
        pgaGraphicsEnabled_ = pgaConfig_[0] != 0;
        break;
    case 3:
        if (length != 4 || byteAt(0) > 3) {
            pgaStatus_ = 2;
            return;
        }
        {
            const auto target = byteAt(0);
            const auto cursor = static_cast<std::uint32_t>(byteAt(1))
                | (static_cast<std::uint32_t>(byteAt(2)) << 8)
                | (static_cast<std::uint32_t>(byteAt(3)) << 16);
            std::size_t size = 0;
            pgaTarget(target, size);
            if (cursor >= size) { pgaStatus_ = 2; return; }
            pgaTarget_ = target;
            pgaCursor_ = cursor;
        }
        break;
    case 4: {
        if (length == 0 || length > 128) {
            pgaStatus_ = 2;
            return;
        }
        std::size_t size = 0;
        auto* target = pgaTarget(pgaTarget_, size);
        if (!target || (pgaTarget_ == 0 && pgaStagedConfig_[0] == 0)
            || pgaCursor_ > size || length > size - pgaCursor_
            || ((pgaTarget_ == 0 && pgaStagedConfig_[0] == 1) && ((pgaCursor_ | length) & 1))
            || ((pgaTarget_ == 1 || pgaTarget_ == 2) && ((pgaCursor_ | length) & 1))) {
            pgaStatus_ = 2;
            return;
        }
        // Each tile-map cell uses ID[7:0], then palette[3:0] and ID[9:8]
        // in bits 4/5. Bits 6/7 are reserved; reject the entire block first.
        for (std::size_t i = 0; i + 1 < length; i += 2) {
            if (((pgaTarget_ == 1 || pgaTarget_ == 2) && (byteAt(i + 1) & 0xc0)) ||
                (pgaTarget_ == 0 && pgaStagedConfig_[0] == 1 &&
                 ((byteAt(i) & 0x88) || byteAt(i + 1) > 7))) {
                pgaStatus_ = 2; return;
            }
        }
        std::copy_n(pgaPacket_.begin(), length, target + pgaCursor_);
        pgaCursor_ += length;
        break;
    }
    case 5: {
        if (length != 0) {
            pgaStatus_ = 2;
            return;
        }
        std::size_t size = 0;
        const auto* target = pgaTarget(pgaTarget_, size);
        if (!target || (pgaTarget_ == 0 && pgaStagedConfig_[0] == 0)
            || pgaCursor_ >= size) {
            pgaStatus_ = 2;
            return;
        }
        pgaResult_ = target[pgaCursor_++];
        break;
    }
    case 6:
    case 7: {
        const auto expected = pgaOpcode_ == 6 ? 6 : 10;
        if (length != expected && length != expected - 1) {
            pgaStatus_ = 2;
            return;
        }
        const auto x = static_cast<std::uint16_t>(byteAt(0) | (byteAt(1) << 8));
        const auto y = static_cast<std::uint16_t>(byteAt(2) | (byteAt(3) << 8));
        const auto width = pgaOpcode_ == 6 ? 1 : static_cast<std::uint16_t>(byteAt(4) | (byteAt(5) << 8));
        const auto height = pgaOpcode_ == 6 ? 1 : static_cast<std::uint16_t>(byteAt(6) | (byteAt(7) << 8));
        const auto colorOffset = pgaOpcode_ == 6 ? 4 : 8;
        const auto colorLength = length - colorOffset;
        const auto colorMode = pgaStagedConfig_[0];
        const auto maxWidth = colorMode == 2 ? 640u : 320u;
        const auto maxHeight = colorMode == 2 ? 480u : 240u;
        if (width == 0 || height == 0 || x >= maxWidth || y >= maxHeight
            || width > maxWidth - x || height > maxHeight - y
            || (colorMode == 0) || colorLength != (colorMode == 1 ? 2 : 1)) {
            pgaStatus_ = 2;
            return;
        }
        for (std::uint16_t row = 0; row < height; ++row) {
            for (std::uint16_t column = 0; column < width; ++column) {
                const auto offset = colorMode == 2
                    ? static_cast<std::size_t>(y + row) * 640 + x + column
                    : (static_cast<std::size_t>(y + row) * 320 + x + column) * 2;
                pgaBitmap_[offset] = byteAt(colorOffset);
                if (colorLength == 2) pgaBitmap_[offset + 1] = byteAt(colorOffset + 1);
            }
        }
        break;
    }
    default:
        pgaStatus_ = 2;
        break;
    }
}
void BoardPicoVga::put(std::uint8_t v) {
    if (sd_ && sdDecoder_.active()) {
        sdDecoder_.receive(v, *sd_);
        return;
    }
    if (pgaPacketState_ != ExtendedPacketState::Idle) {
        receiveExtendedByte(v);
        return;
    }
    // Payload bytes (including ESC) are binary, never new commands.
    if (opcode_) { receiveSprite(v); return; }
    if (pgaEscapePending_) {
        pgaEscapePending_ = false;
        if (v == 8 || v == 9 || v == 10) {
            if (v == 10 && sd_) {
                sdDecoder_.begin();
                return;
            }
            pgaGroup_ = v;
            pgaPacketState_ = ExtendedPacketState::Opcode;
            return;
        }
        if (v == 13 || v == 14) {
            pgaOpcode_ = v;
            pgaPalettePosition_ = 0;
            pgaPacketState_ = ExtendedPacketState::RegisterPayload;
            return;
        }
        if (v == 6 || v == 7) {
            pgaOpcode_ = v;
            pgaPalettePosition_ = 0;
            pgaPalettePacket_.fill(0);
            pgaPacketState_ = ExtendedPacketState::PalettePayload;
            return;
        }
        if (spriteProtocol) {
            receiveSprite(0x1b);
            receiveSprite(v);
            return;
        }
    } else if (v == 0x1b) {
        pgaEscapePending_ = true;
        return;
    }
    if (spriteProtocol && receiveSprite(v)) return;
    switch (v) {
    case 0x08: case 0x14: { left(); auto i = std::size_t(y)*columns()+x; activeCharacters()[i]=' '; activeAttributes()[i]=color&0x77; break; }
    case 0x0a: case 0x11: nextRow(); break;
    case 0x0c: case 0x93: clear(); break;
    case 0x0d: x=0; if (control&4) nextRow(); break;
    case 0x12: control|=2; break; case 0x13: x=y=0; break;
    case 0x1d: right(); break; case 0x91: if (y) --y; break;
    case 0x92: control&=~2; break; case 0x9d: left(); break;
    case 0x05: case 0x1c: case 0x1e: case 0x1f: case 0x90: case 0x9c: case 0x9e: case 0x9f: {
        const auto fg = v==0x90?0:v==0x1c?1:v==0x1e?2:v==0x9e?3:v==0x1f?4:v==0x9c?5:v==0x9f?6:7;
        color=static_cast<std::uint8_t>((color&0x70)|fg); break;
    }
    default:
        if (v>=0x80 && v<=0x87) color=(color&7)|((v&7)<<4);
        else if ((v>=0x20 && v<=0x7f) || v>=0xa0) {
            const auto i=std::size_t(y)*columns()+x; activeCharacters()[i]=v; activeAttributes()[i]=attribute(); right();
        }
    }
}

namespace {
constexpr std::array<std::uint32_t, 8> colors{
    0x000000, 0xff0000, 0x00ff00, 0xffff00,
    0x0000ff, 0xff00ff, 0x00ffff, 0xffffff
};

std::uint8_t reverseBits(std::uint8_t value) {
    value = static_cast<std::uint8_t>((value >> 4) | (value << 4));
    value = static_cast<std::uint8_t>(((value & 0xcc) >> 2) | ((value & 0x33) << 2));
    return static_cast<std::uint8_t>(((value & 0xaa) >> 1) | ((value & 0x55) << 1));
}
}

void renderPicoVga(const BoardPicoVga& pico, std::span<std::uint32_t> pixels) {
    constexpr std::size_t width = 320, height = 240, border = 20;
    if (pixels.size() != width * height)
        throw std::invalid_argument("PicoVGA frame must contain 320 x 240 pixels.");
    const bool pga = pico.pgaGraphicsEnabled();
    const auto pgaColor = [&pico](std::uint8_t palette, std::uint8_t index) {
        const auto color = pico.pgaPaletteColor(palette, index);
        const auto red = ((color >> 8) & 7) * 255 / 7;
        const auto green = ((color >> 4) & 7) * 255 / 7;
        const auto blue = (color & 7) * 255 / 7;
        return static_cast<std::uint32_t>((red << 16) | (green << 8) | blue);
    };
    std::fill(pixels.begin(), pixels.end(),
        pga ? pgaColor(pico.pgaTextPalette(), 0) : colors[(pico.color >> 4) & 7]);

    if (pga) {
        const auto mask = pico.pgaLayerMask();
        if (pico.pgaMode() == 1 || pico.pgaMode() == 2) {
            for (std::size_t i = 0; i < pixels.size(); ++i) {
                const auto offset = i * (pico.pgaMode() == 1 ? 2 : 1);
                if (pico.pgaMode() == 1) {
                    const auto greenBlue = pico.pgaBitmapByte(offset);
                    const auto red = pico.pgaBitmapByte(offset + 1);
                    const auto r = (red & 7) * 255 / 7;
                    const auto g = ((greenBlue >> 4) & 7) * 255 / 7;
                    const auto b = (greenBlue & 7) * 255 / 7;
                    if (mask & 1) pixels[i] = (r << 16) | (g << 8) | b;
                } else if (mask & 1) {
                    const auto sourceOffset = (i / width * 2) * 640 + (i % width) * 2;
                    const auto packed = pico.pgaBitmapByte(sourceOffset);
                    const auto r = ((packed >> 5) & 7) * 255 / 7;
                    const auto g = ((packed >> 2) & 7) * 255 / 7;
                    constexpr std::array<std::uint8_t, 4> blueLevels{0, 2, 5, 7};
                    const auto b = blueLevels[packed & 3] * 255 / 7;
                    pixels[i] = (r << 16) | (g << 8) | b;
                }
            }
        }

        const auto drawTileLayer = [&](std::size_t layer, std::uint8_t layerBit) {
            if ((mask & layerBit) == 0) return;
            const auto scrollX = pico.pgaScrollX(layer);
            const auto scrollY = pico.pgaScrollY(layer);
            for (std::size_t y = 0; y < height; ++y) {
                const auto mapY = (y + scrollY) & 511;
                for (std::size_t x = 0; x < width; ++x) {
                    const auto mapX = (x + scrollX) & 511;
                    const auto cell = (mapY / 8) * 64 + mapX / 8;
                    const auto mapOffset = cell * 2;
                    const auto high = pico.pgaTileMapByte(layer, mapOffset + 1);
                    const auto tile = static_cast<unsigned>(pico.pgaTileMapByte(layer, mapOffset)) |
                        (static_cast<unsigned>(high & 0x30) << 4);
                    const auto palette = high & 15;
                    const auto tileByte = static_cast<std::size_t>(tile) * 32
                        + (mapY & 7) * 4 + ((mapX & 7) / 2);
                    const auto packed = pico.pgaTilesetByte(tileByte);
                    const auto colorIndex = static_cast<std::uint8_t>(
                        (mapX & 1) == 0 ? packed >> 4 : packed & 15);
                    if (colorIndex) pixels[y * width + x] = pgaColor(palette, colorIndex);
                }
            }
        };
        drawTileLayer(0, 2);
        drawTileLayer(1, 4);
    }

    const auto drawText = [&] {
        const bool textEnabled = !pga || (pico.pgaLayerMask() & 32) != 0;
        const bool cursorOn = (pico.control & 1) && pico.cursorVisible();
        if (textEnabled) {
            if (pga && !pico.pgaHudTransparent()) {
                const auto background = pgaColor(pico.pgaTextPalette(), 0);
                for (std::size_t y = 0; y < height; ++y) {
                    if (y >= border && y < border + 25 * 8) continue;
                    std::fill_n(pixels.begin() + y * width, width, background);
                }
            }
            for (std::size_t y = 0; y < 25; ++y) {
                for (std::size_t x = 0; x < 40; ++x) {
                    const auto index = y * 40 + x;
                    const auto character = pico.characters[index];
                    std::array<std::uint8_t, 8> glyph{};
                    if (character >= 0x20 && character <= 0x7e) {
                        for (std::size_t row = 0; row < glyph.size(); ++row)
                            glyph[row] = reverseBits(detail::basicFont[character][row]);
                    } else if (character == 0x7f) {
                        glyph.fill(0xff);
                    } else if (character >= 0xa0) {
                        glyph = detail::graphicsFont[character - 0xa0];
                    }

                    const auto attribute = pico.attributes[index];
                    const bool inverse = !pga && (((attribute & 8) != 0)
                        ^ (cursorOn && pico.x == x && pico.y == y));
                    const auto foreground = pga ? pgaColor(pico.pgaTextPalette(), attribute & 15)
                        : colors[attribute & 7];
                    const auto background = pga ? pgaColor(pico.pgaTextPalette(), (attribute >> 4) & 15)
                        : colors[(attribute >> 4) & 7];
                    for (std::size_t gy = 0; gy < 8; ++gy) {
                        const auto start = (border + y * 8 + gy) * width + x * 8;
                        for (std::size_t gx = 0; gx < 8; ++gx) {
                            const bool foregroundPixel = (((glyph[gy] & (0x80 >> gx)) != 0) ^ inverse);
                            if (pga && pico.pgaHudTransparent() && !foregroundPixel) continue;
                            pixels[start + gx] = foregroundPixel ? foreground : background;
                        }
                    }
                }
            }
        }
    };
    if (!pga) drawText();

    if (!pga || (pico.pgaLayerMask() & 8)) {
        for (std::size_t id = 0; id < (pga ? 128u : pico.sprites.size()); ++id) {
            const auto& sprite = pico.sprites[id];
            if (!sprite.enabled) continue;
            for (std::size_t sy = 0; sy < sprite.height; ++sy) {
                for (std::size_t sx = 0; sx < sprite.width; ++sx) {
                    const auto x = static_cast<std::size_t>(sprite.x) + sx;
                    const auto y = static_cast<std::size_t>(sprite.y) + sy;
                    if (x >= width || y >= height) continue;
                    auto sourceX = static_cast<std::size_t>(sx * 16 / sprite.width);
                    auto sourceY = static_cast<std::size_t>(sy * 16 / sprite.height);
                    if (sprite.flip & 1) sourceX = 15 - sourceX;
                    if (sprite.flip & 2) sourceY = 15 - sourceY;
                    std::uint8_t color = sprite.color;
                    if (sprite.multicolor) {
                        const auto byte = sprite.bitmap[sourceY * 8 + sourceX / 2];
                        const auto index = static_cast<std::uint8_t>(sourceX % 2 == 0 ? byte >> 4 : byte & 15);
                        if (pga) {
                            if (index == 0) continue;
                            color = index;
                        } else {
                            if (index < 1 || index > 8) continue;
                            color = index - 1;
                        }
                    } else if ((sprite.bitmap[sourceY * 2 + sourceX / 8] & (0x80 >> (sourceX % 8))) == 0) {
                        continue;
                    }
                    pixels[y * width + x] = pga ? pgaColor(sprite.palette, color)
                        : colors[color & 7];
                }
            }
        }
    }
    if (pga && (pico.pgaLayerMask() & 16)) {
        for (std::size_t id = 128; id < pico.sprites.size(); ++id) {
            const auto& sprite = pico.sprites[id];
            if (!sprite.enabled) continue;
            for (std::size_t sy = 0; sy < sprite.height; ++sy) {
                for (std::size_t sx = 0; sx < sprite.width; ++sx) {
                    const auto x = static_cast<std::size_t>(sprite.x) + sx;
                    const auto y = static_cast<std::size_t>(sprite.y) + sy;
                    if (x >= width || y >= height) continue;
                    auto sourceX = sx * 16 / sprite.width;
                    auto sourceY = sy * 16 / sprite.height;
                    if (sprite.flip & 1) sourceX = 15 - sourceX;
                    if (sprite.flip & 2) sourceY = 15 - sourceY;
                    std::uint8_t color = sprite.color;
                    if (sprite.multicolor) {
                        const auto byte = sprite.bitmap[sourceY * 8 + sourceX / 2];
                        color = static_cast<std::uint8_t>(sourceX % 2 == 0 ? byte >> 4 : byte & 15);
                        if (color == 0) continue;
                    } else if ((sprite.bitmap[sourceY * 2 + sourceX / 8] & (0x80 >> (sourceX % 8))) == 0) {
                        continue;
                    }
                    pixels[y * width + x] = pgaColor(sprite.palette, color);
                }
            }

        }
    }
    if (pga) drawText();
}

} // namespace p65

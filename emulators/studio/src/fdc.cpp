#include "p65/fdc.hpp"
#include <stdexcept>
#include <algorithm>

namespace p65 {

namespace {
constexpr std::uint8_t dorEnable = 0x04, dorMotor0 = 0x10;

std::size_t commandLength(std::uint8_t first) {
    switch (first) {
    case 0x08: case 0x10: return 1;
    case 0x07: case 0x04: case 0x4a: case 0x0a: return 2;
    case 0x03: case 0x0f: return 3;
    case 0x13: return 4;
    case 0x4d: return 6;
    case 0x45: case 0x46: return 9;
    default: return 1;
    }
}
}

void Fdc82077::connect(bool connected) {
    connected_ = connected;
    dor_ = 0;
    reset();
}

void Fdc82077::insert(std::vector<std::uint8_t> image) {
    switch (image.size()) {
    case 0: break;
    case 360*1024: spt_=9; cylinders_=40; rate_=2; break;
    case 720*1024: spt_=9; cylinders_=80; rate_=2; break;
    case 1200*1024: spt_=15; cylinders_=80; rate_=0; break;
    case 1440*1024: spt_=18; cylinders_=80; rate_=0; break;
    default: throw std::invalid_argument("Unsupported floppy image size");
    }
    idPosition_ = 0;
    diskChanged_ = true;
    image_ = std::move(image);
    connected_ = true;
}

void Fdc82077::reset() {
    command_.clear();
    data_.clear();
    result_.clear();
    hung_ = false;
    writing_ = false;
    formatting_ = false;
    writePos_ = 0;
    seekDone_ = false;
    pending_ = 0;
}

std::uint8_t Fdc82077::peek(std::uint16_t reg) const {
    switch (reg & 7) {
    case 2: return dor_;
    case 7: return diskChanged_ ? 0x80 : 0;
    case 4:
        if (!(dor_ & dorEnable)) return 0x00;
        if (hung_) return 0x10;
        if (writing_) return 0xb0;
        if (!data_.empty()) return 0xf0;
        if (!result_.empty()) return 0xd0;
        return command_.empty() ? 0x80 : 0x90;
    case 5:
        if (!data_.empty()) return data_.front();
        return result_.empty() ? 0x00 : result_.front();
    default: return 0x00;
    }
}

std::uint8_t Fdc82077::read(std::uint16_t reg) {
    const auto value = peek(reg);
    if ((reg & 7) == 5 && !hung_) {
        if (!data_.empty()) data_.pop_front();
        else if (!result_.empty()) result_.pop_front();
    }
    return value;
}

void Fdc82077::write(std::uint16_t reg, std::uint8_t value) {
    if ((reg & 7) == 7) { ccr_ = value & 3; return; }
    if ((reg & 7) == 2) {
        const bool wasEnabled = dor_ & dorEnable;
        dor_ = value;
        if (!(value & dorEnable)) reset();
        else if (!wasEnabled) {
            reset();
            pending_ = 4;               // drive polling raises one per drive
        }
        return;
    }
    if ((reg & 7) != 5 || (peek(4) & 0xc0) != 0x80) return;
    if (writing_) { writeData(value); return; }
    command_.push_back(value);
    if (command_.size() >= commandLength(command_.front())) {
        execute();
        command_.clear();
    }
}

void Fdc82077::execute() {
    switch (command_[0]) {
    case 0x08:                          // SENSE INTERRUPT STATUS
        if (pending_) {
            result_ = {static_cast<std::uint8_t>(0xc0 | (4 - pending_)), cylinder_};
            --pending_;
        } else if (seekDone_) {
            result_ = {0x20, cylinder_};
            seekDone_ = false;
        } else result_ = {0x80};
        break;
    case 0x10: result_ = {0x90}; break;
    case 0x07:
        if (cylinder_ && !image_.empty()) diskChanged_ = false;
        cylinder_ = 0; seekDone_ = true; break;
    case 0x0f:
        if (cylinder_ != command_[2] && !image_.empty()) diskChanged_ = false;
        cylinder_ = command_[2]; seekDone_ = true; break;
    case 0x04:                          // ST3
        result_ = {static_cast<std::uint8_t>(0x28 | (writeProtected_ ? 0x40 : 0)
                                             | (cylinder_ ? 0 : 0x10) | (command_[1] & 7))};
        break;
    case 0x0a:                          // FM is not represented by these PC images
        if (unavailable(command_[1], 0, (command_[1] >> 2) & 1, 1, 2)) break;
        result_ = {static_cast<std::uint8_t>(0x40 | (command_[1] & 7)),4,0,0,0,1,2};
        break;
    case 0x4a:
        if (unavailable(command_[1], static_cast<std::uint8_t>(logicalCylinder()), (command_[1] >> 2) & 1, 1, 2)) break;
        if (!geometryReady()) {
            result_ = {static_cast<std::uint8_t>(0x40 | (command_[1] & 7)),4,0,0,0,1,2};
            break;
        }
        result_ = {static_cast<std::uint8_t>(command_[1] & 7), 0, 0, static_cast<std::uint8_t>(logicalCylinder()),
                   static_cast<std::uint8_t>((command_[1] >> 2) & 1),
                   static_cast<std::uint8_t>(1 + idPosition_++ % spt_), 2};
        break;
    case 0x46: readData(); break;
    case 0x45: beginWrite(); break;
    case 0x4d: beginFormat(); break;
    case 0x03: case 0x13: break;
    default: result_ = {0x80}; break;
    }
}

bool Fdc82077::unavailable(std::uint8_t drive, std::uint8_t c, std::uint8_t h,
                            std::uint8_t r, std::uint8_t n) {
    if (!image_.empty() && (dor_ & dorMotor0)) return false;
    if (emptyMode_ == 0) hung_ = true;
    else result_ = {static_cast<std::uint8_t>(0x40 | (drive & 7) |
                         (emptyMode_ == 2 ? 0x08 : 0)),
                         static_cast<std::uint8_t>(emptyMode_ == 3 && command_[0] != 0x4a ? 0x20 : 0x04),
                         0, c, h, r, n};
    return true;
}

void Fdc82077::readData() {
    const std::uint8_t drive = command_[1], c = command_[2], h = command_[3],
                       r = command_[4], n = command_[5], eot = command_[6];
    if (unavailable(drive,c,h,r,n)) return;
    const auto fail = [&](std::uint8_t st1, std::uint8_t st2) {
        result_ = {static_cast<std::uint8_t>(0x40 | (drive & 7)), st1, st2, c, h, r, n};
    };
    if (!geometryReady() || c != logicalCylinder() || h > 1 || h != ((drive >> 2) & 1) || n != 2
        || !r || r > spt_ || eot < r || eot > spt_) {
        fail(0x04, 0x00);               // no data
        return;
    }
    for (std::uint8_t sector = r; sector <= eot; ++sector) {
        const std::uint32_t lba = (c * 2u + h) * spt_ + sector - 1;
        if (faults_ && lba == faultLba_ && missingSector_) {
            --faults_;
            fail(0x04, 0);             // missing sector, READ ID still works
            return;
        }
        const std::size_t offset = std::size_t(lba) * 512;
        for (std::size_t i = 0; i < 512; ++i)
            data_.push_back(offset + i < image_.size() ? image_[offset + i] : 0);
        if (faults_ && lba == faultLba_) {
            --faults_;
            fail(0x20, 0x20);           // data CRC error
            return;
        }
    }
    fail(0x80, 0x00);                   // no TC: end of cylinder
}

void Fdc82077::beginWrite() {
    const auto drive=command_[1], c=command_[2], h=command_[3],
               r=command_[4], n=command_[5], eot=command_[6];
    if (unavailable(drive,c,h,r,n)) return;
    writeResult_ = {static_cast<std::uint8_t>(0x40 | (drive & 7)),0x80,0,c,h,r,n};
    if (writeProtected_) writeResult_[1] = 0x02;
    else if (!geometryReady() || c != logicalCylinder() || h>1 || h != ((drive>>2)&1) ||
             n!=2 || !r || r>spt_ || eot!=r) writeResult_[1]=0x04;
    else {
        writeLba_ = (c*2u+h)*spt_+r-1;
        if (std::size_t(writeLba_+1)*512 <= image_.size()) {
            writing_=true; writePos_=0; return;
        }
        writeResult_[1]=0x04;
    }
    result_.assign(writeResult_.begin(),writeResult_.end());
}

void Fdc82077::writeData(std::uint8_t value) {
    writeBuffer_[writePos_++]=value;
    if (formatting_) {
        if (writePos_ == formatBytes_) finishFormat();
        return;
    }
    if (writePos_ != writeBuffer_.size()) return;
    writing_=false;
    if (writeFaults_ && writeLba_==writeFaultLba_) {
        --writeFaults_;
        writeResult_[1]=0x20;
        writeResult_[2]=0x20;
    } else {
        for (std::size_t i=0;i<512;++i)
            image_[std::size_t(writeLba_)*512+i]=writeBuffer_[i];
    }
    result_.assign(writeResult_.begin(),writeResult_.end());
}

void Fdc82077::beginFormat() {
    const auto drive = command_[1], n = command_[2], count = command_[3];
    const auto c = static_cast<std::uint8_t>(logicalCylinder());
    const auto h = static_cast<std::uint8_t>((drive >> 2) & 1);
    if (unavailable(drive,c,h,1,n)) return;
    writeResult_ = {static_cast<std::uint8_t>(drive & 7),0,0,c,h,count,n};
    if (writeProtected_) writeResult_[1] = 0x02;
    else if (!geometryReady() || doubleStep_ || n != 2 || count != spt_)
        writeResult_[1] = 0x04;
    else {
        formatBytes_ = 4 * count;
        formatFill_ = command_[5];
        writing_ = formatting_ = true;
        writePos_ = 0;
        return;
    }
    writeResult_[0] |= 0x40;
    result_.assign(writeResult_.begin(),writeResult_.end());
}

void Fdc82077::finishFormat() {
    writing_ = formatting_ = false;
    const unsigned c = writeResult_[3], h = writeResult_[4];
    const unsigned lba = (c * 2 + h) * spt_;
    bool valid = true;
    std::array<bool, 256> seen{};
    for (unsigned i = 0; i < formatBytes_; i += 4) {
        const auto r = writeBuffer_[i+2];
        if (writeBuffer_[i] != c || writeBuffer_[i+1] != h ||
            r == 0 || r > spt_ || writeBuffer_[i+3] != 2 || seen[r]) {
            valid = false;
            break;
        }
        seen[r] = true;
    }
    if (writeFaults_ && writeFaultLba_ >= lba && writeFaultLba_ < lba + spt_) {
        --writeFaults_;
        writeResult_[1] = 0x20;
        writeResult_[2] = 0x20;
    } else if (!valid || std::size_t(lba + spt_) * 512 > image_.size()) {
        writeResult_[1] = 0x04;
    } else {
        std::fill(image_.begin() + lba * 512,
                  image_.begin() + (lba + spt_) * 512, formatFill_);
    }
    if (writeResult_[1]) writeResult_[0] |= 0x40;
    result_.assign(writeResult_.begin(),writeResult_.end());
}

}

#include "studio2/dma.hpp"

namespace studio2 {

bool DmaController::transfer(SystemBus& bus, const DmaTransfer& transfer) {
    if (transfer.length == 0)
        return true;
    if (std::uint64_t(transfer.source) + transfer.length > std::uint64_t(bus.addressWidth() >= 32
            ? 0x100000000ULL : (std::uint64_t{1} << bus.addressWidth())))
        return false;
    if (std::uint64_t(transfer.destination) + transfer.length > std::uint64_t(bus.addressWidth() >= 32
            ? 0x100000000ULL : (std::uint64_t{1} << bus.addressWidth())))
        return false;

    for (std::uint32_t i = 0; i < transfer.length; ++i) {
        const auto value = bus.read(transfer.source + i, AccessType::DmaRead, "dma");
        bus.write(transfer.destination + i, value, AccessType::DmaWrite, "dma");
    }
    return true;
}

}

#include "studio2/interrupt_router.hpp"

namespace studio2 {

void InterruptRouter::assertLine(const std::string& source, InterruptKind kind) {
    if (kind == InterruptKind::Nmi)
        nmi_[source] = kind;
    else
        irq_[source] = kind;
}

void InterruptRouter::clearLine(const std::string& source, InterruptKind kind) {
    if (kind == InterruptKind::Nmi)
        nmi_.erase(source);
    else
        irq_.erase(source);
}

bool InterruptRouter::irqAsserted() const { return !irq_.empty(); }
bool InterruptRouter::nmiAsserted() const { return !nmi_.empty(); }
void InterruptRouter::reset() {
    irq_.clear();
    nmi_.clear();
}

}

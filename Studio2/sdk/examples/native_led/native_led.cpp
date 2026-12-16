#include "studio2_device_abi.h"

#include <cstdint>

namespace {
struct LedHandle {
    std::uint8_t state = 0;
};

Studio2Result create(Studio2DeviceHandle** out) {
    if (!out)
        return STUDIO2_ERROR_INVALID_ARGUMENT;
    *out = reinterpret_cast<Studio2DeviceHandle*>(new LedHandle());
    return STUDIO2_OK;
}

Studio2Result initialize(Studio2DeviceHandle*) {
    return STUDIO2_OK;
}

Studio2Result reset(Studio2DeviceHandle* handle) {
    if (!handle)
        return STUDIO2_ERROR_INVALID_ARGUMENT;
    reinterpret_cast<LedHandle*>(handle)->state = 0;
    return STUDIO2_OK;
}

Studio2Result shutdown(Studio2DeviceHandle*) {
    return STUDIO2_OK;
}

Studio2Result destroy(Studio2DeviceHandle* handle) {
    if (!handle)
        return STUDIO2_ERROR_INVALID_ARGUMENT;
    delete reinterpret_cast<LedHandle*>(handle);
    return STUDIO2_OK;
}

Studio2DeviceMetadata metadata{
    "p65.native_led",
    "Native LED",
    "Project65",
    "1.0.0",
    STUDIO2_DEVICE_ABI_VERSION,
    STUDIO2_DEVICE_CAP_SIGNALS
};

Studio2DeviceApi api{
    create,
    initialize,
    reset,
    shutdown,
    destroy,
    []() -> const Studio2DeviceMetadata* { return &metadata; }
};

extern "C" __declspec(dllexport) Studio2DeviceApi*
studio2_device_api() {
    return &api;
}
}

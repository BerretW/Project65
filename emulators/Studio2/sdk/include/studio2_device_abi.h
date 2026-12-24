#ifndef STUDIO2_DEVICE_ABI_H
#define STUDIO2_DEVICE_ABI_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define STUDIO2_DEVICE_ABI_VERSION 1u

typedef enum {
    STUDIO2_DEVICE_CAP_IO = 1u << 0u,
    STUDIO2_DEVICE_CAP_MEMORY = 1u << 1u,
    STUDIO2_DEVICE_CAP_BUS_MASTER = 1u << 2u,
    STUDIO2_DEVICE_CAP_OBSERVER = 1u << 3u,
    STUDIO2_DEVICE_CAP_SIGNALS = 1u << 4u,
    STUDIO2_DEVICE_CAP_HOST_INPUT = 1u << 5u
} Studio2DeviceCapability;

typedef enum {
    STUDIO2_OK = 0,
    STUDIO2_ERROR = 1,
    STUDIO2_ERROR_INVALID_ARGUMENT = 2,
    STUDIO2_ERROR_UNINITIALIZED = 3,
    STUDIO2_ERROR_PERMISSION_DENIED = 4
} Studio2Result;

typedef struct Studio2DeviceHandle Studio2DeviceHandle;

typedef struct {
    const char* type_id;
    const char* name;
    const char* vendor;
    const char* version;
    uint32_t abi_version;
    uint32_t capabilities;
} Studio2DeviceMetadata;

typedef struct {
    Studio2Result (*create)(Studio2DeviceHandle** out);
    Studio2Result (*initialize)(Studio2DeviceHandle*);
    Studio2Result (*reset)(Studio2DeviceHandle*);
    Studio2Result (*shutdown)(Studio2DeviceHandle*);
    Studio2Result (*destroy)(Studio2DeviceHandle*);
    const Studio2DeviceMetadata* (*metadata)(void);
} Studio2DeviceApi;

#ifdef __cplusplus
}
#endif

#endif

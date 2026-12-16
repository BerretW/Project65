# Studio2 SDK

## Lua device

1. Copy `sdk/templates/joystick.lua`.
2. Create `device.json` with a unique `id`, `runtime: "lua"` and `entry`.
3. Place the Lua entry file beside the manifest.
4. Load the directory through DevicePackageLoader.
5. Test read/reset/write callbacks in `LuaTestBench`.

Unsafe OS, IO, package, debug, loadfile and dofile globals are unavailable.
Lua callbacks have an instruction limit and isolated state.

## Native plugin

Native plugins export `studio2_device_api` and use fixed-width C ABI types.
ABI version negotiation is mandatory. Native DLLs are trusted executable code,
not sandboxed scripts.

The native LED example is in `sdk/examples/native_led`.

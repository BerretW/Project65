#include "studio2/address_decoder.hpp"
#include "studio2/signal_net.hpp"
#include "studio2/profile_loader.hpp"
#include "studio2/scheduler.hpp"
#include "studio2/interrupt_router.hpp"
#include "studio2/buffer.hpp"
#include "studio2/dma.hpp"
#include "studio2/snapshot.hpp"
#include "studio2/storage.hpp"
#include "studio2/serial.hpp"
#include "device_package.hpp"
#include "input/input_manager.hpp"
#include "graphics/framebuffer.hpp"
#include "audio/audio_mixer.hpp"
#include "studio2/analyzers.hpp"
#include "test_bench.hpp"
#include "studio2/machine_designer.hpp"

#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

int main(int argc, char** argv) {
    if (argc != 2) {
        std::cerr << "Expected the Studio2 source directory.\n";
        return 1;
    }
    const std::filesystem::path source = argv[1];
    studio2::MachineDesigner designer;
    designer.setProfile({
        "project65.custom",
        "Custom Board",
        16,
        4000000,
        0,
        32768,
        0xe000,
        8192,
        {}
    });
    if (!designer.addDevice({"joystick", "p65.joystick", 0xcd00, 1}) ||
        !designer.addDevice(
            {"lua-joy", "p65.lua_device", 0xce00, 1, "p65.joystick"}) ||
        !designer.addDevice({"lcd", "p65.lcd", 0xcd10, 16}))
        return 23;
    auto validation = designer.validate();
    if (!validation.valid)
        return 24;
    if (!designer.saveJson("custom-profile.json"))
        return 25;
    designer.profile().memory.push_back(
        {"mmu_window", "memory.window", 0x8000, 0x4000});
    if (!designer.saveJson("custom-profile.json"))
        return 26;
    std::ifstream savedProfile("custom-profile.json", std::ios::binary);
    const std::string savedJson((std::istreambuf_iterator<char>(savedProfile)),
                                std::istreambuf_iterator<char>());
    if (savedJson.find("memory.window") == std::string::npos ||
        savedJson.find("mmu_window") == std::string::npos ||
        savedJson.find("\"package\": \"p65.joystick\"") == std::string::npos)
        return 27;

    studio2::SignalCapture signalCapture;
    signalCapture.capture("IRQ_N", 123, {studio2::LogicState::Low, false});
    if (signalCapture.entries.size() != 1 ||
        signalCapture.entries[0].netName != "IRQ_N")
        return 21;
    studio2::BusCapture busCapture;
    busCapture.capture({456, 0xc800, 0x10,
                        studio2::AccessType::CpuDataRead,
                        studio2::AccessDirection::Read,
                        "cpu", "acia", "CS_ACIA", 0, false});
    if (busCapture.entries.size() != 1)
        return 22;
    if (busCapture.csv().find("timestamp,address,data") == std::string::npos)
        return 22;
    if (signalCapture.csv().find("timestamp,net,state") == std::string::npos)
        return 22;
    if (signalCapture.vcd("IRQ_N").find("$timescale") == std::string::npos)
        return 22;

    studio2::InputManager input;
    input.setKey(65, true);
    input.injectGamepad(0x10, 100, -100);
    if (!input.keyPressed(65) || input.gamepad().buttons != 0x10 ||
        input.gamepad().leftX != 100)
        return 18;

    studio2::Framebuffer framebuffer(320, 240, studio2::PixelFormat::Indexed8);
    if (framebuffer.size() != 320 * 240)
        return 19;
    framebuffer.data()[0] = 7;

    studio2::AudioMixer mixer;
    std::int16_t tone[] = {100, 200, 300};
    mixer.submit(tone);
    const auto samples = mixer.take(2);
    if (samples.size() != 2 || samples[1] != 200)
        return 20;

    studio2::DevicePackageInfo package;
    std::string packageError;
    if (!studio2::DevicePackageLoader::load(
            source / "runtime/lua/joystick", package, packageError) ||
        package.id != "p65.joystick")
        return 17;
    for (const char* directory : {
             "runtime/lua/led",
             "runtime/lua/dip-switch",
             "runtime/lua/logic-gate"}) {
        studio2::DevicePackageInfo referencePackage;
        std::string referenceError;
        if (!studio2::DevicePackageLoader::load(source / directory,
                                                referencePackage,
                                                referenceError))
            return 17;
    }

    studio2::ControlledStorage storage(".");
    std::string text;
    if (!storage.writeText("storage-test.txt", "Studio2") ||
        !storage.readText("storage-test.txt", text) ||
        text != "Studio2")
        return 15;

    studio2::SerialService serial;
    std::uint8_t bytes[] = {0x56, 0x45, 0x52};
    serial.send(bytes);
    std::uint8_t received[3]{};
    if (serial.receive(received) != 3 ||
        received[0] != 'V' || received[1] != 'E' || received[2] != 'R')
        return 16;

    studio2::Buffer buffer(1024);
    if (!buffer.write8(3, 0x42) || buffer.read8(3) != 0x42)
        return 12;

    studio2::SystemBus dmaBus(16, 0xff);
    dmaBus.setAddressWindow(0x2000, 0x100);
    for (std::uint32_t i = 0; i < 8; ++i)
        dmaBus.writeRam(0x2000 + i, static_cast<std::uint8_t>(i + 1));
    studio2::DmaController dma;
    if (!dma.transfer(dmaBus, {0x2000, 0x2080, 8}))
        return 13;
    for (std::uint32_t i = 0; i < 8; ++i)
        if (dmaBus.readRam(0x2080 + i) != i + 1)
            return 14;

    studio2::Scheduler scheduler;
    int oneShot = 0;
    int periodic = 0;
    scheduler.after(5, [&] { ++oneShot; });
    scheduler.every(4, [&] { ++periodic; });
    scheduler.advance(8);
    if (scheduler.cycles() != 8 || oneShot != 1 || periodic != 2)
        return 8;

    studio2::InterruptRouter interrupts;
    interrupts.assertLine("acia", studio2::InterruptKind::Irq);
    interrupts.assertLine("via", studio2::InterruptKind::Irq);
    interrupts.clearLine("acia", studio2::InterruptKind::Irq);
    if (!interrupts.irqAsserted())
        return 9;
    interrupts.clearLine("via", studio2::InterruptKind::Irq);
    if (interrupts.irqAsserted())
        return 10;
    interrupts.assertLine("keyboard", studio2::InterruptKind::Nmi);
    if (!interrupts.nmiAsserted())
        return 11;

    const auto v10 = studio2::loadProfile(
        (source / "boards/BigBoard-V10/machine.json").string());
    if (!v10.valid || v10.profileId != "project65.bigboard.v10")
        return 6;
    const auto v11 = studio2::loadProfile(
        (source / "boards/BigBoard-V11/machine.json").string());
    if (!v11.valid || v11.profileId != "project65.bigboard.v11")
        return 7;
    const auto v11_2 = studio2::loadProfile(
        (source / "boards/BigBoard-V11-2-1/machine.json").string());
    if (!v11_2.valid || v11_2.profileId != "project65.bigboard.v11-2-1")
        return 8;

    studio2::AddressDecoder decoder;
    decoder.addRange({0xc800, 0xc81f, "acia", "CS_ACIA", 4});
    decoder.addRange({0xcd00, 0xcd00, "joystick", "CS_JOY", 1});
    decoder.addRange({0xc800, 0xc80f, "conflict", "CS_CONFLICT", 0});

    const auto acia = decoder.decode(0xc80f);
    if (!acia.range || acia.offset != 3 || !acia.conflict)
        return 1;

    const auto missing = decoder.decode(0x4000);
    if (missing.range)
        return 2;

    studio2::SignalNet net(10);
    net.setPull(studio2::LogicState::High);
    net.addPin({"irq-a", studio2::DriveType::OpenDrain,
                studio2::LogicState::Low, studio2::LogicState::HighImpedance});
    net.addPin({"irq-b", studio2::DriveType::OpenDrain,
                studio2::LogicState::HighImpedance, studio2::LogicState::HighImpedance});
    auto resolved = net.resolve(10);
    if (resolved.state != studio2::LogicState::Low || resolved.contention)
        return 3;

    net.findPin("irq-b")->strong = studio2::LogicState::High;
    resolved = net.resolve(11);
    if (!resolved.contention || resolved.state != studio2::LogicState::Undefined)
        return 4;

    std::cout << "Studio2 decoder and signal tests passed\n";
    return 0;
}

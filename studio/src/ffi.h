#pragma once
#include <cstddef>
#include <cstdint>

extern "C" {
struct P65Machine;
struct P65CpuBus;
struct P65CpuState {
    std::uint64_t cycles, instructions;
    std::uint16_t pc;
    std::uint8_t a, x, y, sp, p, last_opcode, halted, waiting;
};
struct P65CpuCallbacks {
    void* context;
    std::uint32_t (*step)(void*, P65CpuState*, P65CpuBus*);
    void (*poll)(void*, P65CpuState*, P65CpuBus*, bool, bool);
    void (*reset)(void*, P65CpuState*, P65CpuBus*);
};
struct P65Registers {
    std::uint64_t cycles;
    std::uint64_t instructions;
    std::uint16_t pc;
    std::uint8_t a, x, y, sp, p, halted, waiting;
};
struct P65TraceEntry {
    std::uint64_t cycles;
    std::uint16_t pc;
    std::uint8_t opcode, a, x, y, sp, p;
};
struct P65WatchHit {
    std::uint16_t address;
    std::uint8_t value, access;
};
struct P65VideoWrite {
    std::uint64_t cycles;
    std::uint16_t address;
    std::uint8_t value;
};
struct P65SpriteCommand {
    std::uint64_t cycles;
    std::uint16_t x;
    std::uint8_t opcode, sprite, y, color, visible, status;
    std::uint8_t bitmap_len, bitmap[128];
};
P65Machine* p65_create();
void p65_destroy(P65Machine*);
bool p65_set_cpu_callbacks(P65Machine*, const P65CpuCallbacks*);
std::uint8_t p65_cpu_bus_read(P65CpuBus*, std::uint16_t);
void p65_cpu_bus_write(P65CpuBus*, std::uint16_t, std::uint8_t);
bool p65_load_rom(P65Machine*, const std::uint8_t*, std::size_t);
bool p65_reset(P65Machine*);
std::uint32_t p65_step(P65Machine*);
bool p65_run_step(P65Machine*);
bool p65_run_step_until(P65Machine*, std::uint16_t);
bool p65_run_step_until_stack(P65Machine*, std::uint16_t, std::uint8_t);
bool p65_breakpoint(P65Machine*, std::uint16_t, bool);
bool p65_watchpoint(P65Machine*, std::uint16_t, std::uint8_t);
bool p65_watchpoint_range(P65Machine*, std::uint16_t, std::uint16_t, std::uint8_t);
bool p65_watch_hit(const P65Machine*, P65WatchHit*);
bool p65_video_log_enable(P65Machine*, bool);
bool p65_video_sprite_protocol(P65Machine*, bool);
bool p65_video_log_clear(P65Machine*);
std::size_t p65_video_log_read(const P65Machine*, P65VideoWrite*, std::size_t);
std::size_t p65_sprite_log_read(const P65Machine*, P65SpriteCommand*, std::size_t);
bool p65_trace_enable(P65Machine*, bool);
bool p65_trace_clear(P65Machine*);
std::size_t p65_trace_read(const P65Machine*, P65TraceEntry*, std::size_t);
bool p65_registers(const P65Machine*, P65Registers*);
bool p65_peek_memory(const P65Machine*, std::uint16_t, std::uint8_t*);
bool p65_write_ram(P65Machine*, std::uint16_t, std::uint8_t);
bool p65_set_pc(P65Machine*, std::uint16_t);
bool p65_set_register8(P65Machine*, std::uint8_t, std::uint8_t);
bool p65_video(const P65Machine*, std::uint32_t*, std::size_t);
bool p65_video_memory(const P65Machine*, std::uint8_t*, std::uint8_t*, std::size_t);
bool p65_video_edit_cell(P65Machine*, std::size_t, std::uint8_t, std::uint8_t);
bool p65_serial_send(P65Machine*, const std::uint8_t*, std::size_t);
std::size_t p65_serial_receive(P65Machine*, std::uint8_t*, std::size_t);
}

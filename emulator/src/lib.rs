//! Headless Project65 machine and C ABI for native debugger front ends.
#![allow(dead_code)]

mod acia;
mod bus;
mod cpu;
mod execution;
mod irq_latch;
mod picovga;
mod ram;
mod rom;
mod saa1099;
mod tms9918a;
mod via;

use std::sync::{Arc, Mutex};
use std::collections::{BTreeSet, VecDeque};
use acia::{Acia, AciaIo};
use bus::{Bus, VideoWrite, WatchHit};
use picovga::SpriteCommand;
use cpu::Cpu;
use std::ffi::c_void;

const SERIAL_RX_LIMIT: usize = 65_536;
const TRACE_LIMIT: usize = 4096;

pub struct Machine {
    cpu: Cpu,
    bus: Bus,
    nmi: bool,
    irq: bool,
    breakpoints: BTreeSet<u16>,
    break_hit: bool,
    watch_hit: Option<WatchHit>,
    trace_enabled: bool,
    trace: VecDeque<TraceEntry>,
    cpu_callbacks: Option<CpuCallbacks>,
}

#[repr(C)]
struct CpuBridgeState {
    cycles: u64,
    instructions: u64,
    pc: u16,
    a: u8,
    x: u8,
    y: u8,
    sp: u8,
    p: u8,
    last_opcode: u8,
    halted: u8,
    waiting: u8,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct CpuCallbacks {
    context: *mut c_void,
    step: unsafe extern "C" fn(*mut c_void, *mut CpuBridgeState, *mut Bus) -> u32,
    poll: unsafe extern "C" fn(*mut c_void, *mut CpuBridgeState, *mut Bus, bool, bool),
    reset: unsafe extern "C" fn(*mut c_void, *mut CpuBridgeState, *mut Bus),
}

impl CpuBridgeState {
    fn from_cpu(cpu: &Cpu) -> Self {
        Self { cycles: cpu.cycles, instructions: cpu.instructions, pc: cpu.pc,
            a: cpu.a, x: cpu.x, y: cpu.y, sp: cpu.sp, p: cpu.p, last_opcode: cpu.last_opcode,
            halted: cpu.halted as u8, waiting: cpu.waiting as u8 }
    }

    fn apply(self, cpu: &mut Cpu) {
        cpu.cycles = self.cycles;
        cpu.instructions = self.instructions;
        cpu.pc = self.pc;
        cpu.a = self.a;
        cpu.x = self.x;
        cpu.y = self.y;
        cpu.sp = self.sp;
        cpu.p = self.p;
        cpu.last_opcode = self.last_opcode;
        cpu.halted = self.halted != 0;
        cpu.waiting = self.waiting != 0;
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct TraceEntry {
    cycles: u64,
    pc: u16,
    opcode: u8,
    a: u8,
    x: u8,
    y: u8,
    sp: u8,
    p: u8,
}

#[repr(C)]
pub struct Registers {
    pub cycles: u64,
    pub instructions: u64,
    pub pc: u16,
    pub a: u8,
    pub x: u8,
    pub y: u8,
    pub sp: u8,
    pub p: u8,
    pub halted: u8,
    pub waiting: u8,
}

impl Machine {
    fn new() -> Self {
        let io = Arc::new(Mutex::new(AciaIo::default()));
        Self { cpu: Cpu::new(), bus: Bus::new(Acia::new(io)), nmi: false, irq: false,
               breakpoints: BTreeSet::new(), break_hit: false,
               watch_hit: None,
               trace_enabled: false, trace: VecDeque::new(), cpu_callbacks: None }
    }

    fn step(&mut self, check_breakpoints: bool) -> u32 {
        self.step_until(check_breakpoints, None, None)
    }

    fn step_until(&mut self, check_breakpoints: bool, stop_at: Option<u16>, stop_sp: Option<u8>) -> u32 {
        self.break_hit = false;
        self.watch_hit = None;
        if self.cpu.halted { return 0; }
        self.bus.start_watchpoints(check_breakpoints);
        self.bus.begin_cpu_access(self.cpu.cycles);
        let interrupt_cycles = if let Some(callbacks) = self.cpu_callbacks {
            let mut state = CpuBridgeState::from_cpu(&self.cpu);
            let before = state.cycles;
            unsafe { (callbacks.poll)(callbacks.context, &mut state, &mut self.bus, self.nmi, self.irq) };
            let elapsed = (state.cycles - before) as u32;
            state.apply(&mut self.cpu);
            if elapsed != 0 { (self.nmi, self.irq) = self.bus.tick(elapsed); }
            elapsed
        } else {
            execution::poll_interrupts(&mut self.cpu, &mut self.bus, &mut self.nmi, &mut self.irq)
        };
        if self.bus.watchpoint_hit()
            || (check_breakpoints && !self.cpu.waiting
                && (self.breakpoints.contains(&self.cpu.pc)
                    || (stop_at == Some(self.cpu.pc)
                        && stop_sp.map_or(true, |sp| self.cpu.sp == sp)))) {
            self.break_hit = true;
            self.watch_hit = self.bus.stop_watchpoints();
            self.bus.end_cpu_access();
            return interrupt_cycles;
        }
        let instruction_pc = self.cpu.pc;
        let instructions = self.cpu.instructions;
        self.bus.begin_cpu_access(self.cpu.cycles);
        let cycles = if let Some(callbacks) = self.cpu_callbacks {
            let mut state = CpuBridgeState::from_cpu(&self.cpu);
            let before = state.cycles;
            let elapsed = unsafe { (callbacks.step)(callbacks.context, &mut state, &mut self.bus) };
            if state.waiting != 0 && state.cycles == before { state.cycles += elapsed as u64; }
            state.apply(&mut self.cpu);
            (self.nmi, self.irq) = self.bus.tick(elapsed);
            elapsed
        } else {
            execution::execute_instruction(&mut self.cpu, &mut self.bus, &mut self.nmi, &mut self.irq)
        };
        self.bus.end_cpu_access();
        self.watch_hit = self.bus.stop_watchpoints();
        self.break_hit = self.watch_hit.is_some();
        if self.trace_enabled && self.cpu.instructions != instructions {
            if self.trace.len() == TRACE_LIMIT { self.trace.pop_front(); }
            self.trace.push_back(TraceEntry {
                cycles: self.cpu.cycles, pc: instruction_pc, opcode: self.cpu.last_opcode,
                a: self.cpu.a, x: self.cpu.x, y: self.cpu.y, sp: self.cpu.sp, p: self.cpu.p,
            });
        }
        interrupt_cycles + cycles
    }
}

#[no_mangle]
pub extern "C" fn p65_create() -> *mut Machine {
    Box::into_raw(Box::new(Machine::new()))
}

/// # Safety
/// `machine` must be a live pointer returned by p65_create, or null.
#[no_mangle]
pub unsafe extern "C" fn p65_destroy(machine: *mut Machine) {
    if !machine.is_null() { drop(Box::from_raw(machine)); }
}

/// # Safety
/// The callbacks and their context must remain valid until the machine is destroyed.
#[no_mangle]
unsafe extern "C" fn p65_set_cpu_callbacks(machine: *mut Machine, callbacks: *const CpuCallbacks) -> bool {
    let (Some(machine), Some(callbacks)) = (machine.as_mut(), callbacks.as_ref()) else { return false; };
    if callbacks.context.is_null() { return false; }
    machine.cpu_callbacks = Some(*callbacks);
    true
}

/// # Safety
/// `bus` must be the live bus pointer supplied to the current CPU callback.
#[no_mangle]
unsafe extern "C" fn p65_cpu_bus_read(bus: *mut Bus, address: u16) -> u8 {
    (*bus).read(address)
}

/// # Safety
/// `bus` must be the live bus pointer supplied to the current CPU callback.
#[no_mangle]
unsafe extern "C" fn p65_cpu_bus_write(bus: *mut Bus, address: u16, value: u8) {
    (*bus).write(address, value)
}

/// # Safety
/// Pointers must be valid for the specified size and not alias mutable machine state.
#[no_mangle]
pub unsafe extern "C" fn p65_load_rom(machine: *mut Machine, data: *const u8, len: usize) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    if data.is_null() || len != 8192 { return false; }
    machine.bus.rom.load(std::slice::from_raw_parts(data, len));
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_reset(machine: *mut Machine) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.picovga.reset();
    if let Some(callbacks) = machine.cpu_callbacks {
        let mut state = CpuBridgeState::from_cpu(&machine.cpu);
        (callbacks.reset)(callbacks.context, &mut state, &mut machine.bus);
        state.apply(&mut machine.cpu);
    } else {
        machine.cpu.reset(&mut machine.bus);
    }
    machine.nmi = false;
    machine.irq = false;
    machine.break_hit = false;
    machine.watch_hit = None;
    true
}

/// # Safety
/// `machine` must be a live pointer returned by p65_create.
#[no_mangle]
pub unsafe extern "C" fn p65_video_sprite_protocol(machine: *mut Machine, enabled: bool) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.picovga.set_sprite_protocol(enabled);
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_step(machine: *mut Machine) -> u32 {
    match machine.as_mut() { Some(machine) => machine.step(false), None => 0 }
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_run_step(machine: *mut Machine) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.step(true);
    machine.break_hit
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_run_step_until(machine: *mut Machine, addr: u16) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.step_until(true, Some(addr), None);
    machine.break_hit
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_run_step_until_stack(machine: *mut Machine, addr: u16, sp: u8) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.step_until(true, Some(addr), Some(sp));
    machine.break_hit
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_breakpoint(machine: *mut Machine, addr: u16, enabled: bool) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    if enabled { machine.breakpoints.insert(addr); } else { machine.breakpoints.remove(&addr); }
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_watchpoint(machine: *mut Machine, addr: u16, mask: u8) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.set_watchpoint(addr, mask)
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_watchpoint_range(
    machine: *mut Machine, start: u16, end: u16, mask: u8,
) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.set_watchpoint_range(start, end, mask)
}

/// # Safety
/// `machine` and `out` must be valid, non-overlapping pointers.
#[no_mangle]
pub unsafe extern "C" fn p65_watch_hit(machine: *const Machine, out: *mut WatchHit) -> bool {
    let (Some(machine), Some(out)) = (machine.as_ref(), out.as_mut()) else { return false; };
    let Some(hit) = machine.watch_hit else { return false; };
    *out = hit;
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_video_log_enable(machine: *mut Machine, enabled: bool) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.enable_video_log(enabled);
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_video_log_clear(machine: *mut Machine) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.clear_video_log();
    true
}

/// # Safety
/// `out` must point to `capacity` writable entries and not overlap the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_video_log_read(
    machine: *const Machine, out: *mut VideoWrite, capacity: usize,
) -> usize {
    let Some(machine) = machine.as_ref() else { return 0; };
    if capacity == 0 || out.is_null() { return 0; }
    let log = machine.bus.video_log();
    let count = capacity.min(log.len());
    let dest = std::slice::from_raw_parts_mut(out, count);
    for (target, entry) in dest.iter_mut().zip(log.iter().skip(log.len() - count)) {
        *target = *entry;
    }
    count
}

/// # Safety
/// `out` must point to `capacity` writable entries and not overlap the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_sprite_log_read(
    machine: *const Machine, out: *mut SpriteCommand, capacity: usize,
) -> usize {
    let Some(machine) = machine.as_ref() else { return 0; };
    if capacity == 0 || out.is_null() { return 0; }
    let log = machine.bus.sprite_log();
    let count = capacity.min(log.len());
    let dest = std::slice::from_raw_parts_mut(out, count);
    for (target, entry) in dest.iter_mut().zip(log.iter().skip(log.len() - count)) {
        *target = *entry;
    }
    count
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_trace_enable(machine: *mut Machine, enabled: bool) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.trace_enabled = enabled;
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_trace_clear(machine: *mut Machine) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.trace.clear();
    true
}

/// # Safety
/// `out` must point to `capacity` writable entries and not overlap the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_trace_read(
    machine: *const Machine,
    out: *mut TraceEntry,
    capacity: usize,
) -> usize {
    let Some(machine) = machine.as_ref() else { return 0; };
    if capacity == 0 || out.is_null() { return 0; }
    let count = capacity.min(machine.trace.len());
    let dest = std::slice::from_raw_parts_mut(out, count);
    for (target, entry) in dest.iter_mut().zip(machine.trace.iter().skip(machine.trace.len() - count)) {
        *target = *entry;
    }
    count
}

/// # Safety
/// `machine` and `out` must be valid, non-overlapping pointers.
#[no_mangle]
pub unsafe extern "C" fn p65_registers(machine: *const Machine, out: *mut Registers) -> bool {
    let (Some(machine), Some(out)) = (machine.as_ref(), out.as_mut()) else { return false; };
    let s = machine.cpu.snapshot();
    *out = Registers { cycles: s.cycles, instructions: s.instructions, pc: s.pc, a: s.a, x: s.x, y: s.y,
                       sp: s.sp, p: s.p, halted: s.halted as u8, waiting: s.waiting as u8 };
    true
}

/// Debugger read without device side effects; unmapped addresses return false.
/// # Safety
/// `machine` and `out` must be valid, non-overlapping pointers.
#[no_mangle]
pub unsafe extern "C" fn p65_peek_memory(machine: *const Machine, addr: u16, out: *mut u8) -> bool {
    let (Some(machine), Some(out)) = (machine.as_ref(), out.as_mut()) else { return false; };
    let Some(value) = machine.bus.peek(addr) else { return false; };
    *out = value;
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_write_ram(machine: *mut Machine, addr: u16, value: u8) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    if addr >= 0xc000 { return false; }
    machine.bus.write(addr, value);
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_set_pc(machine: *mut Machine, address: u16) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    if machine.cpu.halted || machine.cpu.waiting { return false; }
    machine.cpu.pc = address;
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_set_register8(machine: *mut Machine, register: u8, value: u8) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    match register {
        0 => machine.cpu.a = value,
        1 => machine.cpu.x = value,
        2 => machine.cpu.y = value,
        3 => machine.cpu.sp = value,
        4 => machine.cpu.p = value | 0x20,
        _ => return false,
    }
    true
}

/// # Safety
/// `out` must point to `len` writable pixels, not overlapping the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_video(machine: *const Machine, out: *mut u32, len: usize) -> bool {
    let Some(machine) = machine.as_ref() else { return false; };
    if out.is_null() || len != picovga::WIDTH * picovga::HEIGHT { return false; }
    machine.bus.picovga.render(std::slice::from_raw_parts_mut(out, len));
    true
}

/// # Safety
/// Both output pointers must address `len` writable, non-overlapping bytes,
/// and must not overlap the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_video_memory(
    machine: *const Machine,
    vram: *mut u8,
    cram: *mut u8,
    len: usize,
) -> bool {
    let Some(machine) = machine.as_ref() else { return false; };
    let (source_vram, source_cram) = machine.bus.picovga.memory();
    if vram.is_null() || cram.is_null() || len != source_vram.len() { return false; }
    std::slice::from_raw_parts_mut(vram, len).copy_from_slice(source_vram);
    std::slice::from_raw_parts_mut(cram, len).copy_from_slice(source_cram);
    true
}

/// # Safety
/// `machine` must point to a live, exclusively accessed machine.
#[no_mangle]
pub unsafe extern "C" fn p65_video_edit_cell(
    machine: *mut Machine,
    index: usize,
    character: u8,
    attribute: u8,
) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    machine.bus.picovga.edit_cell(index, character, attribute)
}

/// # Safety
/// `data` must point to `len` readable bytes and not overlap the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_serial_send(machine: *mut Machine, data: *const u8, len: usize) -> bool {
    let Some(machine) = machine.as_mut() else { return false; };
    if len == 0 { return true; }
    if data.is_null() { return false; }
    let mut io = machine.bus.acia.io.lock().expect("ACIA lock poisoned");
    if len > SERIAL_RX_LIMIT.saturating_sub(io.rx_buf.len()) { return false; }
    let bytes = std::slice::from_raw_parts(data, len);
    io.rx_buf.extend(bytes);
    true
}

/// # Safety
/// `out` must point to `capacity` writable bytes and not overlap the machine.
#[no_mangle]
pub unsafe extern "C" fn p65_serial_receive(machine: *mut Machine, out: *mut u8, capacity: usize) -> usize {
    let Some(machine) = machine.as_mut() else { return 0; };
    if capacity == 0 || out.is_null() { return 0; }
    let bytes = std::slice::from_raw_parts_mut(out, capacity);
    let mut io = machine.bus.acia.io.lock().expect("ACIA lock poisoned");
    let count = bytes.len().min(io.tx_buf.len());
    for byte in &mut bytes[..count] {
        *byte = io.tx_buf.pop_front().expect("ACIA queue length changed");
    }
    count
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[ignore = "requires built AppartusOS ROM and PicoVGA stress binary"]
    fn picovga_stress_program_runs_against_real_firmware() {
        let rom = std::fs::read(std::env::var("P65_TEST_APPARTUS_ROM").expect("P65_TEST_APPARTUS_ROM"))
            .expect("read AppartusOS ROM");
        let program = std::fs::read(std::env::var("P65_TEST_PICO_BIN").expect("P65_TEST_PICO_BIN"))
            .expect("read PicoVGA stress binary");
        assert_eq!(rom.len(), 8192);
        assert!(!program.is_empty() && program.len() <= 0xc000 - 0x3100);
        for sprite_protocol in [false, true] {
            run_stress(&rom, &program, sprite_protocol);
        }
    }

    fn run_stress(rom: &[u8], program: &[u8], sprite_protocol: bool) {
        let mut machine = Machine::new();
        machine.bus.picovga.set_sprite_protocol(sprite_protocol);
        machine.bus.rom.load(rom);
        machine.cpu.reset(&mut machine.bus);
        let mut booted = false;
        for i in 0..3_000_000 {
            machine.step(false);
            if i % 1024 == 0 {
                let io = machine.bus.acia.io.lock().unwrap();
                if io.tx_buf.iter().copied().collect::<Vec<_>>().windows(2).any(|s| s == b"> ") {
                    booted = true;
                    break;
                }
            }
        }
        assert!(booted, "AppartusOS shell did not boot");
        assert!(!machine.cpu.halted && !machine.cpu.waiting);
        for (i, &byte) in program.iter().enumerate() {
            machine.bus.write(0x3100 + i as u16, byte);
        }
        machine.cpu.pc = 0x3100;
        machine.cpu.sp = 0xfd;
        machine.bus.write(0x01fe, 0xfd);
        machine.bus.write(0x01ff, 0x02);
        let mut returned = false;
        for _ in 0..150_000_000 {
            if machine.cpu.pc == 0x02fe {
                returned = true;
                break;
            }
            machine.step(false);
        }
        assert!(returned, "stress program did not return");
        let (characters, _) = machine.bus.picovga.memory();
        assert!(characters.windows(b"ALL PHASES PASSED".len())
            .any(|window| window == b"ALL PHASES PASSED"), "missing summary on PicoVGA");
        let io = machine.bus.acia.io.lock().unwrap();
        let output: Vec<_> = io.tx_buf.iter().copied().collect();
        assert!(output.windows(b"PicoVGA stress test COMPLETE!".len())
            .any(|window| window == b"PicoVGA stress test COMPLETE!"), "missing completion message");
    }

    #[test]
    fn serial_input_limit_rejects_whole_write() {
        let mut machine = Machine::new();
        let data = vec![0x41; SERIAL_RX_LIMIT];
        assert!(unsafe { p65_serial_send(&mut machine, data.as_ptr(), data.len()) });
        let extra = [0x42, 0x43];
        assert!(!unsafe { p65_serial_send(&mut machine, extra.as_ptr(), extra.len()) });
        {
            let mut io = machine.bus.acia.io.lock().unwrap();
            assert_eq!(io.rx_buf.len(), SERIAL_RX_LIMIT);
            assert_eq!(io.rx_buf.pop_front(), Some(0x41));
            assert_eq!(io.rx_buf.pop_front(), Some(0x41));
        }
        assert!(unsafe { p65_serial_send(&mut machine, extra.as_ptr(), extra.len()) });
        let io = machine.bus.acia.io.lock().unwrap();
        assert_eq!(io.rx_buf.len(), SERIAL_RX_LIMIT);
        assert_eq!(io.rx_buf.back(), Some(&0x43));
    }

    #[test]
    fn trace_records_only_executed_instructions_and_is_bounded() {
        let mut machine = Machine::new();
        machine.cpu.pc = 0x0200;
        machine.bus.write(0x0200, 0xea);
        machine.bus.write(0x0201, 0x80);
        machine.bus.write(0x0202, 0xfd);
        machine.trace_enabled = true;
        machine.breakpoints.insert(0x0200);
        machine.step(true);
        assert!(machine.trace.is_empty());
        machine.breakpoints.clear();
        for _ in 0..(TRACE_LIMIT + 10) { machine.step(false); }
        assert_eq!(machine.trace.len(), TRACE_LIMIT);
        assert_eq!(machine.trace.back().unwrap().opcode, 0x80);
        assert_eq!(machine.trace.back().unwrap().pc, 0x0201);
        machine.trace_enabled = false;
        machine.step(false);
        assert_eq!(machine.trace.back().unwrap().pc, 0x0201);
    }

    #[test]
    fn breakpoint_stops_at_interrupt_vector_before_handler_fetch() {
        let mut machine = Machine::new();
        let mut rom = [0xea; 8192];
        rom[0x1ffe] = 0x00;
        rom[0x1fff] = 0xe1;
        machine.bus.rom.load(&rom);
        machine.cpu.pc = 0xe000;
        machine.cpu.p &= !0x04;
        machine.irq = true;
        machine.trace_enabled = true;
        machine.breakpoints.insert(0xe100);
        assert_eq!(machine.step(true), 7);
        assert!(machine.break_hit);
        assert_eq!(machine.cpu.pc, 0xe100);
        assert_eq!(machine.cpu.cycles, 7);
        assert!(machine.trace.is_empty());
        assert_eq!(machine.step(false), 2);
        assert_eq!(machine.cpu.pc, 0xe101);
        assert_eq!(machine.trace.back().unwrap().pc, 0xe100);
        assert_eq!(machine.trace.back().unwrap().opcode, 0xea);
    }

    #[test]
    fn watchpoints_report_modeled_access_after_instruction_without_debugger_hits() {
        let mut machine = Machine::new();
        machine.cpu.pc = 0x0200;
        // LDA $1234; STA $1235; NOP
        for (offset, value) in [0xad, 0x34, 0x12, 0x8d, 0x35, 0x12, 0xea].into_iter().enumerate() {
            machine.bus.write(0x0200 + offset as u16, value);
        }
        machine.bus.write(0x1234, 0x5a);
        assert!(machine.bus.set_watchpoint(0x1234, bus::WATCH_READ));
        assert!(machine.bus.set_watchpoint(0x1235, bus::WATCH_WRITE));
        assert!(!machine.bus.set_watchpoint(0x1235, 4));
        assert_eq!(machine.bus.peek(0x1234), Some(0x5a));
        assert!(!machine.bus.watchpoint_hit());
        machine.step(true);
        assert!(machine.break_hit);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0x1234, value: 0x5a, access: bus::WATCH_READ,
        }));
        assert_eq!(machine.cpu.pc, 0x0203);
        machine.step(true);
        assert!(machine.break_hit);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0x1235, value: 0x5a, access: bus::WATCH_WRITE,
        }));
        assert_eq!(machine.bus.peek(0x1235), Some(0x5a));
        assert_eq!(machine.cpu.pc, 0x0206);
        machine.cpu.pc = 0x0200;
        machine.step(false);
        assert!(!machine.break_hit);
        assert!(machine.watch_hit.is_none());
        assert!(machine.bus.set_watchpoint(0x1234, 0));
        machine.cpu.pc = 0x0200;
        machine.step(true);
        assert!(!machine.break_hit);
    }

    #[test]
    fn watchpoint_during_interrupt_stops_before_handler_instruction() {
        let mut machine = Machine::new();
        let mut rom = [0xea; 8192];
        rom[0x1ffe] = 0x00;
        rom[0x1fff] = 0xe1;
        machine.bus.rom.load(&rom);
        machine.cpu.pc = 0xe000;
        machine.cpu.p &= !0x04;
        machine.irq = true;
        machine.trace_enabled = true;
        assert!(machine.bus.set_watchpoint(0x01fd, bus::WATCH_WRITE));
        assert_eq!(machine.step(true), 7);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0x01fd, value: 0xe0, access: bus::WATCH_WRITE,
        }));
        assert_eq!(machine.cpu.pc, 0xe100);
        assert!(machine.trace.is_empty());
    }

    #[test]
    fn run_until_stops_at_interrupt_vector_without_persistent_breakpoint() {
        let mut machine = Machine::new();
        let mut rom = [0xea; 8192];
        rom[0x1ffe] = 0x00;
        rom[0x1fff] = 0xe1;
        machine.bus.rom.load(&rom);
        machine.cpu.pc = 0xe000;
        machine.cpu.p &= !0x04;
        machine.irq = true;
        assert_eq!(machine.step_until(true, Some(0xe100), None), 7);
        assert!(machine.break_hit);
        assert_eq!(machine.cpu.pc, 0xe100);
        assert_eq!(machine.step(true), 2);
        assert!(!machine.break_hit);
        assert_eq!(machine.cpu.pc, 0xe101);
    }

    #[test]
    fn stack_guard_is_checked_after_interrupt_entry() {
        for (stack, expected_break, cycles, pc) in [(0xfa, true, 7, 0xe100),
                                                     (0xfd, false, 9, 0xe101)] {
            let mut machine = Machine::new();
            let mut rom = [0xea; 8192];
            rom[0x1ffe] = 0x00;
            rom[0x1fff] = 0xe1;
            machine.bus.rom.load(&rom);
            machine.cpu.pc = 0xe000;
            machine.cpu.p &= !0x04;
            machine.irq = true;
            assert_eq!(machine.step_until(true, Some(0xe100), Some(stack)), cycles);
            assert_eq!(machine.break_hit, expected_break);
            assert_eq!(machine.cpu.pc, pc);
        }
    }

    #[test]
    fn video_log_records_cpu_writes_at_instruction_start_and_is_bounded() {
        let mut machine = Machine::new();
        machine.cpu.pc = 0x0200;
        // LDA #$41; STA $CF08 (mirrored DATA)
        for (offset, value) in [0xa9, 0x41, 0x8d, 0x08, 0xcf].into_iter().enumerate() {
            machine.bus.write(0x0200 + offset as u16, value);
        }
        machine.bus.enable_video_log(true);
        machine.bus.write(0xcf00, b'Z');
        assert!(machine.bus.video_log().is_empty());
        machine.step(false);
        machine.step(false);
        assert_eq!(machine.bus.video_log().back(), Some(&VideoWrite {
            cycles: 2, address: 0xcf08, value: 0x41,
        }));
        machine.bus.begin_cpu_access(10);
        for i in 0..(bus::VIDEO_LOG_LIMIT + 1) {
            machine.bus.write(0xcf06, i as u8);
        }
        machine.bus.end_cpu_access();
        assert_eq!(machine.bus.video_log().len(), bus::VIDEO_LOG_LIMIT);
        assert_eq!(machine.bus.video_log().front().unwrap().value, 1);
        machine.bus.enable_video_log(false);
        machine.bus.begin_cpu_access(20);
        machine.bus.write(0xcf06, 0xff);
        machine.bus.end_cpu_access();
        assert_eq!(machine.bus.video_log().back().unwrap().cycles, 10);
        machine.bus.clear_video_log();
        assert!(machine.bus.video_log().is_empty());
    }

    #[test]
    fn sprite_log_reports_applied_and_rejected_commands_without_guessing() {
        let mut machine = Machine::new();
        machine.bus.enable_video_log(true);
        machine.bus.begin_cpu_access(123);
        for byte in [0x1b, 2, 3, 0x2c, 1, 11, 1, 0x1b, 0x7f,
                     0x1b, 2, 4, 0, 0, 0, 1] {
            machine.bus.write(0xcf00, byte);
        }
        for byte in [0x1b, 1, 0, 10, 0, 20, 5].into_iter()
            .chain(0..32).chain(std::iter::once(1)) {
            machine.bus.write(0xcf00, byte);
        }
        for byte in [0x1b, 3, 1, 0, 0, 5].into_iter()
            .chain(0..128).chain(std::iter::once(1)) {
            machine.bus.write(0xcf00, byte);
        }
        machine.bus.end_cpu_access();
        let events: Vec<_> = machine.bus.sprite_log().iter().copied().collect();
        assert_eq!(events.len(), 5);
        assert_eq!((events[0].cycles, events[0].opcode, events[0].sprite, events[0].x,
                    events[0].y, events[0].visible, events[0].status), (123, 2, 3, 300, 11, 1, 1));
        assert_eq!((events[1].opcode, events[1].status), (0x7f, 2));
        assert_eq!((events[2].sprite, events[2].status), (4, 3));
        assert_eq!((events[3].opcode, events[3].bitmap_len, events[3].color), (1, 32, 5));
        assert_eq!(events[3].bitmap[..32], (0..32).collect::<Vec<u8>>());
        assert_eq!((events[4].opcode, events[4].bitmap_len, events[4].bitmap[127]), (3, 128, 127));
        machine.bus.clear_video_log();
        assert!(machine.bus.sprite_log().is_empty());
    }

    #[test]
    fn watchpoints_capture_first_cpu_access_including_io_and_opcode_fetch() {
        let mut machine = Machine::new();
        machine.cpu.pc = 0x0200;
        // LDA $C800; INC $1234
        for (offset, value) in [0xad, 0x00, 0xc8, 0xee, 0x34, 0x12].into_iter().enumerate() {
            machine.bus.write(0x0200 + offset as u16, value);
        }
        machine.bus.acia.rx_data = 0x42;
        machine.bus.acia.rdrf = true;
        machine.bus.set_watchpoint(0xc800, bus::WATCH_READ);
        assert_eq!(machine.bus.peek(0xc800), Some(0x42));
        machine.step(true);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0xc800, value: 0x42, access: bus::WATCH_READ,
        }));
        assert!(!machine.bus.acia.rdrf);
        machine.bus.set_watchpoint(0x1234, bus::WATCH_READ | bus::WATCH_WRITE);
        machine.bus.write(0x1234, 0x10);
        machine.step(true);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0x1234, value: 0x10, access: bus::WATCH_READ,
        }));
        assert_eq!(machine.bus.peek(0x1234), Some(0x11));
        machine.cpu.pc = 0x0200;
        machine.bus.set_watchpoint(0x0200, bus::WATCH_READ);
        machine.step(true);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0x0200, value: 0xad, access: bus::WATCH_READ,
        }));
    }

    #[test]
    fn overlapping_watch_ranges_are_independent_and_bounded() {
        let mut machine = Machine::new();
        machine.cpu.pc = 0x0200;
        // STA $1235
        for (offset, value) in [0x8d, 0x35, 0x12].into_iter().enumerate() {
            machine.bus.write(0x0200 + offset as u16, value);
        }
        machine.cpu.a = 0x42;
        assert!(machine.bus.set_watchpoint_range(0x1234, 0x1236, bus::WATCH_READ));
        assert!(machine.bus.set_watchpoint_range(0x1235, 0x1237, bus::WATCH_WRITE));
        assert!(!machine.bus.set_watchpoint_range(0x1237, 0x1235, bus::WATCH_WRITE));
        assert!(machine.bus.set_watchpoint_range(0x1234, 0x1236, 0));
        machine.step(true);
        assert_eq!(machine.watch_hit, Some(WatchHit {
            address: 0x1235, value: 0x42, access: bus::WATCH_WRITE,
        }));
        assert!(machine.bus.set_watchpoint_range(0x1235, 0x1237, 0));
        for i in 0..bus::WATCHPOINT_LIMIT {
            assert!(machine.bus.set_watchpoint(i as u16, bus::WATCH_READ));
        }
        assert!(!machine.bus.set_watchpoint(0xffff, bus::WATCH_READ));
        assert!(machine.bus.set_watchpoint(0, bus::WATCH_WRITE));
        assert!(machine.bus.set_watchpoint(0, 0));
        assert!(machine.bus.set_watchpoint(0xffff, bus::WATCH_READ));
    }

    #[test]
    fn debugger_peek_does_not_consume_or_acknowledge_devices() {
        let mut machine = Machine::new();
        machine.bus.acia.rx_data = 0x5a;
        machine.bus.acia.rdrf = true;
        machine.bus.via1.ifr = 0xc0;
        machine.bus.vdp.status = 0x80;
        machine.bus.vdp.irq = true;
        machine.bus.write(0xcf03, b'A');
        machine.bus.write(0xcf01, 0);
        assert_eq!(machine.bus.peek(0xc800), Some(0x5a));
        assert!(machine.bus.acia.rdrf);
        assert_eq!(machine.bus.peek(0xcc04), Some(0xff));
        assert_eq!(machine.bus.via1.ifr, 0xc0);
        assert_eq!(machine.bus.peek(0xc001), Some(0x80));
        assert!(machine.bus.vdp.irq);
        assert_eq!(machine.bus.peek(0xcf03), Some(b'A'));
        assert_eq!(machine.bus.peek(0xcf01), Some(0));
        assert_eq!(machine.bus.peek(0xce00), None);
        assert_eq!(machine.bus.read(0xc800), 0x5a);
        assert!(!machine.bus.acia.rdrf);
    }
}

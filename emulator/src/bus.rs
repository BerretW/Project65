/// System bus with selectable v10.2.1 and v11.1.1 BigBoard address decoding.
///
/// v10.2.1 memory map:
///   $0000–$7FFF  IC6  RAM lo  (32 KB)
///   $8000–$BFFF  IC7  RAM hi  (32 KB)
///   $C000–$C3FF  TMS9918A expansion video
///   $C400–$C7FF  IRQ latch
///   $C800–$CBFF  ACIA R6551
///   $CC00–$CC7F  VIA1 (IC18, NMI source)
///   $CC80–$CCFF  VIA2 (IC16, IRQ1 source)
///   $CD00–$CDFF  SAA1099
///   $CE00–$CEFF  ISA DEV1 (stub)
///   $CF00–$CFFF  PicoVGA (registers mirrored every 8 bytes)
///   $D000–$DFFF  ISA extended (stub)
///   $E000–$FFFF  ROM EEPROM (8 KB, mirrored)
///
/// v11.1.1 uses 32 KB internal RAM, open-bus MMU windows at $8000-$BFFF,
/// 16-byte I/O chip-selects at $C000-$C0FF, and a 16 KB ROM bank at $C100-$FFFF.

use crate::ram::Ram;
use crate::rom::Rom;
use crate::acia::Acia;
use crate::via::Via;
use crate::irq_latch::IrqLatch;
use crate::tms9918a::Tms9918a;
use crate::saa1099::Saa1099;
use crate::picovga::{PicoVga, SpriteCommand};
use std::collections::{BTreeMap, VecDeque};

pub const WATCH_READ: u8 = 1;
pub const WATCH_WRITE: u8 = 2;
pub const WATCHPOINT_LIMIT: usize = 64;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum BoardRevision {
    #[default]
    V10_2_1,
    V11_1_1,
}

impl BoardRevision {
    pub fn name(self) -> &'static str {
        match self {
            Self::V10_2_1 => "10-2-1",
            Self::V11_1_1 => "11-1-1",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExpansionDevice {
    PicoVga,
    Tms9918a,
    Saa1099,
}

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct WatchHit {
    pub address: u16,
    pub value: u8,
    pub access: u8,
}

pub const VIDEO_LOG_LIMIT: usize = 2048;
pub const SPRITE_LOG_LIMIT: usize = 256;

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VideoWrite {
    pub cycles: u64,
    pub address: u16,
    pub value: u8,
}

// ── Address-decoder chip family ───────────────────────────────────────────────
//
// IC9 and IC11 on the BigBoard are 74HCT139N (decoder ICs).
// IC10/IC12/IC21 are 74AC00/32 — those are fixed-fast; we model only the decoders.
// Total decode chain for worst-case IO path:
//   IC11 sec1 + IC11 sec2 + IC9 sec1 + IC9 sec2  = 4 stages of `tpd`
//   IC10/IC12 NAND/NOR final stage ≈ 7 ns (AC fixed)

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ChipFamily { LS, ALS, HCT, HC, AC, ACT }

impl ChipFamily {
    /// Typical propagation delay [ns] for one 74xxx139 stage.
    pub fn tpd_ns(self) -> u32 {
        match self {
            ChipFamily::LS  => 25,
            ChipFamily::ALS => 11,
            ChipFamily::HCT => 16,
            ChipFamily::HC  => 12,
            ChipFamily::AC  =>  7,
            ChipFamily::ACT =>  7,
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            ChipFamily::LS  => "LS",
            ChipFamily::ALS => "ALS",
            ChipFamily::HCT => "HCT",
            ChipFamily::HC  => "HC",
            ChipFamily::AC  => "AC",
            ChipFamily::ACT => "ACT",
        }
    }
}

impl std::str::FromStr for ChipFamily {
    type Err = String;
    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s.to_uppercase().as_str() {
            "LS"  => Ok(ChipFamily::LS),
            "ALS" => Ok(ChipFamily::ALS),
            "HCT" => Ok(ChipFamily::HCT),
            "HC"  => Ok(ChipFamily::HC),
            "AC"  => Ok(ChipFamily::AC),
            "ACT" => Ok(ChipFamily::ACT),
            other => Err(format!("Neznámá rodina '{}'. Platné: LS, ALS, HCT, HC, AC, ACT", other)),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum TimingStatus { Ok, Marginal, Fail }

pub struct Bus {
    pub revision:    BoardRevision,
    pub ram_lo:      Ram,
    pub ram_hi:      Ram,
    pub rom:         Rom,
    pub acia:        Acia,
    pub via1:        Via,        // $CC00-$CC7F — NMI
    pub via2:        Via,        // $CC80-$CCFF — IRQ1
    pub irq_latch:   IrqLatch,
    pub vdp:         Tms9918a,  // $C000-$C001 (EXP_TMS9918A_V1 ISA)
    pub saa:         Saa1099,   // $CD00-$CD01 (ISA DEV0)
    pub picovga:     PicoVga,   // $CF00-$CFFF (ISA DEV2)
    expansion_slots: [Option<ExpansionDevice>; 16],
    pub chip_family: ChipFamily,
    watchpoints: BTreeMap<(u16, u16), u8>,
    watch_masks: Box<[u8; 65536]>,
    watch_armed: bool,
    watch_hit: Option<WatchHit>,
    video_log_enabled: bool,
    cpu_access_cycles: Option<u64>,
    video_log: VecDeque<VideoWrite>,
    sprite_log: VecDeque<SpriteCommand>,
}

impl Bus {
    pub fn new(acia: Acia) -> Self {
        Self::with_revision(acia, BoardRevision::V10_2_1)
    }

    pub fn with_revision(acia: Acia, revision: BoardRevision) -> Self {
        Self {
            revision,
            ram_lo:      Ram::new(0x0000, 0x8000),
            ram_hi:      Ram::new(0x8000, 0x4000),
            rom:         Rom::new(),
            acia,
            via1:        Via::new(true),   // drives NMI
            via2:        Via::new(false),  // drives IRQ
            irq_latch:   IrqLatch::new(),
            vdp:         Tms9918a::default(),
            saa:         Saa1099::default(),
            picovga:     PicoVga::default(),
            expansion_slots: [None; 16],
            chip_family: ChipFamily::HCT,  // default — actual board uses 74HCT139
            watchpoints: BTreeMap::new(),
            watch_masks: Box::new([0; 65536]),
            watch_armed: false,
            watch_hit: None,
            video_log_enabled: false,
            cpu_access_cycles: None,
            video_log: VecDeque::new(),
            sprite_log: VecDeque::new(),
        }
    }

    pub fn load_rom(&mut self, bytes: &[u8]) -> bool {
        match self.revision {
            BoardRevision::V10_2_1 => self.rom.load_classic(bytes),
            BoardRevision::V11_1_1 => self.rom.load_v11(bytes),
        }
    }

    /// Attach one emulated card to a v11 GAL chip-select output (CS3-CS15).
    pub fn assign_expansion_slot(&mut self, slot: u8, device: ExpansionDevice) -> bool {
        if self.revision != BoardRevision::V11_1_1 || !(3..=15).contains(&slot) {
            return false;
        }
        if self.expansion_slots[slot as usize].is_some()
            || self.expansion_slots.iter().any(|assigned| *assigned == Some(device)) {
            return false;
        }
        self.expansion_slots[slot as usize] = Some(device);
        true
    }

    pub fn expansion_slot(&self, device: ExpansionDevice) -> Option<u8> {
        self.expansion_slots.iter().position(|assigned| *assigned == Some(device))
            .map(|slot| slot as u8)
    }

    fn v11_expansion_device(&self, addr: u16) -> Option<ExpansionDevice> {
        if !(0xc030..=0xc0ff).contains(&addr) {
            return None;
        }
        let slot = ((addr >> 4) & 0x0f) as usize;
        self.expansion_slots[slot]
    }

    pub fn set_watchpoint(&mut self, address: u16, mask: u8) -> bool {
        self.set_watchpoint_range(address, address, mask)
    }

    pub fn set_watchpoint_range(&mut self, start: u16, end: u16, mask: u8) -> bool {
        if start > end || mask & !(WATCH_READ | WATCH_WRITE) != 0 { return false; }
        let range = (start, end);
        if mask == 0 {
            self.watchpoints.remove(&range);
        } else {
            if self.watchpoints.len() == WATCHPOINT_LIMIT && !self.watchpoints.contains_key(&range) {
                return false;
            }
            self.watchpoints.insert(range, mask);
        }
        self.watch_masks.fill(0);
        for (&(first, last), &access) in &self.watchpoints {
            for entry in &mut self.watch_masks[first as usize..=last as usize] {
                *entry |= access;
            }
        }
        true
    }

    pub fn enable_video_log(&mut self, enabled: bool) {
        self.video_log_enabled = enabled;
    }

    pub fn clear_video_log(&mut self) {
        self.video_log.clear();
        self.sprite_log.clear();
    }

    pub fn video_log(&self) -> &VecDeque<VideoWrite> {
        &self.video_log
    }

    pub fn sprite_log(&self) -> &VecDeque<SpriteCommand> {
        &self.sprite_log
    }

    pub fn begin_cpu_access(&mut self, cycles: u64) {
        self.cpu_access_cycles = Some(cycles);
    }

    pub fn end_cpu_access(&mut self) {
        self.cpu_access_cycles = None;
    }

    pub fn start_watchpoints(&mut self, enabled: bool) {
        self.watch_hit = None;
        self.watch_armed = enabled && !self.watchpoints.is_empty();
    }

    pub fn stop_watchpoints(&mut self) -> Option<WatchHit> {
        self.watch_armed = false;
        self.watch_hit.take()
    }

    pub fn watchpoint_hit(&self) -> bool {
        self.watch_hit.is_some()
    }

    fn watch_access(&mut self, address: u16, value: u8, access: u8) {
        if self.watch_armed && self.watch_hit.is_none()
            && self.watch_masks[address as usize] & access != 0 {
            self.watch_hit = Some(WatchHit { address, value, access });
        }
    }

    // ── Timing analysis ───────────────────────────────────────────────────────

    /// Total address-decode delay [ns] for worst-case IO path.
    /// 4 decoder stages × tpd + 7 ns (fixed AC gate).
    pub fn decode_delay_ns(&self) -> u32 {
        4 * self.chip_family.tpd_ns() + 7
    }

    /// Available time [ns] for address decoding at the given CPU speed.
    /// W65C02: address valid ~30 ns after Φ2↑, data must be stable 30 ns before Φ2↓.
    /// Available ≈ half_period − 60 ns.
    pub fn available_decode_ns(speed_hz: u64) -> u32 {
        if speed_hz == 0 || speed_hz == u64::MAX { return 9999; }
        let period_ns = 1_000_000_000u64 / speed_hz;
        (period_ns / 2).saturating_sub(60) as u32
    }

    pub fn timing_status(&self, speed_hz: u64) -> TimingStatus {
        let decode = self.decode_delay_ns();
        let avail  = Self::available_decode_ns(speed_hz);
        if avail >= decode * 3 / 2 { TimingStatus::Ok }
        else if avail >= decode    { TimingStatus::Marginal }
        else                       { TimingStatus::Fail }
    }

    /// Read an attached device without triggering register read side effects.
    pub fn peek(&self, addr: u16) -> Option<u8> {
        if self.revision == BoardRevision::V11_1_1 {
            return self.peek_v11(addr);
        }
        Some(match addr {
            0x0000..=0x7fff => self.ram_lo.read(addr),
            0x8000..=0xbfff => self.ram_hi.read(addr),
            0xc000..=0xc3ff => self.vdp.peek(addr - 0xc000),
            0xc400..=0xc7ff => self.irq_latch.read(addr),
            0xc800..=0xcbff => self.acia.peek(addr),
            0xcc00..=0xcc7f => self.via1.peek(addr - 0xcc00),
            0xcc80..=0xccff => self.via2.peek(addr - 0xcc80),
            0xcd00..=0xcdff => self.saa.read(addr - 0xcd00),
            0xce00..=0xceff | 0xd000..=0xdfff => return None,
            0xcf00..=0xcfff => self.picovga.peek(addr),
            0xe000..=0xffff => self.rom.read_classic(addr),
        })
    }

    pub fn read(&mut self, addr: u16) -> u8 {
        if self.revision == BoardRevision::V11_1_1 {
            let value = self.read_v11(addr);
            self.watch_access(addr, value, WATCH_READ);
            return value;
        }
        let value = match addr {
            0x0000..=0x7FFF => self.ram_lo.read(addr),
            0x8000..=0xBFFF => self.ram_hi.read(addr),
            0xC000..=0xC3FF => self.vdp.read(addr - 0xC000), // TMS9918A data/status
            0xC400..=0xC7FF => self.irq_latch.read(addr),
            0xC800..=0xCBFF => self.acia.read(addr),
            0xCC00..=0xCC7F => self.via1.read(addr - 0xCC00),
            0xCC80..=0xCCFF => self.via2.read(addr - 0xCC80),
            0xCD00..=0xCDFF => self.saa.read(addr - 0xCD00), // SAA1099 (write-only → 0xFF)
            0xCE00..=0xCEFF => 0xFF,
            0xCF00..=0xCFFF => self.picovga.read(addr),
            0xD000..=0xDFFF => 0xFF,
            0xE000..=0xFFFF => self.rom.read_classic(addr),
        };
        self.watch_access(addr, value, WATCH_READ);
        value
    }

    pub fn write(&mut self, addr: u16, val: u8) {
        let pico_write = if self.revision == BoardRevision::V11_1_1 {
            self.write_v11(addr, val);
            self.v11_expansion_device(addr) == Some(ExpansionDevice::PicoVga)
        } else {
            match addr {
                0x0000..=0x7FFF => self.ram_lo.write(addr, val),
                0x8000..=0xBFFF => self.ram_hi.write(addr, val),
                0xC000..=0xC3FF => self.vdp.write(addr - 0xC000, val), // TMS9918A
                0xC400..=0xC7FF => self.irq_latch.write(addr, val),
                0xC800..=0xCBFF => self.acia.write(addr, val),
                0xCC00..=0xCC7F => self.via1.write(addr - 0xCC00, val),
                0xCC80..=0xCCFF => self.via2.write(addr - 0xCC80, val),
                0xCD00..=0xCDFF => self.saa.write(addr - 0xCD00, val), // SAA1099
                0xCE00..=0xCEFF => {}
                0xCF00..=0xCFFF => self.picovga.write(addr, val),
                0xD000..=0xDFFF => {}
                0xE000..=0xFFFF => {}    // ROM — writes silently ignored
            }
            (0xcf00..=0xcfff).contains(&addr)
        };
        if pico_write {
            let sprite_event = self.picovga.take_sprite_event();
            if let Some(cycles) = self.cpu_access_cycles.filter(|_| self.video_log_enabled) {
                if self.video_log.len() == VIDEO_LOG_LIMIT { self.video_log.pop_front(); }
                self.video_log.push_back(VideoWrite { cycles, address: addr, value: val });
                if let Some(mut event) = sprite_event {
                    if self.sprite_log.len() == SPRITE_LOG_LIMIT { self.sprite_log.pop_front(); }
                    event.cycles = cycles;
                    self.sprite_log.push_back(event);
                }
            }
        }
        self.watch_access(addr, val, WATCH_WRITE);
    }

    /// Tick all peripherals by `cycles` CPU cycles.
    /// Returns (nmi_line, irq_line).
    pub fn tick(&mut self, cycles: u32) -> (bool, bool) {
        let acia_irq = self.acia.tick(cycles);
        let vdp_irq = self.vdp.tick(cycles) && match self.revision {
            BoardRevision::V10_2_1 => true,
            BoardRevision::V11_1_1 => self.expansion_slots
                .contains(&Some(ExpansionDevice::Tms9918a)),
        };

        let (via2_irq, _)  = self.via2.tick(cycles);
        let (_, via1_nmi)  = self.via1.tick(cycles);

        // Update IRQ latch
        // IRQ0 = ACIA, IRQ1 = VIA2, IRQ2 = VDP (TMS9918A on ISA slot)
        if acia_irq { self.irq_latch.assert(0); } else { self.irq_latch.deassert(0); }
        if via2_irq { self.irq_latch.assert(1); } else { self.irq_latch.deassert(1); }
        if vdp_irq  { self.irq_latch.assert(2); } else { self.irq_latch.deassert(2); }

        let irq = self.irq_latch.irq_active();
        (via1_nmi && self.revision == BoardRevision::V10_2_1, irq)
    }

    fn peek_v11(&self, addr: u16) -> Option<u8> {
        match addr {
            0x0000..=0x7fff => Some(self.ram_lo.read(addr)),
            0x8000..=0xbfff => None, // MMU windows belong to ISA expansion cards.
            0xc000..=0xc00f => Some(self.acia.peek(addr)),
            0xc010..=0xc01f => Some(self.via2.peek(addr - 0xc010)),
            0xc020..=0xc02f => Some(self.irq_latch.read_encoded()),
            0xc030..=0xc0ff => match self.v11_expansion_device(addr)? {
                ExpansionDevice::PicoVga => Some(self.picovga.peek(addr)),
                ExpansionDevice::Tms9918a => Some(self.vdp.peek(addr)),
                ExpansionDevice::Saa1099 => Some(self.saa.read(addr)),
            },
            0xc100..=0xffff => Some(self.rom.read_v11(addr)),
        }
    }

    fn read_v11(&mut self, addr: u16) -> u8 {
        match addr {
            0x0000..=0x7fff => self.ram_lo.read(addr),
            0x8000..=0xbfff => 0xff,
            0xc000..=0xc00f => self.acia.read(addr),
            0xc010..=0xc01f => self.via2.read(addr - 0xc010),
            0xc020..=0xc02f => self.irq_latch.read_encoded(),
            0xc030..=0xc0ff => match self.v11_expansion_device(addr) {
                Some(ExpansionDevice::PicoVga) => self.picovga.read(addr),
                Some(ExpansionDevice::Tms9918a) => self.vdp.read(addr),
                Some(ExpansionDevice::Saa1099) => self.saa.read(addr),
                None => 0xff,
            },
            0xc100..=0xffff => self.rom.read_v11(addr),
        }
    }

    fn write_v11(&mut self, addr: u16, val: u8) {
        match addr {
            0x0000..=0x7fff => self.ram_lo.write(addr, val),
            0xc000..=0xc00f => self.acia.write(addr, val),
            0xc010..=0xc01f => self.via2.write(addr - 0xc010, val),
            0xc030..=0xc0ff => match self.v11_expansion_device(addr) {
                Some(ExpansionDevice::PicoVga) => self.picovga.write(addr, val),
                Some(ExpansionDevice::Tms9918a) => self.vdp.write(addr, val),
                Some(ExpansionDevice::Saa1099) => self.saa.write(addr, val),
                None => {}
            },
            // CS2 enables reads from the IRQ latch; its value is captured by hardware.
            _ => {}
        }
    }

    /// Convenience: read a 16-bit word
    pub fn read16(&mut self, addr: u16) -> u16 {
        let lo = self.read(addr) as u16;
        let hi = self.read(addr.wrapping_add(1)) as u16;
        lo | (hi << 8)
    }

    /// Inspect up to `len` bytes without device read side effects.
    pub fn dump(&self, addr: u16, len: usize) -> Vec<u8> {
        (0..len as u16)
            .map(|i| self.peek(addr.wrapping_add(i)).unwrap_or(0xff))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{acia::AciaIo, cpu::Cpu};
    use std::sync::{Arc, Mutex};

    fn test_bus(revision: BoardRevision) -> Bus {
        Bus::with_revision(
            Acia::new(Arc::new(Mutex::new(AciaIo::default()))),
            revision,
        )
    }

    #[test]
    fn v11_decodes_base_ram_mmu_windows_and_io_pages() {
        let mut bus = test_bus(BoardRevision::V11_1_1);
        bus.write(0x7fff, 0x5a);
        assert_eq!(bus.read(0x7fff), 0x5a);

        for address in [0x8000, 0x9fff, 0xa000, 0xbfff] {
            bus.write(address, 0x12);
            assert_eq!(bus.read(address), 0xff);
            assert_eq!(bus.peek(address), None);
        }

        bus.write(0xc010, 0x6d);
        assert_eq!(bus.peek(0xc010), Some(0x6d));
        assert_eq!(bus.read(0xc020), 0x7f);
        assert_eq!(bus.read(0xc0ff), 0xff);
        assert_eq!(bus.peek(0xc0ff), None);
    }

    #[test]
    fn v11_maps_rom_bank_from_c100_through_ffff_and_keeps_8k_vectors_at_e000() {
        let mut bus = test_bus(BoardRevision::V11_1_1);
        let bank: Vec<u8> = (0..0x4000).map(|offset| (offset >> 8) as u8).collect();
        assert!(bus.load_rom(&bank));
        assert_eq!(bus.read(0xc100), 0x01);
        assert_eq!(bus.read(0xd000), 0x10);
        assert_eq!(bus.read(0xe000), 0x20);
        assert_eq!(bus.read(0xfffa), 0x3f);

        let legacy: Vec<u8> = (0..0x2000).map(|offset| (offset >> 8) as u8).collect();
        assert!(bus.load_rom(&legacy));
        assert_eq!(bus.read(0xc100), 0xff);
        assert_eq!(bus.read(0xe000), 0x00);
        assert_eq!(bus.read(0xfffa), 0x1f);
        assert!(!bus.load_rom(&[0; 0x3000]));
        assert_eq!(bus.read(0xfffa), 0x1f);
    }

    #[test]
    fn v11_expansion_cards_are_only_reachable_on_their_selected_chip_select() {
        let mut bus = test_bus(BoardRevision::V11_1_1);
        assert!(bus.assign_expansion_slot(3, ExpansionDevice::PicoVga));
        assert!(bus.assign_expansion_slot(4, ExpansionDevice::Tms9918a));
        assert!(bus.assign_expansion_slot(5, ExpansionDevice::Saa1099));
        assert!(!bus.assign_expansion_slot(3, ExpansionDevice::Tms9918a));
        assert!(!bus.assign_expansion_slot(2, ExpansionDevice::Saa1099));

        bus.write(0xc034, 0);
        bus.write(0xc035, 0);
        bus.write(0xc030, b'P');
        assert_eq!(bus.picovga.memory().0[0], b'P');

        bus.write(0xc041, 0);
        bus.write(0xc041, 0x40);
        bus.write(0xc040, 0x5a);
        assert_eq!(bus.vdp.vram[0], 0x5a);

        bus.write(0xc051, 0x05);
        bus.write(0xc050, 0xab);
        assert_eq!(bus.saa.amplitude[5], 0xab);

        assert_eq!(bus.peek(0xc060), None);
        assert_eq!(bus.read(0xc060), 0xff);
    }

    #[test]
    fn v11_routes_the_onboard_via_irq_but_has_no_via_nmi() {
        let mut bus = test_bus(BoardRevision::V11_1_1);
        bus.via1.ier = 0x40;
        bus.via1.t1_running = true;
        bus.via1.t1_counter = 0;
        bus.via2.ier = 0x40;
        bus.via2.t1_running = true;
        bus.via2.t1_counter = 0;

        let (nmi, irq) = bus.tick(1);
        assert!(!nmi);
        assert!(irq);
        assert_eq!(bus.irq_latch.active & 0x03, 0x02);
    }

    #[test]
    fn pico_bus_mirroring_and_debug_dump_have_no_read_side_effects() {
        let mut bus = Bus::new(Acia::new(Arc::new(Mutex::new(AciaIo::default()))));
        bus.write(0xcfff, 0);
        bus.write(0xcf08, b'X');
        bus.write(0xcf09, 0);
        bus.write(0xcf0a, 0);
        assert_eq!(bus.dump(0xcf03, 1), [b'X']);
        assert_eq!(bus.read(0xcf01), 0);
        assert_eq!(bus.read(0xcf0b), b'X');
        assert_eq!(bus.read(0xcf01), 1);
        assert_eq!(bus.read(0xce00), 0xff);
    }

    #[test]
    fn real_vga_test_program_displays_text_and_cram() {
        let mut bus = Bus::new(Acia::new(Arc::new(Mutex::new(AciaIo::default()))));
        let mut rom = [0xff; 8192];
        rom[0x1f18] = 0x60; // Stub the serial print routine with RTS.
        bus.rom.load(&rom);
        let program = include_bytes!("../../tools/vga_test/vga_test.bin");
        for (i, &byte) in program.iter().enumerate() {
            bus.write(0x3100 + i as u16, byte);
        }
        for (i, byte) in [0x20, 0x00, 0x31, 0xdb].into_iter().enumerate() {
            bus.write(0x0200 + i as u16, byte);
        }
        let mut cpu = Cpu::new();
        cpu.pc = 0x0200;
        cpu.sp = 0xff;
        for _ in 0..100_000 {
            if cpu.halted { break; }
            cpu.step(&mut bus);
        }
        assert!(cpu.halted, "VGA test program did not return");
        bus.write(0xcf01, 0);
        bus.write(0xcf02, 0);
        let title: Vec<_> = (0..20).map(|_| bus.read(0xcf03)).collect();
        assert_eq!(title, b"PicoVGA hardware tes");
        bus.write(0xcf01, 0x48);
        bus.write(0xcf02, 0x83);
        assert!((0..12).all(|_| bus.read(0xcf03) == 0x17));
    }
}

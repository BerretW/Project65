//! Optional external functional tests. Images are not distributed with Project65.
#![allow(dead_code)]

mod bus {
    pub struct Bus {
        pub memory: Vec<u8>,
    }

    impl Bus {
        pub fn read(&mut self, address: u16) -> u8 {
            self.memory[address as usize]
        }

        pub fn write(&mut self, address: u16, value: u8) {
            self.memory[address as usize] = value;
        }
    }
}

#[path = "../src/cpu.rs"]
mod cpu;

fn blank_bus() -> bus::Bus {
    bus::Bus { memory: vec![0; 65536] }
}

#[test]
fn decimal_adc_and_sbc_cover_all_valid_bcd_inputs() {
    let mut bus = blank_bus();
    let mut cpu = cpu::Cpu::new();
    let bcd = |n: u16| ((n / 10) << 4 | (n % 10)) as u8;
    for (opcode, subtract) in [(0x69, false), (0xe9, true)] {
        bus.memory[0x0200] = opcode;
        for lhs in 0..100u16 {
            for rhs in 0..100u16 {
                for carry in 0..=1u8 {
                    bus.memory[0x0201] = bcd(rhs);
                    cpu.pc = 0x0200;
                    cpu.a = bcd(lhs);
                    cpu.p = 0x28 | carry;
                    let elapsed = cpu.step(&mut bus);
                    let decimal = if subtract {
                        lhs as i16 - rhs as i16 - (1 - carry) as i16
                    } else {
                        lhs as i16 + rhs as i16 + carry as i16
                    };
                    let expected = bcd(decimal.rem_euclid(100) as u16);
                    let expected_carry = if subtract { decimal >= 0 } else { decimal >= 100 };
                    let overflow = if subtract {
                        let signed = bcd(lhs) as i8 as i16 - bcd(rhs) as i8 as i16
                            - (1 - carry) as i16;
                        !(-128..=127).contains(&signed)
                    } else {
                        let signed_digit = |digit: u16| {
                            if digit >= 8 { digit as i16 - 16 } else { digit as i16 }
                        };
                        let low_carry = (lhs % 10 + rhs % 10 + carry as u16 >= 10) as i16;
                        let high = signed_digit(lhs / 10) + signed_digit(rhs / 10) + low_carry;
                        !(-8..=7).contains(&high)
                    };
                    assert_eq!((cpu.a, cpu.p & 0xc3, elapsed),
                        (expected, (expected & 0x80) | u8::from(expected == 0) * 2
                            | u8::from(expected_carry) | (u8::from(overflow) << 6), 3),
                        "opcode={opcode:02x} A={lhs} operand={rhs} carry={carry}");
                }
            }
        }
    }
}

#[test]
fn decimal_overflow_invalid_bcd_and_page_cross_timing() {
    // Decimal flag behavior and W65C02 timing: https://www.6502.org/tutorials/decimal_mode.html
    let mut bus = blank_bus();
    let mut cpu = cpu::Cpu::new();
    for (opcode, a, value, carry, initial_v, result, overflow) in [
        (0x69, 0x90, 0x90, 0, false, 0x80, true),
        (0x69, 0x79, 0x00, 1, false, 0x80, true),
        (0xe9, 0x80, 0x01, 1, false, 0x79, true),
        (0xe9, 0x50, 0x01, 1, true, 0x49, false),
        (0xe9, 0x90, 0x0f, 1, false, 0x7b, false),
    ] {
        bus.memory[0x0200] = opcode;
        bus.memory[0x0201] = value;
        cpu.pc = 0x0200;
        cpu.a = a;
        cpu.p = 0x28 | carry | if initial_v { 0x40 } else { 0 };
        assert_eq!(cpu.step(&mut bus), 3);
        assert_eq!(cpu.a, result);
        assert_eq!(cpu.p & 0x40 != 0, overflow);
    }
    bus.memory[0x0201] = 0xff;
    bus.memory[0x0202] = 0x12;
    bus.memory[0x1300] = 1;
    for opcode in [0x7d, 0xfd] {
        bus.memory[0x0200] = opcode;
        for (decimal, expected_cycles) in [(false, 5), (true, 6)] {
            cpu.pc = 0x0200;
            cpu.x = 1;
            cpu.p = 0x20 | if decimal { 0x08 } else { 0 };
            assert_eq!(cpu.step(&mut bus), expected_cycles, "opcode={opcode:02x}");
        }
    }
}

#[test]
fn decimal_adds_one_cycle_for_every_adc_and_sbc_addressing_mode() {
    let mut bus = blank_bus();
    let mut cpu = cpu::Cpu::new();
    bus.memory[0x0201] = 0x20;
    bus.memory[0x0202] = 0x10;
    for (adc, sbc, base) in [
        (0x61, 0xe1, 6), (0x65, 0xe5, 3), (0x69, 0xe9, 2),
        (0x6d, 0xed, 4), (0x71, 0xf1, 5), (0x72, 0xf2, 5),
        (0x75, 0xf5, 4), (0x79, 0xf9, 4), (0x7d, 0xfd, 4),
    ] {
        for opcode in [adc, sbc] {
            bus.memory[0x0200] = opcode;
            for decimal in [false, true] {
                cpu.pc = 0x0200;
                cpu.x = 0;
                cpu.y = 0;
                cpu.p = 0x20 | if decimal { 0x08 } else { 0 };
                assert_eq!(cpu.step(&mut bus), base + u32::from(decimal),
                    "opcode={opcode:02x} decimal={decimal}");
            }
        }
    }
}

#[test]
fn decimal_adc_and_sbc_cover_all_byte_values() {
    let mut bus = blank_bus();
    let mut cpu = cpu::Cpu::new();
    let signed_nibble = |v: u8| {
        let high = (v >> 4) as i16;
        if high >= 8 { high - 16 } else { high }
    };
    for (opcode, subtract) in [(0x69, false), (0xe9, true)] {
        bus.memory[0x0200] = opcode;
        for lhs in 0..=255u8 {
            for rhs in 0..=255u8 {
                for carry in 0..=1u8 {
                    bus.memory[0x0201] = rhs;
                    cpu.pc = 0x0200;
                    cpu.a = lhs;
                    cpu.p = 0x28 | carry;
                    cpu.step(&mut bus);
                    let (result, carry_out, overflow) = if subtract {
                        let borrow = 1 - carry;
                        let binary = lhs as i16 - rhs as i16 - borrow as i16;
                        let low_borrow = (lhs & 15) < (rhs & 15) + borrow;
                        let result = (binary as u8)
                            .wrapping_sub(if binary < 0 { 0x60 } else { 0 })
                            .wrapping_sub(if low_borrow { 6 } else { 0 });
                        let signed = lhs as i8 as i16 - rhs as i8 as i16 - borrow as i16;
                        (result, binary >= 0, !(-128..=127).contains(&signed))
                    } else {
                        let low = (lhs & 15) as u16 + (rhs & 15) as u16 + carry as u16;
                        let low_carry = low >= 10;
                        let high = (lhs >> 4) as u16 + (rhs >> 4) as u16 + u16::from(low_carry);
                        let result = (((high + if high >= 10 { 6 } else { 0 }) << 4)
                            | ((low + if low_carry { 6 } else { 0 }) & 15)) as u8;
                        let signed_high = signed_nibble(lhs) + signed_nibble(rhs) + i16::from(low_carry);
                        (result, high >= 10, !(-8..=7).contains(&signed_high))
                    };
                    let flags = (result & 0x80) | (u8::from(overflow) << 6)
                        | (u8::from(result == 0) << 1) | u8::from(carry_out);
                    assert_eq!((cpu.a, cpu.p & 0xc3), (result, flags),
                        "opcode={opcode:02x} A={lhs:02x} operand={rhs:02x} carry={carry}");
                }
            }
        }
    }
}

#[test]
fn wai_wakes_on_masked_irq_without_vectoring() {
    let mut bus = blank_bus();
    bus.memory[0x0200] = 0xcb;
    bus.memory[0x0201] = 0xea;
    let mut cpu = cpu::Cpu::new();
    cpu.pc = 0x0200;
    assert_eq!(cpu.step(&mut bus), 3);
    assert!(cpu.waiting);
    cpu.poll_interrupts(&mut bus, false, false);
    assert!(cpu.waiting);
    cpu.step(&mut bus);
    assert_eq!(cpu.instructions, 1, "WAI idle is not another instruction");
    cpu.poll_interrupts(&mut bus, false, true);
    assert!(!cpu.waiting);
    assert_eq!(cpu.pc, 0x0201);
    assert_eq!(cpu.sp, 0xfd);
    cpu.step(&mut bus);
    assert_eq!(cpu.pc, 0x0202);
}

#[test]
fn nmi_has_priority_and_requires_a_new_edge() {
    let mut bus = blank_bus();
    bus.memory[0xfffa] = 0x00;
    bus.memory[0xfffb] = 0x30;
    bus.memory[0xfffe] = 0x00;
    bus.memory[0xffff] = 0x40;
    bus.memory[0x3000] = 0x40;
    let mut cpu = cpu::Cpu::new();
    cpu.pc = 0x1234;
    cpu.p = 0x28; // decimal enabled, IRQ unmasked
    cpu.poll_interrupts(&mut bus, true, true);
    assert_eq!(cpu.pc, 0x3000);
    assert_eq!(cpu.sp, 0xfa);
    assert_eq!(&bus.memory[0x01fb..=0x01fd], &[0x28, 0x34, 0x12]);
    assert_eq!(cpu.p & 0x0c, 0x04); // I set, decimal cleared
    assert_eq!(cpu.cycles, 7);
    cpu.step(&mut bus);
    assert_eq!(cpu.pc, 0x1234);
    assert_eq!(cpu.p & 0x0c, 0x08);
    cpu.poll_interrupts(&mut bus, true, false);
    assert_eq!(cpu.pc, 0x1234);
    cpu.poll_interrupts(&mut bus, false, false);
    cpu.poll_interrupts(&mut bus, true, false);
    assert_eq!(cpu.pc, 0x3000);
}

fn run_test(variable: &str, success: u16) {
    let path = std::env::var_os(variable).expect("set the test image environment variable");
    let memory = std::fs::read(path).expect("cannot read functional test image");
    assert_eq!(memory.len(), 65536, "test image must cover the entire 64 KiB address space");
    assert_eq!(
        &memory[success as usize..success as usize + 3],
        &[0x4c, success as u8, (success >> 8) as u8],
        "unexpected test image or success address"
    );
    let mut bus = bus::Bus { memory };
    let mut cpu = cpu::Cpu::new();
    cpu.pc = 0x0400;
    for instruction in 0..200_000_000_u64 {
        let pc = cpu.pc;
        if pc == success {
            println!("success at ${pc:04X} after {instruction} instructions");
            return;
        }
        cpu.step(&mut bus);
        assert_ne!(cpu.pc, pc, "test trapped at ${pc:04X}, A=${:02X} X=${:02X} Y=${:02X} P=${:02X} SP=${:02X}, after {instruction} instructions",
                   cpu.a, cpu.x, cpu.y, cpu.p, cpu.sp);
        assert!(!cpu.halted && !cpu.waiting, "CPU stopped at ${pc:04X}");
    }
    panic!("test exceeded instruction limit at ${:04X}", cpu.pc);
}

#[test]
#[ignore = "requires an external Klaus Dormann 6502 functional test image"]
fn klaus_6502_functional() {
    run_test("P65_KLAUS_6502_BIN", 0x3469);
}

#[test]
#[ignore = "requires an external Klaus Dormann 65C02 extended opcode test image"]
fn klaus_65c02_extended() {
    run_test("P65_KLAUS_65C02_BIN", 0x24f1);
}

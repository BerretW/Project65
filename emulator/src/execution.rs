use crate::{bus::Bus, cpu::Cpu};

pub fn poll_interrupts(cpu: &mut Cpu, bus: &mut Bus, nmi: &mut bool, irq: &mut bool) -> u32 {
    let before = cpu.cycles;
    cpu.poll_interrupts(bus, *nmi, *irq);
    let cycles = (cpu.cycles - before) as u32;
    if cycles != 0 {
        (*nmi, *irq) = bus.tick(cycles);
    }
    cycles
}

pub fn execute_instruction(cpu: &mut Cpu, bus: &mut Bus, nmi: &mut bool, irq: &mut bool) -> u32 {
    let before = cpu.cycles;
    let cycles = cpu.step(bus);
    if cpu.waiting && cpu.cycles == before {
        cpu.cycles += cycles as u64;
    }
    (*nmi, *irq) = bus.tick(cycles);
    cycles
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::acia::{Acia, AciaIo};
    use std::sync::{Arc, Mutex};

    #[test]
    fn peripheral_time_follows_instruction_and_interrupt_cycles() {
        let mut bus = Bus::new(Acia::new(Arc::new(Mutex::new(AciaIo::default()))));
        let mut cpu = Cpu::new();
        cpu.pc = 0x0200;
        cpu.p &= !0x04;
        bus.write(0x0200, 0xea);
        bus.write(0xcc84, 0x00);
        bus.write(0xcc85, 0x10);
        let mut nmi = false;
        let mut irq = false;
        assert_eq!(poll_interrupts(&mut cpu, &mut bus, &mut nmi, &mut irq), 0);
        assert_eq!(execute_instruction(&mut cpu, &mut bus, &mut nmi, &mut irq), 2);
        assert_eq!(bus.via2.t1_counter, 0x0ffe);
        irq = true;
        assert_eq!(poll_interrupts(&mut cpu, &mut bus, &mut nmi, &mut irq), 7);
        assert_eq!(bus.via2.t1_counter, 0x0ff7);
    }

    #[test]
    fn wai_idle_advances_clock_without_fetch() {
        let mut bus = Bus::new(Acia::new(Arc::new(Mutex::new(AciaIo::default()))));
        let mut cpu = Cpu::new();
        cpu.pc = 0x0200;
        bus.write(0x0200, 0xcb);
        let mut nmi = false;
        let mut irq = false;
        execute_instruction(&mut cpu, &mut bus, &mut nmi, &mut irq);
        assert!(cpu.waiting);
        let before = cpu.cycles;
        execute_instruction(&mut cpu, &mut bus, &mut nmi, &mut irq);
        assert_eq!(cpu.cycles, before + 1);
        assert_eq!(cpu.instructions, 1);
    }

    #[test]
    fn decimal_instruction_extra_cycle_reaches_peripherals() {
        let mut bus = Bus::new(Acia::new(Arc::new(Mutex::new(AciaIo::default()))));
        let mut cpu = Cpu::new();
        cpu.pc = 0x0200;
        bus.write(0x0200, 0xf8);
        bus.write(0x0201, 0x69);
        bus.write(0x0202, 0x01);
        bus.write(0xcc84, 0x00);
        bus.write(0xcc85, 0x10);
        let mut nmi = false;
        let mut irq = false;
        assert_eq!(execute_instruction(&mut cpu, &mut bus, &mut nmi, &mut irq), 2);
        assert_eq!(execute_instruction(&mut cpu, &mut bus, &mut nmi, &mut irq), 3);
        assert_eq!(bus.via2.t1_counter, 0x0ffb);
    }
}

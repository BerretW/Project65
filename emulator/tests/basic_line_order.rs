#![allow(dead_code)]

#[path = "../src/acia.rs"]
mod acia;
#[path = "../src/bus.rs"]
mod bus;
#[path = "../src/cpu.rs"]
mod cpu;
#[path = "../src/irq_latch.rs"]
mod irq_latch;
#[path = "../src/ram.rs"]
mod ram;
#[path = "../src/rom.rs"]
mod rom;
#[path = "../src/saa1099.rs"]
mod saa1099;
#[path = "../src/tms9918a.rs"]
mod tms9918a;
#[path = "../src/via.rs"]
mod via;

use std::sync::{Arc, Mutex};

struct Machine {
    cpu: cpu::Cpu,
    bus: bus::Bus,
    io: Arc<Mutex<acia::AciaIo>>,
}

impl Machine {
    fn new() -> Self {
        let io = Arc::new(Mutex::new(acia::AciaIo::default()));
        let mut bus = bus::Bus::new(acia::Acia::new(Arc::clone(&io)));
        let rom = std::fs::read(
            std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
                .join("..")
                .join("Firmware")
                .join("output")
                .join("APPARTUS_OS.bin"),
        )
        .expect("Build AppartusOS firmware before running this test");
        bus.rom.load(&rom);
        let mut cpu = cpu::Cpu::new();
        cpu.reset(&mut bus);
        Self { cpu, bus, io }
    }

    fn wait_for(&mut self, suffix: &[u8]) -> String {
        let mut output = Vec::new();
        for _ in 0..5_000_000 {
            let cycles = self.cpu.step(&mut self.bus);
            let (nmi, irq) = self.bus.tick(cycles);
            self.cpu.poll_interrupts(&mut self.bus, nmi, irq);
            output.extend(self.io.lock().unwrap().tx_buf.drain(..));
            if output.ends_with(suffix) {
                return String::from_utf8(output).unwrap();
            }
        }
        panic!("Timed out waiting for {:?}; output {:?}", suffix, output);
    }

    fn send_line(&mut self, line: &str, prompt: &[u8]) -> String {
        self.io.lock().unwrap().rx_buf.extend(line.bytes().chain([b'\r']));
        self.wait_for(prompt)
    }
}

#[test]
#[ignore = "requires a built AppartusOS ROM in Firmware/output"]
fn list_and_run_use_unsigned_16_bit_line_order() {
    let mut machine = Machine::new();
    machine.wait_for(b"> ");
    machine.send_line("BASIC", b"BASIC> ");
    for line in [
        "260 PRINT 260",
        "10 PRINT 10",
        "256 PRINT 256",
        "255 PRINT 255",
        "20 PRINT 20",
        "65535 PRINT 9",
        "512 PRINT 512",
        "511 PRINT 511",
        "270 PRINT 270",
        "256 PRINT 1",
        "256 PRINT 256",
        "512",
    ] {
        machine.send_line(line, b"BASIC> ");
    }
    let listing = machine.send_line("LIST", b"BASIC> ");
    let expected = [
        "10 PRINT 10",
        "20 PRINT 20",
        "255 PRINT 255",
        "256 PRINT 256",
        "260 PRINT 260",
        "270 PRINT 270",
        "511 PRINT 511",
        "65535 PRINT 9",
    ];
    let lines: Vec<_> = listing.lines().filter(|line| line.contains("PRINT")).collect();
    assert_eq!(lines, expected);

    let output = machine.send_line("RUN", b"BASIC> ");
    assert!(output.contains("\r\n10\r\n20\r\n255\r\n256\r\n260\r\n270\r\n511\r\n9\r\n"),
            "unexpected program output: {output:?}");
}

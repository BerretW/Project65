#![allow(dead_code)]

#[path = "../src/acia.rs"]
mod acia;
#[path = "../src/bus.rs"]
mod bus;
#[path = "../src/cpu.rs"]
mod cpu;
#[path = "../src/irq_latch.rs"]
mod irq_latch;
#[path = "../src/picovga.rs"]
mod picovga;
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
        let rom_path = std::env::var_os("P65_TEST_ROM")
            .map(std::path::PathBuf::from)
            .unwrap_or_else(|| {
                std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
                    .join("..")
                    .join("Firmware")
                    .join("output")
                    .join("APPARTUS_OS.bin")
            });
        let rom = std::fs::read(rom_path)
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

#[test]
#[ignore = "requires a built AppartusOS ROM in Firmware/output"]
fn read_data_in_inline_for_loop() {
    let mut machine = Machine::new();
    machine.wait_for(b"> ");
    machine.send_line("BASIC", b"BASIC> ");
    for line in [
        "10 FOR I=1 TO 32:READ B:POKE $0200+I,B:NEXT I",
        "20 DATA 1,128,3,192,7,224,15,240,31,248,63,252,127,254,255,255",
        "30 DATA 255,255,127,254,63,252,31,248,15,240,7,224,3,192,1,128",
        "40 FOR J=1 TO 32:PRINT PEEK($0200+J):NEXT J",
    ] {
        machine.send_line(line, b"BASIC> ");
    }

    let output = machine.send_line("RUN", b"BASIC> ");
    assert!(
        output.contains(
            "\r\n1\r\n128\r\n3\r\n192\r\n7\r\n224\r\n15\r\n240\r\n31\r\n248\r\n63\r\n252\r\n127\r\n254\r\n255\r\n255\r\n255\r\n255\r\n127\r\n254\r\n63\r\n252\r\n31\r\n248\r\n15\r\n240\r\n7\r\n224\r\n3\r\n192\r\n1\r\n128\r\n"
        ),
        "unexpected program output: {output:?}"
    );
}

#[test]
#[ignore = "requires a built AppartusOS ROM in Firmware/output"]
fn read_without_data_reports_error_and_keeps_basic_prompt() {
    let mut machine = Machine::new();
    machine.wait_for(b"> ");
    machine.send_line("BASIC", b"BASIC> ");
    machine.send_line("10 READ A", b"BASIC> ");

    let output = machine.send_line("RUN", b"BASIC> ");
    assert!(
        output.contains("?OUT OF DATA"),
        "expected OUT OF DATA error: {output:?}"
    );
}

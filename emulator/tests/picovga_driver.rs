#![allow(dead_code)]

#[path = "../src/cpu.rs"]
mod cpu;

mod bus {
    pub struct Bus {
        pub memory: [u8; 65536],
        pub writes: Vec<(u16, u8)>,
    }

    impl Bus {
        pub fn read(&mut self, addr: u16) -> u8 {
            self.memory[addr as usize]
        }

        pub fn write(&mut self, addr: u16, value: u8) {
            if (0xcf00..=0xcf07).contains(&addr) {
                self.writes.push((addr, value));
            } else if addr < 0xe000 {
                self.memory[addr as usize] = value;
            }
        }
    }
}

fn api_address(name: &str) -> [u8; 2] {
    let api = include_str!("../../Firmware/src/kernel_api.inc");
    let value = api.lines().find_map(|line| {
        let (symbol, value) = line.split_once('=')?;
        (symbol.trim() == name).then(|| value.split_whitespace().next().unwrap())
    }).unwrap_or_else(|| panic!("missing API symbol {name}"));
    u16::from_str_radix(value.strip_prefix('$').unwrap(), 16).unwrap().to_le_bytes()
}

fn call(program: &mut Vec<u8>, name: &str) {
    program.push(0x20);
    program.extend(api_address(name));
}

#[test]
#[ignore = "requires a built AppartusOS ROM in Firmware/output"]
fn picovga_api_and_vfs_send_bytes_to_the_right_registers() {
    let rom = std::fs::read(
        std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("..")
            .join("Firmware")
            .join("output")
            .join("APPARTUS_OS.bin"),
    )
    .expect("Build AppartusOS firmware before running this test");
    assert_eq!(rom.len(), 8192);
    let mut bus = bus::Bus { memory: [0; 65536], writes: Vec::new() };
    bus.memory[0xe000..].copy_from_slice(&rom);
    bus.memory[0x1900..0x1905].copy_from_slice(b"PICO\0");

    let mut program = Vec::new();
    call(&mut program, "OS_FIO_INIT");
    program.extend([
        0xa9, 0x00,             // LDA #<name
        0xa2, 0x19,             // LDX #>name
    ]);
    call(&mut program, "OS_FOPEN");
    program.extend([
        0x85, 0x80,             // STA fd
        0x08, 0x68, 0x85, 0x81, // save status
        0xa6, 0x80,             // LDX fd
        0xa9, 0xd3,             // LDA #211
    ]);
    call(&mut program, "OS_FPUTC");
    program.extend([
        0x08, 0x68, 0x85, 0x82, // save status
        0xa6, 0x80,             // LDX fd
    ]);
    call(&mut program, "OS_FGETC");
    program.extend([
        0x08, 0x68, 0x85, 0x83, // save status
        0xa9, 0x41,             // LDA #'A'
    ]);
    call(&mut program, "PICO_PUTC");
    call(&mut program, "PICO_CLEAR");
    program.extend([
        0xa9, 0x47,             // LDA #color
    ]);
    call(&mut program, "PICO_COLOR");
    program.extend([
        0xa2, 0x27,             // LDX #39
        0xa0, 0x18,             // LDY #24
    ]);
    call(&mut program, "PICO_CURSOR");
    program.push(0xdb);          // STP
    bus.memory[0x0200..0x0200 + program.len()].copy_from_slice(&program);
    let mut cpu = cpu::Cpu::new();
    cpu.pc = 0x0200;
    cpu.sp = 0xff;
    for _ in 0..10_000 {
        if cpu.halted {
            break;
        }
        cpu.step(&mut bus);
    }
    assert!(cpu.halted, "driver program did not finish");
    assert!((3..=5).contains(&bus.memory[0x80]));
    assert_eq!(bus.memory[0x81] & 1, 0, "open failed");
    assert_eq!(bus.memory[0x82] & 1, 0, "write failed");
    assert_eq!(bus.memory[0x83] & 1, 1, "read must return EOF");
    assert_eq!(
        bus.writes,
        [(0xcf00, 0xd3), (0xcf00, 0x41), (0xcf07, 0x80),
         (0xcf06, 0x47), (0xcf04, 39), (0xcf05, 24)]
    );
}

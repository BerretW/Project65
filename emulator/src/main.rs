/// Project65 SBC 65C02 Emulator — entry point.
///
/// Usage:
///   p65emu [OPTIONS] [ROM]
///
/// Options:
///   --board <v10|v11>   Board revision (default v10)
///   -s, --speed <HZ>      Initial CPU speed in Hz (default 1000000)
///   -p, --port  <PORT>    TCP serial port (default 6551, 0 = disabled)
///   --pico-slot <3-15>   Attach PicoVGA to a v11 GAL chip-select output
///   -h, --help
///
/// The emulator exposes two interfaces to the ACIA serial port:
///   1. Built-in TUI terminal panel (keyboard → RX, TX → display)
///   2. TCP server — connect with PuTTY / nc / minicom to localhost:<PORT>

mod cpu;
mod execution;
mod bus;
mod ram;
mod rom;
mod acia;
mod via;
mod irq_latch;
mod tms9918a;
mod saa1099;
mod picovga;
mod app;

use std::sync::{Arc, Mutex, mpsc};
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};
use std::net::{TcpListener, TcpStream};
use std::io::{Read, Write};

use rodio::{OutputStream, Sink};

use clap::Parser;
use minifb::{Key, Window, WindowOptions, Scale};

use acia::AciaIo;
use app::{App, Cmd, SharedState};
use bus::{BoardRevision, Bus, ChipFamily, ExpansionDevice};
use cpu::Cpu;
use tms9918a::{WIDTH as VDP_W, HEIGHT as VDP_H};

#[derive(Clone, Copy, clap::ValueEnum)]
enum VideoDevice { Pico, Tms }

#[derive(Clone, Copy, clap::ValueEnum)]
enum Board {
    #[value(name = "v10")]
    V10,
    #[value(name = "v11")]
    V11,
}

#[derive(Parser)]
#[command(name = "p65emu", about = "Project65 SBC 65C02 Emulator")]
struct Cli {
    /// ROM binary file to load for the selected board profile
    rom: Option<String>,

    /// Board hardware revision (default: v10)
    #[arg(long = "board", value_enum, default_value = "v10")]
    board: Board,

    /// CPU speed in Hz (0 = unlimited)
    #[arg(short, long, default_value_t = 1_000_000)]
    speed: u64,

    /// TCP port for virtual serial port (0 = disabled)
    #[arg(short, long, default_value_t = 6551)]
    port: u16,

    /// Adresní dekodér — rodina logických obvodů IC9/IC11
    /// Hodnoty: LS, ALS, HCT, HC, AC, ACT  (výchozí: HCT)
    #[arg(short = 'f', long = "family", default_value = "HCT")]
    family: String,

    /// Video window device (both devices remain available on the bus)
    #[arg(long, value_enum, default_value_t = VideoDevice::Pico)]
    video: VideoDevice,

    /// Disable the video window without disabling the emulated devices
    #[arg(long = "no-video", default_value_t = false)]
    no_video: bool,

    /// Attach the PicoVGA card to v11 chip-select CS3-CS15 (no default slot).
    #[arg(long, value_parser = clap::value_parser!(u8).range(3..=15))]
    pico_slot: Option<u8>,

    /// Attach the TMS9918A card to v11 chip-select CS3-CS15.
    #[arg(long, value_parser = clap::value_parser!(u8).range(3..=15))]
    tms_slot: Option<u8>,

    /// Attach the SAA1099 card to v11 chip-select CS3-CS15.
    #[arg(long, value_parser = clap::value_parser!(u8).range(3..=15))]
    saa_slot: Option<u8>,

    /// Use the text-only PicoVGA firmware (ignore ESC sprite packets)
    #[arg(long = "pico-text-only", default_value_t = false)]
    pico_text_only: bool,

    /// Zakáže SAA1099 audio výstup
    #[arg(long = "no-audio", default_value_t = false)]
    no_audio: bool,
}

fn main() {
    let cli = Cli::parse();
    let revision = match cli.board {
        Board::V10 => BoardRevision::V10_2_1,
        Board::V11 => BoardRevision::V11_1_1,
    };

    // ── ACIA I/O queues ───────────────────────────────────────────────────
    let acia_io = Arc::new(Mutex::new(AciaIo::default()));

    // ── Build bus and initial state ───────────────────────────────────────
    let acia = acia::Acia::new(Arc::clone(&acia_io));
    let mut bus = Bus::with_revision(acia, revision);
    bus.picovga.set_sprite_protocol(!cli.pico_text_only);
    for (slot, device) in [
        (cli.pico_slot, ExpansionDevice::PicoVga),
        (cli.tms_slot, ExpansionDevice::Tms9918a),
        (cli.saa_slot, ExpansionDevice::Saa1099),
    ] {
        if let Some(slot) = slot {
            if bus.assign_expansion_slot(slot, device) {
                eprintln!("Expansion {:?} attached to CS{}", device, slot);
            } else {
                eprintln!("Could not attach {:?} to CS{} for board {}.",
                    device, slot, revision.name());
            }
        }
    }
    if revision == BoardRevision::V11_1_1 && cli.pico_slot.is_none() {
        eprintln!("Board 11-1-1 has no onboard video; use --pico-slot CS3..CS15 for a PicoVGA card.");
    }

    // Set chip family (address decoder timing model)
    let family: ChipFamily = cli.family.parse().unwrap_or_else(|e| {
        eprintln!("Warning: {e}. Používám HCT.");
        ChipFamily::HCT
    });
    bus.chip_family = family;
    if revision == BoardRevision::V10_2_1 {
        eprintln!("Chip family: {}  (decode delay: {} ns)",
            family.name(), bus.decode_delay_ns());
    } else {
        eprintln!("Board 11-1-1 selected; the v10 74HCT139 timing estimate is not applied.");
    }

    // Load ROM if provided
    if let Some(path) = &cli.rom {
        match std::fs::read(path) {
            Ok(data) => {
                if bus.load_rom(&data) {
                    eprintln!("Loaded ROM for board {}: {} ({} bytes)",
                        revision.name(), path, data.len());
                } else {
                    let expected = match revision {
                        BoardRevision::V10_2_1 => "exactly 8192 bytes",
                        BoardRevision::V11_1_1 => "8192 or 16384 bytes",
                    };
                    eprintln!("Could not load ROM '{}': board {} requires {}.",
                        path, revision.name(), expected);
                }
            }
            Err(e) => {
                eprintln!("Warning: could not load ROM '{}': {}", path, e);
            }
        }
    }

    let shared   = Arc::new(Mutex::new(SharedState::new(bus)));
    let (cmd_tx, cmd_rx) = mpsc::channel::<Cmd>();

    // ── Video window thread ──────────────────────────────────────────────
    // Shared framebuffer: CPU thread copies VDP framebuf here after each frame.
    let vdp_fb: Arc<Mutex<Vec<u32>>> = Arc::new(Mutex::new(vec![0xFF000000u32; VDP_W * VDP_H]));
    let vdp_quit = Arc::new(AtomicBool::new(false));
    if !cli.no_video {
        let fb_clone    = Arc::clone(&vdp_fb);
        let quit_clone  = Arc::clone(&vdp_quit);
        let video_shared = Arc::clone(&shared);
        let video = cli.video;
        thread::Builder::new().name("vdp-window".into()).spawn(move || {
            video_window_thread(fb_clone, video_shared, quit_clone, video);
        }).unwrap();
    }

    // ── SAA1099 audio thread ──────────────────────────────────────────────
    if !cli.no_audio {
        let sh_audio = Arc::clone(&shared);
        thread::Builder::new().name("saa-audio".into()).spawn(move || {
            saa_audio_thread(sh_audio);
        }).unwrap();
    }

    // ── TCP virtual serial port thread ────────────────────────────────────
    if cli.port != 0 {
        let io_clone = Arc::clone(&acia_io);
        let port = cli.port;
        thread::Builder::new().name("tcp-serial".into()).spawn(move || {
            tcp_serial_server(io_clone, port);
        }).unwrap();
    }

    // ── CPU emulation thread ──────────────────────────────────────────────
    {
        let shared_cpu = Arc::clone(&shared);
        let fb_cpu     = Arc::clone(&vdp_fb);
        thread::Builder::new().name("cpu".into()).spawn(move || {
            cpu_thread(shared_cpu, cmd_rx, cli.speed, fb_cpu);
        }).unwrap();
    }

    // ── TUI (main thread) ─────────────────────────────────────────────────
    {
        let mut lock = shared.lock().unwrap();
        lock.speed_hz = cli.speed;
    }

    let mut app = App::new(Arc::clone(&shared), Arc::clone(&acia_io), cmd_tx.clone());
    app.speed_hz = cli.speed;

    if let Err(e) = app::run(&mut app) {
        eprintln!("TUI error: {}", e);
    }

    // Signal VDP window and CPU thread to quit
    vdp_quit.store(true, Ordering::Relaxed);
    let _ = cmd_tx.send(Cmd::Quit);
}

// ── CPU thread ────────────────────────────────────────────────────────────────

fn run_instruction(cpu: &mut Cpu, st: &mut SharedState) -> u32 {
    if cpu.halted { return 0; }
    let (mut nmi, mut irq) = (st.nmi, st.irq);
    let interrupt_cycles = execution::poll_interrupts(cpu, &mut st.bus, &mut nmi, &mut irq);
    let cycles = execution::execute_instruction(cpu, &mut st.bus, &mut nmi, &mut irq);
    st.nmi = nmi;
    st.irq = irq;
    interrupt_cycles + cycles
}

fn cpu_thread(
    shared: Arc<Mutex<SharedState>>,
    cmd_rx: mpsc::Receiver<Cmd>,
    initial_speed: u64,
    vdp_fb: Arc<Mutex<Vec<u32>>>,
) {
    let mut cpu = Cpu::new();
    let mut speed_hz = initial_speed;
    let mut running = false;
    let mut quit = false;

    // Reset CPU on startup
    {
        let mut st = shared.lock().unwrap();
        st.speed_hz = speed_hz;
        cpu.reset(&mut st.bus);
        st.cpu = cpu.snapshot();
    }

    let mut cycle_budget: i64 = 0;
    let mut last_tick = Instant::now();

    while !quit {
        // ── Drain commands ────────────────────────────────────────────────
        loop {
            match cmd_rx.try_recv() {
                Ok(cmd) => match cmd {
                    Cmd::Run   => running = true,
                    Cmd::Pause => running = false,
                    Cmd::Step  => {
                        // Single step even if paused
                        let mut st = shared.lock().unwrap();
                        run_instruction(&mut cpu, &mut st);
                        st.cpu = cpu.snapshot();
                        running = false;
                    }
                    Cmd::Reset => {
                        let mut st = shared.lock().unwrap();
                        st.bus.picovga.reset();
                        cpu.reset(&mut st.bus);
                        st.cpu = cpu.snapshot();
                    }
                    Cmd::SetSpeed(hz) => {
                        speed_hz = hz;
                        let mut st = shared.lock().unwrap();
                        st.speed_hz = hz;
                        cycle_budget = 0;
                    }
                    Cmd::LoadAt { data, addr, reset } => {
                        let mut st = shared.lock().unwrap();
                        let is_rom = match st.bus.revision {
                            BoardRevision::V10_2_1 => addr >= 0xE000,
                            BoardRevision::V11_1_1 => addr == 0xE000,
                        };
                        let ram_range_valid = st.bus.revision != BoardRevision::V11_1_1
                            || (addr < 0x8000 && data.len() <= (0x8000 - addr) as usize);
                        let load_succeeded = if is_rom {
                            let loaded = st.bus.load_rom(&data);
                            if !loaded {
                                eprintln!("ROM load rejected: {} bytes is invalid for board {}.",
                                    data.len(), st.bus.revision.name());
                            }
                            loaded
                        } else if !ram_range_valid {
                            eprintln!("RAM load rejected: v11 internal RAM ends at $7FFF.");
                            false
                        } else {
                            // Write into RAM through normal bus write path
                            for (i, &b) in data.iter().enumerate() {
                                let target = addr.wrapping_add(i as u16);
                                st.bus.write(target, b);
                            }
                            true
                        };
                        if reset && load_succeeded {
                            st.bus.picovga.reset();
                            cpu.reset(&mut st.bus);
                        }
                        st.cpu = cpu.snapshot();
                    }
                    Cmd::SetReg { field, val } => {
                        match field {
                            0 => cpu.a  = val as u8,
                            1 => cpu.x  = val as u8,
                            2 => cpu.y  = val as u8,
                            3 => cpu.sp = val as u8,
                            4 => cpu.pc = val,
                            5 => cpu.p  = (val as u8) | 0x20, // U flag always set
                            _ => {}
                        }
                        let mut st = shared.lock().unwrap();
                        st.cpu = cpu.snapshot();
                    }
                    Cmd::Quit => { quit = true; break; }
                },
                Err(mpsc::TryRecvError::Empty) => break,
                Err(mpsc::TryRecvError::Disconnected) => { quit = true; break; }
            }
        }

        if quit { break; }

        if running {
            let elapsed = last_tick.elapsed();
            last_tick = Instant::now();

            // How many cycles should we execute this slice?
            let slice_cycles = if speed_hz == u64::MAX {
                100_000i64 // unlimited: run in big chunks
            } else {
                let c = (speed_hz as f64 * elapsed.as_secs_f64()) as i64;
                c.min(100_000) // cap per slice to stay responsive
            };

            cycle_budget += slice_cycles;

            // Execute cycles
            if cycle_budget > 0 {
                let mut st = shared.lock().unwrap();
                let mut executed = 0i64;

                while executed < cycle_budget && !cpu.halted {
                    let c = run_instruction(&mut cpu, &mut st) as i64;
                    executed += c;
                }

                cycle_budget -= executed;
                if cycle_budget > 200_000 { cycle_budget = 0; } // prevent runaway

                st.cpu = cpu.snapshot();
                st.running = true;

                // Copy VDP framebuffer if a new frame was rendered
                if st.bus.vdp.frame_dirty {
                    st.bus.vdp.frame_dirty = false;
                    if let Ok(mut fb) = vdp_fb.try_lock() {
                        fb.copy_from_slice(&st.bus.vdp.framebuf);
                    }
                }
            }

            // Short sleep to yield to other threads
            if speed_hz != u64::MAX {
                thread::sleep(Duration::from_micros(500));
            } else {
                thread::yield_now();
            }
        } else {
            // Paused — just sleep
            last_tick = Instant::now();
            {
                let mut st = shared.lock().unwrap();
                st.running = false;
            }
            thread::sleep(Duration::from_millis(10));
        }
    }
}

// ── TCP virtual serial port ───────────────────────────────────────────────────

fn tcp_serial_server(io: Arc<Mutex<AciaIo>>, port: u16) {
    let addr = format!("127.0.0.1:{}", port);
    let listener = match TcpListener::bind(&addr) {
        Ok(l) => { eprintln!("[serial] Listening on {}", addr); l }
        Err(e) => { eprintln!("[serial] Could not bind {}: {}", addr, e); return; }
    };

    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                eprintln!("[serial] Client connected: {}", stream.peer_addr().unwrap());
                let io2 = Arc::clone(&io);
                thread::spawn(move || { handle_tcp_client(stream, io2); });
            }
            Err(_) => break,
        }
    }
}

fn handle_tcp_client(mut stream: TcpStream, io: Arc<Mutex<AciaIo>>) {
    stream.set_nonblocking(true).ok();
    let mut rx_buf = [0u8; 64];

    loop {
        // Forward TCP → ACIA RX
        match stream.read(&mut rx_buf) {
            Ok(0) => break, // disconnected
            Ok(n) => {
                if let Ok(mut io) = io.lock() {
                    for &b in &rx_buf[..n] { io.rx_buf.push_back(b); }
                }
            }
            Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
            Err(_) => break,
        }

        // Forward ACIA TX → TCP
        let bytes: Vec<u8> = {
            if let Ok(mut io) = io.try_lock() {
                io.tx_buf.drain(..).collect()
            } else { vec![] }
        };
        if !bytes.is_empty() {
            if stream.write_all(&bytes).is_err() { break; }
        }

        thread::sleep(Duration::from_millis(2));
    }
    eprintln!("[serial] Client disconnected.");
}

// ── Video window ──────────────────────────────────────────────────────────────

fn video_window_thread(
    fb: Arc<Mutex<Vec<u32>>>,
    shared: Arc<Mutex<SharedState>>,
    quit: Arc<AtomicBool>,
    device: VideoDevice,
) {
    let (title, width, height) = match device {
        VideoDevice::Pico => ("Project65 — PicoVGA Display", picovga::WIDTH, picovga::HEIGHT),
        VideoDevice::Tms => ("Project65 — TMS9918A Display", VDP_W, VDP_H),
    };
    let mut window = match Window::new(
        title,
        width, height,
        WindowOptions {
            scale: Scale::X2,
            resize: false,
            ..WindowOptions::default()
        },
    ) {
        Ok(w)  => w,
        Err(e) => { eprintln!("[video] Cannot open window: {}", e); return; }
    };

    // Limit to ~60 fps
    window.set_target_fps(60);

    let mut local_fb = vec![0u32; width * height];

    while window.is_open() && !window.is_key_down(Key::Escape) {
        // Zavři okno když TUI skončí (quit flag nastaven po app::run)
        if quit.load(Ordering::Relaxed) { break; }

        match device {
            VideoDevice::Pico => {
                let snapshot = shared.lock().unwrap().bus.picovga.clone();
                snapshot.render(&mut local_fb);
            }
            VideoDevice::Tms => {
                if let Ok(src) = fb.try_lock() {
                    local_fb.copy_from_slice(&src);
                }
            }
        }

        if let Err(e) = window.update_with_buffer(&local_fb, width, height) {
            eprintln!("[video] Cannot update window: {e}");
            break;
        }
    }
}

// ── SAA1099 audio (square wave synthesis) ────────────────────────────────────

struct SaaAudioSource {
    shared:      Arc<Mutex<SharedState>>,
    sample_rate: u32,
    phase:       [f32; 6],
}

impl Iterator for SaaAudioSource {
    type Item = f32;

    fn next(&mut self) -> Option<f32> {
        let mut out = 0.0f32;

        if let Ok(st) = self.shared.try_lock() {
            let saa = &st.bus.saa;
            if saa.enabled {
                for ch in 0..6usize {
                    if saa.channel_enabled(ch) {
                        let freq = saa.channel_freq_hz(ch);
                        if freq > 16.0 && freq < 20_000.0 {
                            self.phase[ch] += freq / self.sample_rate as f32;
                            if self.phase[ch] >= 1.0 { self.phase[ch] -= 1.0; }
                            // square wave
                            let wave = if self.phase[ch] < 0.5 { 1.0f32 } else { -1.0f32 };
                            // amplitude: [3:0]=left nibble, [7:4]=right nibble
                            let amp_l = (saa.amplitude[ch] & 0x0F) as f32 / 15.0;
                            let amp_r = (saa.amplitude[ch] >> 4) as f32 / 15.0;
                            out += wave * (amp_l + amp_r) * 0.5 / 6.0;
                        }
                    }
                }
            } else {
                // Chip disabled — decay phases
                for ph in self.phase.iter_mut() { *ph = 0.0; }
            }
        }

        Some(out.clamp(-1.0, 1.0))
    }
}

impl rodio::Source for SaaAudioSource {
    fn current_frame_len(&self) -> Option<usize>  { None }
    fn channels(&self)          -> u16              { 1 }
    fn sample_rate(&self)       -> u32              { self.sample_rate }
    fn total_duration(&self)    -> Option<Duration> { None }
}

fn saa_audio_thread(shared: Arc<Mutex<SharedState>>) {
    let (_stream, stream_handle) = match OutputStream::try_default() {
        Ok(s)  => s,
        Err(e) => { eprintln!("[audio] Nelze otevřít audio zařízení: {}", e); return; }
    };
    let sink = match Sink::try_new(&stream_handle) {
        Ok(s)  => s,
        Err(e) => { eprintln!("[audio] Nelze vytvořit audio sink: {}", e); return; }
    };
    sink.set_volume(0.5);
    sink.append(SaaAudioSource {
        shared,
        sample_rate: 44_100,
        phase: [0.0f32; 6],
    });
    sink.sleep_until_end(); // blokuje vlákno — Source je nekonečný iterátor
}

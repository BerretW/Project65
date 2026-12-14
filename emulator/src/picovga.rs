//! PicoVGA text terminal and its eight mirrored bus registers.
use std::time::Instant;

use font8x8::{UnicodeFonts, BASIC_FONTS};

#[path = "picovga_font.rs"]
mod font;

pub const WIDTH: usize = 320;
pub const HEIGHT: usize = 240;
const COLS: usize = 40;
const ROWS: usize = 25;
const CELLS: usize = COLS * ROWS;
const BORDER: usize = 20;

#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SpriteCommand {
    pub cycles: u64,
    pub x: u16,
    pub opcode: u8,
    pub sprite: u8,
    pub y: u8,
    pub color: u8,
    pub visible: u8,
    // 1 = applied by model, 2 = unknown opcode, 3 = invalid parameters.
    pub status: u8,
    pub bitmap_len: u8,
    pub bitmap: [u8; 128],
}

#[derive(Clone)]
struct Sprite {
    x: usize,
    y: usize,
    color: u8,
    enabled: bool,
    multicolor: bool,
    bitmap: [u8; 128],
}

impl Default for Sprite {
    fn default() -> Self {
        Self { x: 0, y: 0, color: 0, enabled: false, multicolor: false, bitmap: [0; 128] }
    }
}

#[derive(Clone)]
pub struct PicoVga {
    vram: [u8; CELLS],
    cram: [u8; CELLS],
    addr: u16,
    color_memory: bool,
    x: u8,
    y: u8,
    color: u8,
    control: u8,
    started: Instant,
    sprite_protocol: bool,
    sprites: [Sprite; 4],
    opcode: Option<u8>,
    packet: Vec<u8>,
    sprite_event: Option<SpriteCommand>,
}

impl Default for PicoVga {
    fn default() -> Self {
        Self {
            vram: [b' '; CELLS],
            cram: [2; CELLS],
            addr: 0,
            color_memory: false,
            x: 0,
            y: 0,
            color: 2,
            control: 5,
            started: Instant::now(),
            sprite_protocol: true,
            sprites: std::array::from_fn(|_| Sprite::default()),
            opcode: None,
            packet: Vec::new(),
            sprite_event: None,
        }
    }
}

impl PicoVga {
    pub fn memory(&self) -> (&[u8], &[u8]) {
        (&self.vram, &self.cram)
    }

    pub fn take_sprite_event(&mut self) -> Option<SpriteCommand> {
        self.sprite_event.take()
    }

    pub fn edit_cell(&mut self, index: usize, character: u8, attribute: u8) -> bool {
        if index >= CELLS { return false; }
        self.vram[index] = character;
        self.cram[index] = attribute;
        true
    }

    pub fn reset(&mut self) {
        let sprite_protocol = self.sprite_protocol;
        *self = Self::default();
        self.sprite_protocol = sprite_protocol;
    }

    pub fn set_sprite_protocol(&mut self, enabled: bool) {
        if self.sprite_protocol != enabled {
            self.sprite_protocol = enabled;
            self.opcode = None;
            self.packet.clear();
            self.sprite_event = None;
            self.sprites = std::array::from_fn(|_| Sprite::default());
        }
    }

    fn attribute(&self) -> u8 {
        (self.color & 0x77) | if self.control & 2 != 0 { 8 } else { 0 }
    }

    fn clear(&mut self) {
        self.vram.fill(b' ');
        self.cram.fill(self.color & 0x77);
        self.x = 0;
        self.y = 0;
    }

    fn next_row(&mut self) {
        if self.y < (ROWS - 1) as u8 {
            self.y += 1;
        } else {
            self.vram.copy_within(COLS.., 0);
            self.cram.copy_within(COLS.., 0);
            self.vram[CELLS - COLS..].fill(b' ');
            self.cram[CELLS - COLS..].fill(self.color & 0x77);
        }
    }

    fn right(&mut self) {
        self.x += 1;
        if self.x == COLS as u8 {
            self.x = 0;
            self.next_row();
        }
    }

    fn left(&mut self) {
        if self.x > 0 {
            self.x -= 1;
        } else if self.y > 0 {
            self.x = (COLS - 1) as u8;
            self.y -= 1;
        }
    }

    fn advance_addr(&mut self) {
        self.addr += 1;
        if self.addr >= CELLS as u16 {
            self.addr = 0;
        }
    }

    pub fn peek(&self, reg: u16) -> u8 {
        match reg & 7 {
            // Approximate free-running VGA frame; READY is not a handshake.
            0 => 0x80 | u8::from(self.started.elapsed().as_micros() % 16_667 >= 15_238),
            1 => self.addr as u8,
            2 => ((self.addr >> 8) as u8 & 3) | if self.color_memory { 0x80 } else { 0 },
            3 => {
                let memory = if self.color_memory { &self.cram } else { &self.vram };
                memory.get(self.addr as usize).copied().unwrap_or(0)
            }
            4 => self.x,
            5 => self.y,
            6 => self.color,
            7 => self.control,
            _ => unreachable!(),
        }
    }

    pub fn read(&mut self, reg: u16) -> u8 {
        let value = self.peek(reg);
        if reg & 7 == 3 {
            self.advance_addr();
        }
        value
    }

    pub fn write(&mut self, reg: u16, value: u8) {
        match reg & 7 {
            0 => self.put(value),
            1 => self.addr = (self.addr & 0x300) | u16::from(value),
            2 => {
                self.addr = (self.addr & 0xff) | (u16::from(value & 3) << 8);
                self.color_memory = value & 0x80 != 0;
            }
            3 => {
                let index = self.addr as usize;
                if index < CELLS {
                    if self.color_memory {
                        self.cram[index] = value;
                    } else {
                        self.vram[index] = value;
                        self.cram[index] = self.attribute();
                    }
                }
                self.advance_addr();
            }
            4 if value < COLS as u8 => self.x = value,
            5 if value < ROWS as u8 => self.y = value,
            6 => self.color = value,
            7 => {
                if value & 0x80 != 0 {
                    self.clear();
                }
                if value != 0x80 {
                    self.control = value & 0x7f;
                }
            }
            _ => {}
        }
    }

    fn put(&mut self, value: u8) {
        if self.sprite_protocol && self.receive_sprite(value) {
            return;
        }
        match value {
            0x08 | 0x14 => {
                self.left();
                let index = self.y as usize * COLS + self.x as usize;
                self.vram[index] = b' ';
                self.cram[index] = self.color & 0x77;
            }
            0x0a | 0x11 => self.next_row(),
            0x0c | 0x93 => self.clear(),
            0x0d => {
                self.x = 0;
                if self.control & 4 != 0 { self.next_row(); }
            }
            0x12 => self.control |= 2,
            0x13 => { self.x = 0; self.y = 0; }
            0x1d => self.right(),
            0x91 => self.y = self.y.saturating_sub(1),
            0x92 => self.control &= !2,
            0x9d => self.left(),
            0x80..=0x87 => self.color = (self.color & 7) | ((value & 7) << 4),
            0x05 | 0x1c | 0x1e | 0x1f | 0x90 | 0x9c | 0x9e | 0x9f => {
                let fg = match value {
                    0x90 => 0, 0x1c => 1, 0x1e => 2, 0x9e => 3,
                    0x1f => 4, 0x9c => 5, 0x9f => 6, _ => 7,
                };
                self.color = (self.color & 0x70) | fg;
            }
            0x20..=0x7f | 0xa0..=0xff => {
                let index = self.y as usize * COLS + self.x as usize;
                self.vram[index] = value;
                self.cram[index] = self.attribute();
                self.right();
            }
            _ => {}
        }
    }

    // Newer PicoVGA firmware accepts binary sprite packets after ESC.
    fn receive_sprite(&mut self, value: u8) -> bool {
        match self.opcode {
            None if value == 0x1b => { self.opcode = Some(0); true }
            None => false,
            Some(0) => {
                if !(1..=3).contains(&value) {
                    self.sprite_event = Some(SpriteCommand {
                        cycles: 0, x: 0, opcode: value, sprite: 0, y: 0,
                        color: 0, visible: 0, status: 2, bitmap_len: 0, bitmap: [0; 128],
                    });
                }
                self.opcode = if (1..=3).contains(&value) { Some(value) } else { None };
                self.packet.clear();
                true
            }
            Some(opcode) => {
                self.packet.push(value);
                let size = match opcode { 1 => 38, 2 => 5, 3 => 133, _ => unreachable!() };
                if self.packet.len() == size {
                    let p = &self.packet;
                    let x = p[1] as usize | ((p[2] as usize) << 8);
                    let valid = p[0] < 4 && p[2] <= 1 && x < WIDTH && (p[3] as usize) < HEIGHT;
                    let mut bitmap = [0; 128];
                    let bitmap_len = match opcode {
                        1 => { bitmap[..32].copy_from_slice(&p[5..37]); 32 }
                        2 => 0,
                        3 => { bitmap.copy_from_slice(&p[4..132]); 128 }
                        _ => unreachable!(),
                    };
                    self.sprite_event = Some(SpriteCommand {
                        cycles: 0, x: x as u16, opcode, sprite: p[0], y: p[3],
                        color: if opcode == 1 { p[4] } else { 0 },
                        visible: match opcode { 1 => p[37], 2 => p[4], 3 => p[132], _ => unreachable!() },
                        status: if valid { 1 } else { 3 },
                        bitmap_len, bitmap,
                    });
                    if valid {
                        let sprite = &mut self.sprites[p[0] as usize];
                        sprite.x = x;
                        sprite.y = p[3] as usize;
                        match opcode {
                            1 => {
                                sprite.multicolor = false;
                                sprite.color = p[4] & 7;
                                sprite.bitmap[..32].copy_from_slice(&p[5..37]);
                                sprite.enabled = p[37] != 0;
                            }
                            2 => sprite.enabled = p[4] != 0,
                            3 => {
                                sprite.multicolor = true;
                                sprite.bitmap.copy_from_slice(&p[4..132]);
                                sprite.enabled = p[132] != 0;
                            }
                            _ => unreachable!(),
                        }
                    }
                    self.opcode = None;
                }
                true
            }
        }
    }

    pub fn render(&self, framebuffer: &mut [u32]) {
        assert_eq!(framebuffer.len(), WIDTH * HEIGHT);
        framebuffer.fill(rgb((self.color >> 4) & 7));
        let cursor_on = self.control & 1 != 0
            && (self.started.elapsed().as_micros() / 266_667) % 2 == 1;
        for y in 0..ROWS {
            for x in 0..COLS {
                let index = y * COLS + x;
                let ch = self.vram[index];
                let glyph = match ch {
                    0x20..=0x7e => BASIC_FONTS.get(ch as char).unwrap_or([0; 8]).map(u8::reverse_bits),
                    0x7f => [0xff; 8],
                    0xa0..=0xff => font::GRAPHICS[(ch - 0xa0) as usize],
                    _ => [0; 8],
                };
                let attr = self.cram[index];
                let inverse = (attr & 8 != 0) ^ (cursor_on && self.x as usize == x && self.y as usize == y);
                let fg = rgb(attr & 7);
                let bg = rgb((attr >> 4) & 7);
                for (gy, bits) in glyph.iter().enumerate() {
                    let start = (BORDER + y * 8 + gy) * WIDTH + x * 8;
                    for gx in 0..8 {
                        framebuffer[start + gx] = if (bits & (0x80 >> gx) != 0) ^ inverse { fg } else { bg };
                    }
                }
            }
        }
        for sprite in &self.sprites {
            if !sprite.enabled { continue; }
            for sy in 0..16 {
                for sx in 0..16 {
                    let x = sprite.x + sx;
                    let y = sprite.y + sy;
                    if x >= WIDTH || y >= HEIGHT { continue; }
                    let color = if sprite.multicolor {
                        let b = sprite.bitmap[sy * 8 + sx / 2];
                        let index = if sx % 2 == 0 { b >> 4 } else { b & 15 };
                        if !(1..=8).contains(&index) { continue; }
                        index - 1
                    } else {
                        if sprite.bitmap[sy * 2 + sx / 8] & (0x80 >> (sx % 8)) == 0 { continue; }
                        sprite.color
                    };
                    framebuffer[y * WIDTH + x] = rgb(color);
                }
            }
        }
    }
}

fn rgb(color: u8) -> u32 {
    (if color & 1 != 0 { 0xff0000 } else { 0 })
        | (if color & 2 != 0 { 0x00ff00 } else { 0 })
        | (if color & 4 != 0 { 0x0000ff } else { 0 })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_only_firmware_ignores_escape_and_reset_preserves_protocol() {
        let mut v = PicoVga::default();
        v.write(0, 0x1b);
        v.write(0, 1);
        v.set_sprite_protocol(false);
        v.write(0, b'A');
        assert_eq!(v.memory().0[0], b'A');
        v.reset();
        v.write(0, 0x1b);
        v.write(0, b'B');
        assert_eq!(v.memory().0[0], b'B');
        assert!(v.take_sprite_event().is_none());
        v.set_sprite_protocol(true);
        v.write(0, 0x1b);
        v.write(0, b'C');
        assert_eq!(v.memory().0[1], b' ');
        assert_eq!(v.take_sprite_event().unwrap().status, 2);
        for byte in [0x1b, 1, 0, 0, 0, 0, 2] { v.write(0, byte); }
        for _ in 0..32 { v.write(0, 0xff); }
        v.write(0, 1);
        assert!(v.sprites[0].enabled);
        v.set_sprite_protocol(false);
        assert!(!v.sprites[0].enabled);
        assert_eq!(v.memory().0[0], b'B');
    }

    #[test]
    fn memory_ports_wrap_and_preserve_attributes() {
        let mut v = PicoVga::default();
        v.write(6, 0xcb);
        v.write(7, 2);
        v.write(1, 0xe7);
        v.write(2, 0xff);
        assert_eq!(v.peek(2), 0x83);
        v.write(3, 0x1f);
        assert_eq!(v.peek(1), 0);
        v.write(2, 3);
        v.write(1, 0xe7);
        v.write(3, b'A');
        v.write(1, 0xe7);
        v.write(2, 0x83);
        assert_eq!(v.read(3), 0x4b);
        assert_eq!(v.peek(1), 0);
        v.write(1, 0xe8);
        v.write(2, 3);
        assert_eq!(v.read(3), 0);
        assert_eq!(v.peek(1), 0);
        v.write(2, 0x83);
        v.write(1, 0xe7);
        v.write(3, 0xfd);
        v.write(1, 0xe7);
        v.write(2, 0x83);
        assert_eq!(v.read(3), 0xfd);
    }

    #[test]
    fn terminal_scroll_backspace_and_control() {
        let mut v = PicoVga::default();
        v.write(6, 0x47);
        v.write(7, 7);
        v.write(0, b'A');
        assert_eq!(v.cram[0], 0x4f);
        v.write(0, 0x08);
        assert_eq!(v.vram[0], b' ');
        assert_eq!(v.cram[0], 0x47);
        v.write(4, 39);
        v.write(5, 24);
        v.write(4, 40);
        v.write(5, 25);
        v.write(0, b'Z');
        assert_eq!(v.vram[23 * COLS + 39], b'Z');
        assert_eq!((v.x, v.y), (0, 24));
        assert!(v.cram[24 * COLS..].iter().all(|&a| a == 0x47));
        v.write(0, 0x0d);
        assert_eq!((v.x, v.y), (0, 24));
        v.write(7, 0x80);
        assert_eq!(v.control, 7);
        assert_eq!(v.vram[23 * COLS + 39], b' ');
        assert_eq!(v.cram[0], 0x47);
        v.write(7, 0x85);
        assert_eq!(v.control, 5);
        v.reset();
        assert_eq!((v.peek(6), v.peek(7), v.peek(1)), (2, 5, 0));
    }

    #[test]
    fn renders_graphics_colors_inversion_and_sprite_packets() {
        let mut v = PicoVga::default();
        v.write(7, 0);
        v.write(6, 0x41);
        v.write(0, 0xd3);
        let mut frame = vec![0; WIDTH * HEIGHT];
        v.render(&mut frame);
        assert_eq!(frame[0], 0x0000ff);
        assert_eq!(frame[(BORDER + 1) * WIDTH + 1], 0xff0000);
        assert_eq!(frame[(BORDER + 1) * WIDTH], 0x0000ff);

        v.write(1, 0);
        v.write(2, 0x80);
        v.write(3, 0x49);
        v.render(&mut frame);
        assert_eq!(frame[(BORDER + 1) * WIDTH + 1], 0x0000ff);
        assert_eq!(frame[(BORDER + 1) * WIDTH], 0xff0000);

        let mut packet = vec![0x1b, 1, 0, 0, 0, 0, 2];
        packet.extend([0x80, 0].into_iter().chain([0; 30]));
        packet.push(1);
        for b in packet { v.write(0, b); }
        v.render(&mut frame);
        assert_eq!(frame[0], 0x00ff00);
        assert_eq!(frame[1], 0x0000ff);

        let mut packet = vec![0x1b, 3, 1, 0, 0, 0];
        packet.extend([0x21].into_iter().chain([0; 127]));
        packet.push(1);
        for b in packet { v.write(0, b); }
        v.render(&mut frame);
        assert_eq!(frame[0], 0xff0000);
        assert_eq!(frame[1], 0);
        for b in [0x1b, 2, 1, 0, 0, 0, 0] { v.write(0, b); }
        v.render(&mut frame);
        assert_eq!(frame[0], 0x00ff00);
    }
}

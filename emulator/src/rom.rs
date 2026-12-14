/// Read-only ROM bank selected by the board's hardware profile.
pub struct Rom {
    data: [u8; 0x4000], // Maximum physical bank size: 16 KB.
}

impl Rom {
    pub fn new() -> Self {
        Self { data: [0xFF; 0x4000] }
    }

    /// Load a classic 8 KB ROM mapped at $E000-$FFFF.
    pub fn load_classic(&mut self, bytes: &[u8]) -> bool {
        if bytes.len() != 0x2000 { return false; }
        self.data.fill(0xFF);
        self.data[..0x2000].copy_from_slice(bytes);
        true
    }

    /// Backward-compatible loader used by the legacy C ABI and v10 tests.
    pub fn load(&mut self, bytes: &[u8]) {
        let n = bytes.len().min(0x2000);
        self.data[..n].copy_from_slice(&bytes[..n]);
    }

    /// Load the selected v11 16 KB flash/EEPROM bank. Legacy 8 KB images are
    /// placed in the $E000-$FFFF half so their reset vectors remain valid.
    pub fn load_v11(&mut self, bytes: &[u8]) -> bool {
        if bytes.len() != 0x2000 && bytes.len() != 0x4000 {
            return false;
        }
        self.data.fill(0xFF);
        if bytes.len() == 0x2000 {
            self.data[0x2000..].copy_from_slice(bytes);
        } else {
            self.data.copy_from_slice(bytes);
        }
        true
    }

    pub fn read_classic(&self, addr: u16) -> u8 {
        let off = addr.wrapping_sub(0xE000) as usize & 0x1FFF;
        self.data[off]
    }

    pub fn read(&self, addr: u16) -> u8 {
        self.read_classic(addr)
    }

    /// The v11 ROM address pins use A0-A13; the GAL selects the bank window
    /// from $C100-$FFFF and the board jumper selects the physical A14-A16 bank.
    pub fn read_v11(&self, addr: u16) -> u8 {
        self.data[(addr & 0x3FFF) as usize]
    }

    pub fn slice(&self, from: u16, len: usize) -> &[u8] {
        let off = from.wrapping_sub(0xE000) as usize & 0x1FFF;
        let end = (off + len).min(0x2000);
        &self.data[off..end]
    }
}

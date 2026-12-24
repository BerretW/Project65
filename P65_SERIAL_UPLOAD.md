# P65 serial upload

Use the EXRAM build of AppartusOS and a binary-capable serial connection
(default **19200 baud, 8N1**, no flow control). At the AppartusOS prompt,
enter `XLOAD SERIAL`, then start an **XMODEM-CRC (128-byte)** send of the
`.P65` file. In the original Studio, select **Serial hardware**, the COM
port and a baud rate matching the target, connect, then select the file via
**Upload program...**. The uploader initiates the shell command, displays
acknowledged progress and supports cancellation. No PicoVGA is needed.

The receiver requests CRC mode with `C`. A packet contains SOH, a modulo-256
packet number starting at 1, its complement, 128 binary bytes and a
big-endian CRC-16/XMODEM. The receiver ACKs accepted packets, NAKs corrupt
ones and ACKs a retransmission of the previous sequence without writing it
again. The final block may include padding; the declared image length
defines its real data. Only a complete, CRC32-valid image is accepted at
EOT. CAN cancels; timeout and retry counts are bounded. After `EXRAM OK`,
use `XRUN`. A failed transfer that began writing invalidates the image.

On a WDC W65C51 with the stuck TX-ready bit, build with `P65_WDC_ACIA=1`
and the correct `P65_CPU_MHZ` (2, 4 or 8). Transmit then uses a fixed
one-character delay instead of depending on TX status. The standard
R6551 build keeps status polling. The receiver buffers and checks each
packet before ACK, and emits no text during the packet exchange.

Serial and timing behavior were tested in the emulator; electrical behavior
and WDC timing still need a physical-board test.

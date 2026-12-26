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
EOT. CAN cancels; timeout and retry counts are bounded. After `n APP bb NAME`
and `EXRAM OK`, use `XRUN`, `XRUN n` or `XRUN NAME`.

The first block is checked before anything changes. An invalid header, a
version 1 image, missing hardware, no free slot or not enough free banks cancels
the transfer with a message and changes nothing. A transfer that fails later
releases only its own banks. Resident programs are never replaced; remove them
with `XDEL`. See the [lifecycle](P65_APPLICATION_ABI.md#lifecycle). SD loading
follows the same rules.

Project65 uses the Rockwell R6551. The firmware polls TDRE (status bit 4)
before each transmit write. The receiver buffers and checks each packet
before ACK and emits no text during the packet exchange.

The emulator tests cover the protocol. Verify electrical timing on the
physical 4 MHz board.

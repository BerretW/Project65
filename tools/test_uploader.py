import os
import queue
import socket
import tempfile
import time
import unittest
from unittest import mock

import uploader


class BasicSourceTests(unittest.TestCase):
    def read_source(self, data):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "program.bas")
            with open(path, "wb") as file:
                file.write(data)
            return uploader.read_basic_lines(path)

    def test_line_endings_and_empty_lines(self):
        self.assertEqual(
            self.read_source(b'  10 print "hello"\r\n\r20 END\n'),
            [b'10 print "hello"', b"20 END"],
        )
        self.assertEqual(self.read_source(b"65535 " + b"A" * 74),
                         [b"65535 " + b"A" * 74])

    def test_invalid_source_rejected_before_upload(self):
        for data in (b"10 PRINT 1\nRUN", b"0 END", b"65536 END",
                     b"10", b"10\tEND", b"10 " + b"A" * 78,
                     b"10 PRINT \xff", b"10 END\x0b20 END", b"\n"):
            with self.subTest(data=data), self.assertRaises((ValueError, UnicodeError)):
                self.read_source(data)


class FontSizeTests(unittest.TestCase):
    def test_font_size_is_clamped_and_updates_widgets(self):
        app = object.__new__(uploader.P65Uploader)
        app._font_size = 10
        app._ui_font = mock.Mock()
        app._terminal_font = mock.Mock()
        app.lbl_font_size = mock.Mock()
        app.btn_font_down = mock.Mock()
        app.btn_font_up = mock.Mock()

        app._set_font_size(-100)
        self.assertEqual(app._font_size, 8)
        app._ui_font.configure.assert_called_with(size=8)
        app._terminal_font.configure.assert_called_with(size=8)
        app.lbl_font_size.configure.assert_called_with(text="8 pt")
        app.btn_font_down.configure.assert_called_with(state="disabled")
        app.btn_font_up.configure.assert_called_with(state="normal")

        app._set_font_size(100)
        self.assertEqual(app._font_size, 20)
        app._ui_font.configure.assert_called_with(size=20)
        app._terminal_font.configure.assert_called_with(size=20)
        app.lbl_font_size.configure.assert_called_with(text="20 pt")
        app.btn_font_down.configure.assert_called_with(state="normal")
        app.btn_font_up.configure.assert_called_with(state="disabled")


class BasicTransferTests(unittest.TestCase):
    class Interpreter:
        def __init__(self, responses, fail_line=False):
            self.responses = responses
            self.fail_line = fail_line
            self.is_open = True
            self.writes = []
            self.line = bytearray()
            self.started = False

        def write(self, data):
            self.writes.append(data)
            if data == b"\r":
                if self.started and self.fail_line:
                    reply = b"\r\n?PROG FULL\r\nBASIC> "
                else:
                    reply = uploader.BASIC_PROMPT
                self.started = True
                self.line.clear()
            else:
                self.line.extend(data)
                reply = data.upper()
            for byte in reply:
                self.responses.put(bytes([byte]))

    def test_echo_and_prompt_for_each_line(self):
        responses = queue.Queue()
        conn = self.Interpreter(responses)
        progress = []
        uploader.send_basic(conn, responses, [b'10 print "hi"', b"20 END"], progress.append)
        self.assertEqual(b"".join(conn.writes), b'\r10 print "hi"\r20 END\r')
        self.assertEqual(progress, [1, 2])

    def test_program_full_stops_before_next_line(self):
        responses = queue.Queue()
        conn = self.Interpreter(responses, fail_line=True)
        with self.assertRaisesRegex(ValueError, "Neočekávaná odpověď"):
            uploader.send_basic(conn, responses, [b"10 END", b"20 END"], lambda _: None)
        self.assertEqual(b"".join(conn.writes), b"\r10 END\r")

    def test_missing_prompt_and_disconnect_report_failure(self):
        responses = queue.Queue()
        conn = mock.Mock(is_open=True)
        with mock.patch.object(uploader, "BASIC_TIMEOUT", 0.01):
            with self.assertRaises(TimeoutError):
                uploader.send_basic(conn, responses, [b"10 END"], lambda _: None)
        conn.is_open = False
        with self.assertRaises(ConnectionError):
            uploader.send_basic(conn, responses, [b"10 END"], lambda _: None)


class AppartusHexTransferTests(unittest.TestCase):
    class Shell:
        def __init__(self, responses, result=b"iHEX OK."):
            self.responses = responses
            self.result = result
            self.is_open = True
            self.writes = []

        def write(self, data):
            self.writes.append(data)
            if data == b"LOAD\r":
                self.responses.put(uploader.IHEX_LOAD_PROMPT)
            elif data.endswith(b":00000001FF\r\n"):
                self.responses.put(self.result + b"\r\n> ")

    def test_load_command_then_hex_records_without_bootloader_prefix(self):
        responses = queue.Queue()
        conn = self.Shell(responses)
        payload = b":100000000102030405060708090A0B0C0D0E0F1068\r\n:00000001FF\r\n"
        progress = []

        uploader.send_appartus_hex(conn, responses, payload, progress.append)

        self.assertEqual(conn.writes, [b"LOAD\r", payload])
        self.assertEqual(progress, [len(payload)])

    def test_hex_is_not_sent_until_shell_confirms_load(self):
        responses = queue.Queue()
        conn = mock.Mock(is_open=True)
        conn.write.side_effect = lambda data: None
        with mock.patch.object(uploader, "IHEX_TIMEOUT", 0.01):
            with self.assertRaisesRegex(TimeoutError, "nepotvrdil LOAD"):
                uploader.send_appartus_hex(
                    conn, responses, b":00000001FF\r\n", lambda _: None
                )
        conn.write.assert_called_once_with(b"LOAD\r")

    def test_checksum_error_is_reported(self):
        responses = queue.Queue()
        conn = self.Shell(responses, result=uploader.IHEX_LOAD_ERROR)
        with self.assertRaisesRegex(ValueError, "kontrolního součtu"):
            uploader.send_appartus_hex(
                conn, responses, b":00000001FF\r\n", lambda _: None
            )


class IHexRunRegionTests(unittest.TestCase):
    def test_contiguous_program_ram_records_return_start_and_size(self):
        records = [
            ":020000040000FA",
            ":02310000AABB68",
            ":01310200CC00",
            ":00000001FF",
        ]
        self.assertEqual(uploader.ihex_run_region(records), (0x3100, 3))

    def test_sparse_or_non_application_ram_image_is_not_auto_run(self):
        sparse = [
            ":02310000AABB68",
            ":01310300CCFF",
            ":00000001FF",
        ]
        outside_ram = [":01600000CCD3", ":00000001FF"]
        self.assertIsNone(uploader.ihex_run_region(sparse))
        self.assertIsNone(uploader.ihex_run_region(outside_ram))


class AppartusSaveRunTests(unittest.TestCase):
    class Shell:
        def __init__(self, responses, names=()):
            self.responses = responses
            self.names = names
            self.is_open = True
            self.writes = []

        def write(self, data):
            self.writes.append(data)
            if data == b"DIR\r":
                listing = b"# NAME     SIZE LOAD  TYPE\r\n"
                for index, name in enumerate(self.names):
                    listing += (
                        f"{chr(index + ord('0'))} {name:<8} 0215 @3100 [RUN]\r\n"
                    ).encode("ascii")
                self.responses.put(listing + b"> ")
            elif data.startswith(b"SAVE "):
                self.responses.put(b"Saved.\r\n> ")

    def test_saves_and_runs_using_a_unique_ramdisk_name(self):
        responses = queue.Queue()
        conn = self.Shell(responses, names=("VGA_TEST",))

        name = uploader.save_and_run_appartus_program(
            conn, responses, "vga_test.hex", 0x3100, 0x0215
        )

        self.assertEqual(name, "VGA_TES1")
        self.assertEqual(
            conn.writes,
            [
                b"DIR\r",
                b"SAVE VGA_TES1 3100 0215\r",
                b"RUN VGA_TES1\r",
            ],
        )


class TcpConnectionTests(unittest.TestCase):
    def test_remote_eof_closes_connection(self):
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            listener.listen()
            conn = uploader.TcpConn("127.0.0.1", listener.getsockname()[1])
            peer, _ = listener.accept()
            peer.close()
            try:
                for _ in range(100):
                    conn.read(64)
                    if not conn.is_open:
                        break
                    time.sleep(0.01)
                self.assertFalse(conn.is_open)
            finally:
                conn.close()


if __name__ == "__main__":
    unittest.main()

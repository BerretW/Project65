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

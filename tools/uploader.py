#!/usr/bin/env python3
"""
P65 SBC Uploader
----------------
GUI nástroj pro nahrávání programů do P65 BigBoard.

Podporuje dva režimy připojení:
  - COM port  – reálný hardware (ACIA R6551, 19200 Bd, 8N1)
  - TCP       – emulátor p65emu (výchozí 127.0.0.1:6551)

Přenos souboru .hex přes uploader používá AppartusOS příkaz LOAD.

Protokol bootloaderu:
  w  – nahrání raw binary (přesně 8192 B → $6000–$7FFF)
  h  – nahrání Intel HEX (libovolná adresa)
  s  – skok na $6000
  m  – EWOZ / WozMon monitor
  ^R – soft restart bootloaderu

Závislosti: pip install pyserial
"""

import tkinter as tk
from tkinter import ttk, filedialog, messagebox
from tkinter import font as tkfont
import serial
import serial.tools.list_ports
import threading
import socket
import os
import time
import queue
import re

BAUD_RATE   = 19200
UPLOAD_SIZE = 8192
CHUNK_SIZE  = 128

DEFAULT_TCP_HOST = "127.0.0.1"
DEFAULT_TCP_PORT = "6551"
BASIC_TIMEOUT = 15
BASIC_PROMPT = b"\r\nBASIC> "
IHEX_TIMEOUT = 15
IHEX_LOAD_PROMPT = b"Send iHEX (ESC=abort)..."
IHEX_LOAD_SUCCESS = b"iHEX OK."
IHEX_LOAD_ERROR = b"?iHEX chksum."
APPARTUS_SHELL_PROMPT = b"> "


def read_basic_lines(path: str) -> list[bytes]:
    """Validate the entire BASIC source before sending anything."""
    with open(path, encoding="ascii", newline=None) as f:
        source = f.read()

    lines = []
    for number, line in enumerate(source.split("\n"), 1):
        line = line.strip(" ")
        if not line:
            continue
        if len(line) > 80 or any(not 32 <= ord(ch) <= 126 for ch in line):
            raise ValueError(f"Řádek {number}: povoleno je nejvýše 80 tisknutelných ASCII znaků.")
        match = re.match(r"^([0-9]+)(.*)$", line)
        if not match or not match.group(2).strip() or not 1 <= int(match.group(1)) <= 65535:
            raise ValueError(f"Řádek {number}: očekáván nenulový číselný štítek a příkaz.")
        lines.append(line.encode("ascii"))
    if not lines:
        raise ValueError("Soubor BASIC neobsahuje žádné programové řádky.")
    return lines


def send_basic(conn, responses: queue.Queue, lines: list[bytes], progress):
    """Send only after the interpreter confirms each character and line."""
    pending = bytearray()

    def receive(expected: bytes):
        deadline = time.monotonic() + BASIC_TIMEOUT
        while len(pending) < len(expected):
            if not conn.is_open:
                raise ConnectionError("Spojení bylo přerušeno.")
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError("BASIC neodpovídá. Zkontroluj, zda je otevřený na promptu.")
            try:
                pending.extend(responses.get(timeout=min(remaining, 0.1)))
            except queue.Empty:
                continue
        received = bytes(pending[:len(expected)])
        del pending[:len(expected)]
        if received != expected:
            raise ValueError(f"Neočekávaná odpověď BASICu: {received!r}")

    conn.write(b"\r")
    receive(BASIC_PROMPT)
    for index, line in enumerate(lines, 1):
        for byte in line:
            conn.write(bytes([byte]))
            receive(bytes([byte]).upper())
        conn.write(b"\r")
        receive(BASIC_PROMPT)
        progress(index)


def send_appartus_hex(conn, responses: queue.Queue, payload: bytes, progress):
    """Ask the AppartusOS shell to LOAD, then send and verify Intel HEX."""
    pending = bytearray()

    def receive(expected: bytes, timeout_message: str, failures=()):
        deadline = time.monotonic() + IHEX_TIMEOUT
        while True:
            for marker, message in failures:
                if marker in pending:
                    raise ValueError(message)
            marker_index = pending.find(expected)
            if marker_index >= 0:
                del pending[:marker_index + len(expected)]
                return
            if not conn.is_open:
                raise ConnectionError("Spojení bylo přerušeno.")
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError(timeout_message)
            try:
                pending.extend(responses.get(timeout=min(remaining, 0.1)))
            except queue.Empty:
                continue

    conn.write(b"LOAD\r")
    receive(
        IHEX_LOAD_PROMPT,
        "AppartusOS nepotvrdil LOAD. Zkontroluj, zda je shell na promptu.",
        ((b"?Cmd:", "AppartusOS nepřijal příkaz LOAD."),),
    )

    sent = 0
    for offset in range(0, len(payload), CHUNK_SIZE):
        if not conn.is_open:
            raise ConnectionError("Spojení bylo přerušeno.")
        chunk = payload[offset:offset + CHUNK_SIZE]
        conn.write(chunk)
        sent += len(chunk)
        progress(sent)

    receive(
        IHEX_LOAD_SUCCESS,
        "AppartusOS nedokončil načtení Intel HEX.",
        ((IHEX_LOAD_ERROR,
          "AppartusOS nahlásil chybu kontrolního součtu Intel HEX."),),
    )
    receive(
        APPARTUS_SHELL_PROMPT,
        "AppartusOS se po načtení nevrátil do shellu.",
    )


def send_appartus_command(conn, responses: queue.Queue, command: str,
                          failures=()) -> bytes:
    """Send one shell command and return its response before the next prompt."""
    conn.write(command.encode("ascii") + b"\r")
    pending = bytearray()
    deadline = time.monotonic() + IHEX_TIMEOUT
    while True:
        for marker, message in failures:
            if marker in pending:
                raise ValueError(message)
        prompt_index = pending.find(APPARTUS_SHELL_PROMPT)
        if prompt_index >= 0:
            return bytes(pending[:prompt_index])
        if not conn.is_open:
            raise ConnectionError("Spojení bylo přerušeno.")
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError(f"AppartusOS neodpověděl na příkaz {command}.")
        try:
            pending.extend(responses.get(timeout=min(remaining, 0.1)))
        except queue.Empty:
            continue


def validate_ihex_records(records: list[str]):
    if not records:
        raise ValueError("Prázdný Intel HEX soubor.")
    eof_seen = False
    for index, record in enumerate(records):
        try:
            raw = bytes.fromhex(record[1:])
        except ValueError as exc:
            raise ValueError(f"Neplatný Intel HEX záznam {index + 1}.") from exc
        if (not record.startswith(":") or len(raw) < 5
                or len(raw) != raw[0] + 5 or sum(raw) & 0xFF):
            raise ValueError(f"Neplatný Intel HEX záznam {index + 1}.")
        if eof_seen:
            raise ValueError("Za EOF záznamem jsou další Intel HEX záznamy.")
        address = int.from_bytes(raw[1:3], "big")
        record_type = raw[3]
        data = raw[4:-1]
        if record_type == 0 and address + raw[0] > 0x10000:
            raise ValueError("Intel HEX datový záznam překračuje 16bitovou adresu.")
        if record_type in (2, 4) and int.from_bytes(data, "big"):
            raise ValueError(
                "AppartusOS LOAD nepodporuje rozšířené adresy nad 64 KB."
            )
        if record_type == 1:
            if raw[0] != 0 or address != 0 or index != len(records) - 1:
                raise ValueError("Neplatný nebo předčasný Intel HEX EOF záznam.")
            eof_seen = True
    if not eof_seen:
        raise ValueError("Intel HEX soubor neobsahuje EOF záznam.")


def ihex_run_region(records: list[str]):
    """Return (start, size) for a contiguous application-RAM image, if safe."""
    regions = []
    eof_seen = False
    for record in records:
        try:
            raw = bytes.fromhex(record[1:])
        except ValueError:
            return None
        if eof_seen or len(raw) < 5 or sum(raw) & 0xFF:
            return None
        count = raw[0]
        address = int.from_bytes(raw[1:3], "big")
        record_type = raw[3]
        data = raw[4:-1]
        if len(data) != count:
            return None

        if record_type == 0:
            if count:
                end = address + count
                if end > 0x10000:
                    return None
                regions.append((address, end))
        elif record_type in (2, 4):
            if count != 2 or address != 0:
                return None
            if int.from_bytes(data, "big"):
                return None
        elif record_type in (3, 5):
            return None
        elif record_type == 1:
            if count != 0 or address != 0:
                return None
            eof_seen = True
        else:
            return None

    if not eof_seen or not regions:
        return None
    regions.sort()
    start, end = regions[0]
    for region_start, region_end in regions[1:]:
        if region_start != end:
            return None
        end = region_end
    if start < 0x0200 or end > 0x6000:
        return None
    return start, end - start


def ramdisk_names(directory: bytes) -> set[str]:
    names = set()
    for line in directory.decode("ascii", errors="replace").splitlines():
        if line.startswith("#") or len(line) < 10 or line[1] != " ":
            continue
        name = line[2:10].strip().upper()
        if re.fullmatch(r"[A-Z0-9_]{1,8}", name):
            names.add(name)
    return names


def choose_ramdisk_name(filename: str, existing: set[str]) -> str:
    if len(existing) >= 16:
        raise ValueError("RAMDisk má obsazeno všech 16 souborů.")
    stem = os.path.splitext(os.path.basename(filename))[0].upper()
    base = re.sub(r"[^A-Z0-9_]", "", stem)[:8] or "PROGRAM"
    if base not in existing:
        return base
    for suffix_value in range(1, 16):
        suffix = f"{suffix_value:X}"
        candidate = base[:8 - len(suffix)] + suffix
        if candidate not in existing:
            return candidate
    raise ValueError("RAMDisk má obsazeno všech 16 názvů souborů.")


def save_and_run_appartus_program(conn, responses: queue.Queue, filename: str,
                                  address: int, size: int) -> str:
    directory = send_appartus_command(
        conn,
        responses,
        "DIR",
        ((b"RAMDisk not formatted",
          "RAMDisk není naformátovaný; použij FORMAT v AppartusOS."),),
    )
    name = choose_ramdisk_name(filename, ramdisk_names(directory))
    saved = send_appartus_command(
        conn,
        responses,
        f"SAVE {name} {address:04X} {size:04X}",
        (
            (b"?RAMDisk full or bad args.",
             "AppartusOS nemohl uložit program; zkontroluj volné místo RAMDisku."),
            (b"?Args.", "AppartusOS odmítl příkaz SAVE."),
        ),
    )
    if b"Saved." not in saved:
        raise ValueError("AppartusOS nepotvrdil uložení programu.")
    conn.write(f"RUN {name}\r".encode("ascii"))
    return name


# ---------------------------------------------------------------------------
# Abstrakce připojení — jednotné rozhraní pro COM i TCP
# ---------------------------------------------------------------------------

class SerialConn:
    """Wrapper kolem pyserial."""
    def __init__(self, port: str, baud: int):
        self._ser = serial.Serial(
            port, baud,
            bytesize=serial.EIGHTBITS,
            parity=serial.PARITY_NONE,
            stopbits=serial.STOPBITS_ONE,
            timeout=0.05,
        )

    @property
    def is_open(self) -> bool:
        return self._ser and self._ser.is_open

    def write(self, data: bytes):
        self._ser.write(data)

    def read(self, n: int) -> bytes:
        return self._ser.read(n)

    def close(self):
        try:
            self._ser.close()
        except Exception:
            pass

    def description(self) -> str:
        return f"{self._ser.port}  {self._ser.baudrate} Bd 8N1"


class TcpConn:
    """TCP socket – pro p65emu nebo com2tcp bridge."""
    def __init__(self, host: str, port: int):
        self._sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._sock.connect((host, port))
        self._sock.setblocking(False)
        self._host = host
        self._port = port
        self._open = True

    @property
    def is_open(self) -> bool:
        return self._open

    def write(self, data: bytes):
        self._sock.sendall(data)

    def read(self, n: int) -> bytes:
        try:
            data = self._sock.recv(n)
            if not data:
                self._open = False
            return data
        except BlockingIOError:
            return b""
        except OSError:
            self._open = False
            return b""

    def close(self):
        self._open = False
        try:
            self._sock.close()
        except Exception:
            pass

    def description(self) -> str:
        return f"TCP  {self._host}:{self._port}"


# ---------------------------------------------------------------------------
# WozMon-style terminálový widget
# ---------------------------------------------------------------------------

class TerminalWidget(tk.Frame):
    """
    Interaktivní terminál stylizovaný jako WozMon / Apple-1.

    Přímý vstup přímo do plochy terminálu:
      - Znaky se okamžitě zobrazí (lokální echo), automaticky uppercase.
      - Backspace maže poslední zadaný znak.
      - Enter odešle celý řádek s CR.
      - ^R odešle byte $12 (soft restart bootloaderu).
      - ^C odešle byte $03.

    Příchozí data jsou vkládána před aktuálně rozepsaný vstup; zvládá
    CR, LF, CRLF a BS (0x08) ze vzdálené strany.
    """

    def __init__(self, parent, send_callback=None, font=None, **kwargs):
        super().__init__(parent, **kwargs)
        self._send_cb = send_callback
        self._input_buf: list[str] = []

        self._text = tk.Text(
            self,
            bg="#000000", fg="#c8ffc8",
            insertbackground="#c8ffc8",
            selectbackground="#1a4a1a",
            font=font or ("Courier New", 10),
            wrap="char",
            width=64, height=20,
            relief="flat",
            cursor="xterm",
            exportselection=True,
        )
        vsb = ttk.Scrollbar(self, orient="vertical", command=self._text.yview)
        self._text.config(yscrollcommand=vsb.set)
        self._text.grid(row=0, column=0, sticky="nsew")
        vsb.grid(row=0, column=1, sticky="ns")
        self.grid_rowconfigure(0, weight=1)
        self.grid_columnconfigure(0, weight=1)

        # Barevné tagy
        self._text.tag_config("rx",    foreground="#c8ffc8")   # příjem – fosforová zelená
        self._text.tag_config("tx",    foreground="#ffffff")   # lokální echo – bílá
        self._text.tag_config("info",  foreground="#4a9a4a")   # systémové zprávy
        self._text.tag_config("error", foreground="#cc4444")   # chyby – červená
        self._text.tag_config("prog",  foreground="#9acd9a")   # průběh nahrávání

        self._text.config(state="disabled")

        # Focus kliknutím
        self._text.bind("<Button-1>", lambda e: self._text.focus_set())

        # Klávesové zkratky — vše zachytit, nic nepustit do widgetu
        self._text.bind("<Key>",       self._on_key)
        self._text.bind("<BackSpace>", self._on_backspace)
        self._text.bind("<Return>",    self._on_enter)
        self._text.bind("<KP_Enter>",  self._on_enter)
        self._text.bind("<Delete>",    lambda e: "break")
        self._text.bind("<Control-c>", self._on_ctrl_c)
        self._text.bind("<Control-r>", self._on_ctrl_r)
        # Šipky a PgUp/PgDn — nechme scrollovat, ale ne pohybovat kurzorem
        for key in ("<Left>", "<Right>", "<Up>", "<Down>", "<Home>", "<End>"):
            self._text.bind(key, lambda e: "break")

    # ── veřejné API ─────────────────────────────────────────────────────────

    def append_rx(self, text: str):
        """Vlož přijatá data — před aktuálně rozepsaný vstup."""
        if not text:
            return
        processed = self._process_rx(text)
        if not processed:
            return
        self._text.config(state="normal")
        n = len(self._input_buf)
        if n:
            # Dočasně odstraň rozepsaný vstup, vlož RX, obnov vstup
            self._text.delete(f"end-{n + 1}c", "end-1c")
            self._text.insert(tk.END, processed, "rx")
            self._text.insert(tk.END, "".join(self._input_buf), "tx")
        else:
            self._text.insert(tk.END, processed, "rx")
        self._text.see(tk.END)
        self._text.config(state="disabled")

    def log(self, msg: str, tag: str = "info"):
        """Vlož lokální systémovou zprávu (info / error / prog)."""
        self._text.config(state="normal")
        n = len(self._input_buf)
        if n:
            self._text.delete(f"end-{n + 1}c", "end-1c")
            self._text.insert(tk.END, msg, tag)
            self._text.insert(tk.END, "".join(self._input_buf), "tx")
        else:
            self._text.insert(tk.END, msg, tag)
        self._text.see(tk.END)
        self._text.config(state="disabled")

    def clear(self):
        self._text.config(state="normal")
        self._text.delete("1.0", tk.END)
        self._text.config(state="disabled")
        self._input_buf.clear()

    def focus(self):
        self._text.focus_set()

    # ── zpracování příchozích dat ────────────────────────────────────────────

    def _process_rx(self, raw: str) -> str:
        """CR / LF / CRLF / BS z příchozího streamu → čistý výstup."""
        out: list[str] = []
        i = 0
        while i < len(raw):
            c = raw[i]
            if c == "\r":
                if i + 1 < len(raw) and raw[i + 1] == "\n":
                    out.append("\n")
                    i += 2
                    continue
                else:
                    out.append("\n")
            elif c == "\n":
                out.append("\n")
            elif c == "\x08":   # BS — smaž poslední zobrazený znak
                if out:
                    out.pop()
            elif c == "\x07":   # BEL — ignoruj
                pass
            elif c >= " " or c == "\t":
                out.append(c)
            i += 1
        return "".join(out)

    # ── obsluha kláves ───────────────────────────────────────────────────────

    def _on_key(self, event):
        if event.char and (event.char.isprintable() or event.char == " "):
            ch = event.char.upper()   # WozMon — vždy uppercase
            self._input_buf.append(ch)
            self._text.config(state="normal")
            self._text.insert(tk.END, ch, "tx")
            self._text.see(tk.END)
            self._text.config(state="disabled")
        return "break"

    def _on_backspace(self, event):
        if self._input_buf:
            self._input_buf.pop()
            self._text.config(state="normal")
            self._text.delete("end-2c", "end-1c")
            self._text.config(state="disabled")
        return "break"

    def _on_enter(self, event):
        line = "".join(self._input_buf)
        self._input_buf.clear()
        self._text.config(state="normal")
        self._text.insert(tk.END, "\n", "tx")
        self._text.see(tk.END)
        self._text.config(state="disabled")
        if self._send_cb and line:
            self._send_cb(line)
        return "break"

    def _on_ctrl_c(self, event):
        if self._send_cb:
            self._send_cb("\x03")
        return "break"

    def _on_ctrl_r(self, event):
        # Vymaž rozepsaný vstup a pošli ^R
        n = len(self._input_buf)
        if n:
            self._text.config(state="normal")
            self._text.delete(f"end-{n + 1}c", "end-1c")
            self._text.config(state="disabled")
            self._input_buf.clear()
        if self._send_cb:
            self._send_cb("\x12")
        return "break"


# ---------------------------------------------------------------------------
class P65Uploader:
    def __init__(self, root: tk.Tk):
        self.root  = root
        self.conn  = None          # SerialConn nebo TcpConn
        self.running = False
        self.rx_queue: queue.Queue = queue.Queue()
        self._upload_in_progress = False
        self._upload_total = UPLOAD_SIZE
        self._basic_responses = None
        self._hex_responses = None
        self._font_size = 10
        self._ui_font = tkfont.nametofont("TkDefaultFont", root=root).copy()
        self._ui_font.configure(size=self._font_size)
        self._terminal_font = tkfont.Font(
            root=root, family="Courier New", size=self._font_size
        )

        root.title("P65 SBC Uploader")
        root.geometry("800x700")
        root.minsize(640, 520)
        root.resizable(True, True)
        root.protocol("WM_DELETE_WINDOW", self._on_close)

        self._build_ui()
        self._refresh_ports()
        self._poll_rx()

    # -----------------------------------------------------------------------
    # UI
    # -----------------------------------------------------------------------
    def _build_ui(self):
        PAD = dict(padx=6, pady=4)
        ttk.Style(self.root).configure(".", font=self._ui_font)

        self.root.grid_columnconfigure(0, weight=1)
        self.root.grid_rowconfigure(3, weight=1)

        # ── Připojení ───────────────────────────────────────────────────────
        frm_conn = ttk.LabelFrame(self.root, text="Připojení")
        frm_conn.grid(row=0, column=0, columnspan=2, sticky="ew", **PAD)

        self.mode_var = tk.StringVar(value="com")
        ttk.Radiobutton(frm_conn, text="COM port", variable=self.mode_var,
                        value="com", command=self._on_mode_change
                        ).grid(row=0, column=0, padx=(6, 2), pady=4)
        ttk.Radiobutton(frm_conn, text="TCP (emulátor)", variable=self.mode_var,
                        value="tcp", command=self._on_mode_change
                        ).grid(row=0, column=1, padx=(2, 6), pady=4)

        # COM pole
        self.frm_com = ttk.Frame(frm_conn)
        self.frm_com.grid(row=1, column=0, columnspan=2, sticky="ew")

        ttk.Label(self.frm_com, text="Port:").grid(row=0, column=0, **PAD)
        self.port_var = tk.StringVar()
        self.port_cb  = ttk.Combobox(self.frm_com, textvariable=self.port_var,
                                     width=16, state="readonly")
        self.port_cb.grid(row=0, column=1, **PAD)
        self.frm_com.grid_columnconfigure(1, weight=1)
        self.btn_refresh = ttk.Button(self.frm_com, text="↺", width=3,
                                      command=self._refresh_ports)
        self.btn_refresh.grid(row=0, column=2, **PAD)
        ttk.Label(self.frm_com, text=f"{BAUD_RATE} Bd 8N1",
                  foreground="gray").grid(row=0, column=3, **PAD)

        # TCP pole
        self.frm_tcp = ttk.Frame(frm_conn)
        self.frm_tcp.grid(row=1, column=0, columnspan=2, sticky="ew")
        self.frm_tcp.grid_remove()

        ttk.Label(self.frm_tcp, text="Host:").grid(row=0, column=0, **PAD)
        self.tcp_host_var = tk.StringVar(value=DEFAULT_TCP_HOST)
        ttk.Entry(self.frm_tcp, textvariable=self.tcp_host_var,
                  width=16).grid(row=0, column=1, **PAD)
        self.frm_tcp.grid_columnconfigure(1, weight=1)
        ttk.Label(self.frm_tcp, text="Port:").grid(row=0, column=2, **PAD)
        self.tcp_port_var = tk.StringVar(value=DEFAULT_TCP_PORT)
        ttk.Entry(self.frm_tcp, textvariable=self.tcp_port_var,
                  width=7).grid(row=0, column=3, **PAD)

        # Připojit / Odpojit + status
        frm_btns = ttk.Frame(frm_conn)
        frm_btns.grid(row=2, column=0, columnspan=2, sticky="ew")

        self.btn_connect = ttk.Button(frm_btns, text="Připojit",
                                      command=self._toggle_connect)
        self.btn_connect.grid(row=0, column=0, **PAD)
        self.lbl_status = ttk.Label(frm_btns, text="●  Odpojeno",
                                    foreground="gray")
        self.lbl_status.grid(row=0, column=1, padx=10)

        # ── Nahrání souboru ─────────────────────────────────────────────────
        frm_file = ttk.LabelFrame(self.root, text="Nahrání programu")
        frm_file.grid(row=1, column=0, columnspan=2, sticky="ew", **PAD)

        self.file_var = tk.StringVar()
        ttk.Entry(frm_file, textvariable=self.file_var, width=46,
                  state="readonly").grid(row=0, column=0, sticky="ew", **PAD)
        ttk.Button(frm_file, text="Vybrat soubor…",
                   command=self._pick_file).grid(row=0, column=1, **PAD)
        self.btn_upload = ttk.Button(frm_file, text="⬆  Nahrát",
                                     command=self._upload, state="disabled")
        self.btn_upload.grid(row=0, column=2, **PAD)
        frm_file.grid_columnconfigure(0, weight=1)

        self.progress = ttk.Progressbar(frm_file, length=350,
                                        maximum=UPLOAD_SIZE, mode="determinate")
        self.progress.grid(row=1, column=0, columnspan=2, sticky="ew",
                           padx=6, pady=(0, 4))
        self.lbl_progress = ttk.Label(frm_file, text="")
        self.lbl_progress.grid(row=1, column=2, **PAD)

        # ── Rychlé příkazy ──────────────────────────────────────────────────
        frm_cmd = ttk.LabelFrame(self.root, text="Příkazy")
        frm_cmd.grid(row=2, column=0, columnspan=2, sticky="ew", **PAD)

        cmds = [
            ("▶  Start ($6000)", self._cmd_start,   "green"),
            ("M  WozMon",        self._cmd_monitor,  None),
            ("^R Restart",       self._cmd_reset,    "red"),
        ]
        for col, (label, cmd, fg) in enumerate(cmds):
            btn = ttk.Button(frm_cmd, text=label, command=cmd, width=18)
            btn.grid(row=0, column=col, **PAD)
            if fg:
                btn.configure(style=f"{fg}.TButton")

        # ── Terminál ────────────────────────────────────────────────────────
        frm_term = ttk.LabelFrame(
            self.root,
            text="Terminál  [přímý vstup · Enter = odeslat · Backspace · ^R = restart]",
        )
        frm_term.grid(row=3, column=0, columnspan=2, sticky="nsew", **PAD)

        self.terminal = TerminalWidget(
            frm_term, send_callback=self._terminal_send,
            font=self._terminal_font,
        )
        self.terminal.grid(row=0, column=0, columnspan=2, sticky="nsew",
                           padx=6, pady=(4, 0))
        frm_term.grid_columnconfigure(0, weight=1)

        frm_term.grid_rowconfigure(0, weight=1)
        frm_term_actions = ttk.Frame(frm_term)
        frm_term_actions.grid(
            row=1, column=0, columnspan=2, sticky="ew", padx=6, pady=(2, 4)
        )
        ttk.Label(frm_term_actions, text="Písmo").grid(row=0, column=0)
        self.btn_font_down = ttk.Button(
            frm_term_actions, text="A-", width=3,
            command=lambda: self._set_font_size(-1),
        )
        self.btn_font_down.grid(row=0, column=1, padx=(6, 4))
        self.lbl_font_size = ttk.Label(
            frm_term_actions, text=f"{self._font_size} pt", width=5, anchor="center"
        )
        self.lbl_font_size.grid(row=0, column=2)
        self.btn_font_up = ttk.Button(
            frm_term_actions, text="A+", width=3,
            command=lambda: self._set_font_size(1),
        )
        self.btn_font_up.grid(row=0, column=3, padx=(4, 10))
        ttk.Button(
            frm_term_actions, text="Vymazat", command=self.terminal.clear
        ).grid(row=0, column=4, sticky="e")
        frm_term_actions.grid_columnconfigure(4, weight=1)

        style = ttk.Style()
        style.configure("green.TButton", foreground="darkgreen")
        style.configure("red.TButton",   foreground="darkred")

    def _set_font_size(self, delta: int):
        self._font_size = max(8, min(20, self._font_size + delta))
        self._ui_font.configure(size=self._font_size)
        self._terminal_font.configure(size=self._font_size)
        self.lbl_font_size.configure(text=f"{self._font_size} pt")
        self.btn_font_down.configure(
            state="disabled" if self._font_size == 8 else "normal"
        )
        self.btn_font_up.configure(
            state="disabled" if self._font_size == 20 else "normal"
        )

    # -----------------------------------------------------------------------
    def _on_mode_change(self):
        if self.conn:
            self._disconnect()
        if self.mode_var.get() == "tcp":
            self.frm_com.grid_remove()
            self.frm_tcp.grid()
        else:
            self.frm_tcp.grid_remove()
            self.frm_com.grid()

    # -----------------------------------------------------------------------
    # Porty
    # -----------------------------------------------------------------------
    def _refresh_ports(self):
        ports = [p.device for p in serial.tools.list_ports.comports()]
        self.port_cb["values"] = ports
        if ports and not self.port_var.get():
            self.port_var.set(ports[0])

    # -----------------------------------------------------------------------
    # Připojení
    # -----------------------------------------------------------------------
    def _toggle_connect(self):
        if self.conn and self.conn.is_open:
            self._disconnect()
        elif self._upload_in_progress:
            self._log("Počkej na ukončení přenosu.\n", "error")
        else:
            self._connect()

    def _connect(self):
        try:
            if self.mode_var.get() == "tcp":
                host = self.tcp_host_var.get().strip() or DEFAULT_TCP_HOST
                port = int(self.tcp_port_var.get().strip() or DEFAULT_TCP_PORT)
                self.conn = TcpConn(host, port)
            else:
                com = self.port_var.get()
                if not com:
                    messagebox.showerror("Chyba", "Vyber COM port.")
                    return
                self.conn = SerialConn(com, BAUD_RATE)

            self.running = True
            threading.Thread(target=self._read_loop, daemon=True).start()

            desc = self.conn.description()
            self.lbl_status.config(text=f"●  {desc}", foreground="green")
            self.btn_connect.config(text="Odpojit")
            self.btn_upload.config(state="normal")
            self._log(f"Připojeno: {desc}\n", "info")
            self.terminal.focus()

        except (serial.SerialException, OSError, ValueError) as e:
            messagebox.showerror("Chyba připojení", str(e))
            self.conn = None

    def _disconnect(self):
        self.running = False
        if self.conn:
            self.conn.close()
            self.conn = None
        self.lbl_status.config(text="●  Odpojeno", foreground="gray")
        self.btn_connect.config(text="Připojit")
        self.btn_upload.config(state="disabled")
        self._log("Odpojeno.\n", "info")

    # -----------------------------------------------------------------------
    # Čtení (vlákno)
    # -----------------------------------------------------------------------
    def _read_loop(self):
        while self.running and self.conn and self.conn.is_open:
            data = self.conn.read(64)
            if data:
                self.rx_queue.put(data)
                responses = self._basic_responses
                if responses is not None:
                    responses.put(data)
                responses = self._hex_responses
                if responses is not None:
                    responses.put(data)
            else:
                time.sleep(0.01)
        if self.running:
            self.running = False
            self.root.after(0, self._on_remote_disconnect)

    def _on_remote_disconnect(self):
        if self.conn:
            self.conn.close()
            self.conn = None
        self.lbl_status.config(text="●  Odpojeno", foreground="gray")
        self.btn_connect.config(text="Připojit")
        self.btn_upload.config(state="disabled")
        self._log("Spojení ukončeno vzdálenou stranou.\n", "error")

    def _poll_rx(self):
        try:
            while True:
                data = self.rx_queue.get_nowait()
                text = data.decode("ascii", errors="replace")
                self.terminal.append_rx(text)
        except queue.Empty:
            pass
        finally:
            self.root.after(50, self._poll_rx)

    # -----------------------------------------------------------------------
    # Terminál — pomocné metody
    # -----------------------------------------------------------------------
    def _log(self, msg: str, tag: str = "info"):
        self.terminal.log(msg, tag)

    def _clear_term(self):
        self.terminal.clear()

    # -----------------------------------------------------------------------
    # Vstup z terminálu
    # -----------------------------------------------------------------------
    def _terminal_send(self, text: str):
        """Odeslání řádku zadaného přímo v terminálu (Enter)."""
        if self._upload_in_progress:
            self._log("Během přenosu nelze odesílat příkazy.\n", "error")
            return
        if not (self.conn and self.conn.is_open):
            self._log("Nejprve se připoj.\n", "error")
            return
        self.conn.write((text + "\r").encode("ascii", errors="replace"))

    def _send_byte(self, b: bytes):
        if self._upload_in_progress:
            self._log("Během přenosu nelze odesílat příkazy.\n", "error")
            return False
        if self._is_connected():
            self.conn.write(b)
            return True
        return False

    # -----------------------------------------------------------------------
    # Příkazy bootloaderu
    # -----------------------------------------------------------------------
    def _cmd_start(self):
        if self._send_byte(b"s"):
            self._log("→ S  (spuštění z $6000)\n", "info")

    def _cmd_monitor(self):
        if self._send_byte(b"m"):
            self._log("→ M  (EWOZ / WozMon)\n", "info")

    def _cmd_reset(self):
        if self._send_byte(b"\x12"):
            self._log("→ ^R (soft restart)\n", "info")

    # -----------------------------------------------------------------------
    # Výběr souboru
    # -----------------------------------------------------------------------
    def _pick_file(self):
        path = filedialog.askopenfilename(
            title="Vyber soubor programu",
            filetypes=[
                ("Programy P65",    "*.bin *.hex *.bas"),
                ("Binární soubory", "*.bin"),
                ("Intel HEX",       "*.hex"),
                ("BASIC",           "*.bas"),
                ("Všechny soubory", "*.*"),
            ],
            initialdir=os.path.join(os.path.dirname(__file__), "..",
                                    "Firmware", "ramtest", "output"),
        )
        if not path:
            return

        self.file_var.set(path)
        ext  = os.path.splitext(path)[1].lower()
        size = os.path.getsize(path)

        if ext == ".hex":
            try:
                with open(path) as f:
                    lines = [l.strip() for l in f if l.strip().startswith(":")]
                rec_count = sum(
                    1 for l in lines if not l.upper().startswith(":00000001")
                )
                self._log(
                    f"Soubor: {os.path.basename(path)}"
                    f"  ({rec_count} záznamů IHex, {size} B)\n", "info"
                )
            except Exception:
                self._log(f"Soubor: {os.path.basename(path)}  ({size} B)\n", "info")
            self.btn_upload.config(text="⬆  Nahrát a spustit")
        elif ext == ".bas":
            self._log(f"Soubor: {os.path.basename(path)}  ({size} B, BASIC)\n", "info")
            self.btn_upload.config(text="⬆  Nahrát BASIC")
        else:
            ok = size == UPLOAD_SIZE
            self._log(
                f"Soubor: {os.path.basename(path)}  ({size} B"
                + ("" if ok else f"  ≠ {UPLOAD_SIZE} B !")
                + ")\n",
                "info" if ok else "error",
            )
            self.btn_upload.config(text="⬆  Nahrát (w) bin")

    # -----------------------------------------------------------------------
    # Nahrání
    # -----------------------------------------------------------------------
    def _upload(self):
        if self._upload_in_progress or not self._is_connected():
            return
        path = self.file_var.get()
        if not path or not os.path.exists(path):
            messagebox.showerror("Chyba", "Nejprve vyber soubor (.bin, .hex nebo .bas)")
            return
        ext = os.path.splitext(path)[1].lower()
        if ext == ".hex":
            threading.Thread(target=self._do_upload_hex, args=(path,),
                             daemon=True).start()
        elif ext == ".bas":
            try:
                lines = read_basic_lines(path)
            except (OSError, UnicodeError, ValueError) as e:
                messagebox.showerror("Neplatný BASIC soubor", str(e))
                return
            self._upload_in_progress = True
            self._basic_responses = queue.Queue()
            self.btn_upload.config(state="disabled")
            threading.Thread(target=self._do_upload_basic,
                             args=(self.conn, self._basic_responses, lines),
                             daemon=True).start()
        else:
            size = os.path.getsize(path)
            if size != UPLOAD_SIZE:
                messagebox.showerror(
                    "Špatná velikost",
                    f"Soubor .bin musí mít přesně {UPLOAD_SIZE} B.\n"
                    f"Tento soubor má {size} B.",
                )
                return
            threading.Thread(target=self._do_upload_bin, args=(path,),
                             daemon=True).start()

    def _do_upload_basic(self, conn, responses, lines):
        total = len(lines)
        self._upload_total = total
        self.root.after(0, self.progress.config, {"maximum": total, "value": 0})
        self.root.after(0, self._log,
                        f"→ BASIC ({total} řádků; čekám na prompt)\n", "info")
        try:
            send_basic(conn, responses, lines,
                       lambda sent: self.root.after(
                           0, self._update_basic_progress, sent, total))
            self.root.after(0, self._log,
                            f"BASIC: přeneseno {total} řádků. Spusť příkazem RUN.\n",
                            "info")
        except (OSError, serial.SerialException, ValueError, TimeoutError) as e:
            self.root.after(0, self._log, f"Chyba přenosu BASIC: {e}\n", "error")
        finally:
            self._basic_responses = None
            self._upload_in_progress = False
            self.root.after(0, self._finish_basic_upload)

    def _finish_basic_upload(self):
        state = "normal" if self.conn and self.conn.is_open else "disabled"
        self.btn_upload.config(state=state)

    def _update_basic_progress(self, sent, total):
        self.progress.config(value=sent)
        self.lbl_progress.config(text=f"{sent * 100 // total} %")

    # -----------------------------------------------------------------------
    # Raw binary (příkaz 'w')
    # -----------------------------------------------------------------------
    def _do_upload_bin(self, path: str):
        self._upload_in_progress = True
        self._upload_total = UPLOAD_SIZE
        self.root.after(0, self.btn_upload.config, {"state": "disabled"})
        self.root.after(0, self.progress.config,
                        {"maximum": UPLOAD_SIZE, "value": 0})
        try:
            with open(path, "rb") as f:
                data = f.read()

            self.conn.write(b"w")
            self.root.after(0, self._log, "→ W  (čekám na bootloader…)\n", "info")
            time.sleep(0.3)

            sent = 0
            for i in range(0, len(data), CHUNK_SIZE):
                if not (self.conn and self.conn.is_open):
                    self.root.after(0, self._log,
                                    "Přenos přerušen – spojení ztraceno.\n", "error")
                    return
                chunk = data[i:i + CHUNK_SIZE]
                self.conn.write(chunk)
                sent += len(chunk)
                self.root.after(0, self._update_progress,
                                sent, sent * 100 // UPLOAD_SIZE)

            self.root.after(0, self._log,
                            f"Nahrání dokončeno ({sent} B).\n", "info")
            self.root.after(0, self.progress.config, {"value": UPLOAD_SIZE})
            self.root.after(0, self.lbl_progress.config, {"text": "100 %"})
        except Exception as e:
            self.root.after(0, self._log, f"Chyba při nahrávání: {e}\n", "error")
        finally:
            self._upload_in_progress = False
            self.root.after(0, self.btn_upload.config, {"state": "normal"})

    # -----------------------------------------------------------------------
    # Intel HEX (AppartusOS LOAD)
    # -----------------------------------------------------------------------
    def _do_upload_hex(self, path: str):
        self._upload_in_progress = True
        self.root.after(0, self.btn_upload.config, {"state": "disabled"})
        hex_loaded = False
        try:
            conn = self.conn
            if not conn or not conn.is_open:
                raise ConnectionError("Nejprve se připoj.")
            with open(path, encoding="ascii") as f:
                raw_lines = f.readlines()

            records = [l.strip() for l in raw_lines if l.strip().startswith(":")]
            validate_ihex_records(records)
            run_region = ihex_run_region(records)
            data_recs = sum(
                1 for r in records if r[7:9].upper() == "00"
            )
            payload = b"".join((r + "\r\n").encode("ascii") for r in records)
            total   = len(payload)
            self._upload_total = total
            responses = queue.Queue()
            self._hex_responses = responses

            self.root.after(0, self.progress.config,
                            {"maximum": total, "value": 0})
            self.root.after(
                0, self._log,
                f"→ LOAD  (Intel HEX, {data_recs} datových záznamů, "
                f"{total} B)\n",
                "info",
            )

            send_appartus_hex(
                conn,
                responses,
                payload,
                lambda sent: self.root.after(
                    0, self._update_progress, sent, sent * 100 // total
                ),
            )
            hex_loaded = True

            if run_region:
                address, size = run_region
                name = save_and_run_appartus_program(
                    conn, responses, path, address, size
                )
                self.root.after(
                    0, self._log,
                    f"iHEX OK; uloženo jako {name}, spuštěn příkaz RUN {name}.\n",
                    "info",
                )
            else:
                self.root.after(
                    0, self._log,
                    "iHEX OK; automatické SAVE/RUN přeskočeno: "
                    "HEX není souvislý program v RAM $0200-$5FFF.\n",
                    "info",
                )
            self.root.after(0, self.progress.config, {"value": total})
            self.root.after(0, self.lbl_progress.config, {"text": "100 %"})
        except (OSError, serial.SerialException, UnicodeError, ValueError,
                TimeoutError) as e:
            message = (
                "HEX načten, ale automatické uložení/spuštění selhalo"
                if hex_loaded else "Chyba při nahrávání HEX"
            )
            self.root.after(0, self._log,
                            f"{message}: {e}\n", "error")
        finally:
            self._hex_responses = None
            self._upload_in_progress = False
            self.root.after(0, self._finish_hex_upload)
            self.root.after(0, self.progress.config,
                            {"maximum": UPLOAD_SIZE, "value": 0})
            self.root.after(0, self.lbl_progress.config, {"text": ""})

    def _finish_hex_upload(self):
        state = "normal" if self.conn and self.conn.is_open else "disabled"
        self.btn_upload.config(state=state)

    # -----------------------------------------------------------------------
    def _update_progress(self, sent: int, pct: int):
        self.progress.config(value=sent)
        self.lbl_progress.config(text=f"{pct} %")
        if pct % 10 == 0:
            self._log(f"  … {sent}/{self._upload_total} B  ({pct} %)\n", "prog")

    def _is_connected(self) -> bool:
        if self.conn and self.conn.is_open:
            return True
        messagebox.showwarning("Nepřipojeno", "Nejprve se připoj.")
        return False

    def _on_close(self):
        self._disconnect()
        self.root.destroy()


# ---------------------------------------------------------------------------
def main():
    root = tk.Tk()
    app = P65Uploader(root)
    root.mainloop()


if __name__ == "__main__":
    main()

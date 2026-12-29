#include "../../common/serial_terminal.hpp"
#include <iostream>
#include <stdexcept>
#include <string>

void check(bool value) {
    if (!value) throw std::runtime_error("terminal model assertion failed");
}

int main() {
    using T = studio2::SerialTerminal;
    T t;
    check(t.consume("boot\r\n") == "boot\r\n");
    check(t.consume("\x1b[?10").empty() && !t.active());
    check(t.consume("49h\x1b[2J\x1b[H").empty() && t.active());
    t.consume("\x1b[5;10H\x1b[37;44m\x1b[7mABC");
    const auto cell = t.cells()[4*T::columns+9];
    check(cell.ch == 'A' && cell.fg == 7 && cell.bg == 4 && cell.reverse);
    check(t.x() == 12 && t.y() == 4);
    t.consume("\x1b[?25l\x1b[0m\x1b[5;1H\x1b[2K");
    check(!t.cursorVisible() && t.cells()[4*T::columns+9].ch == ' ');
    t.consume("\x1b[24;80HX");
    check(t.cells().back().ch == 'X' && t.y() == 23);
    t.consume("Y");
    check(t.cells()[22*T::columns+79].ch == 'X' && t.cells()[23*T::columns].ch == 'Y');
    t.consume("\x1b[1T");
    check(t.cells().back().ch == 'X');
    t.consume("\x1b[1S");
    check(t.cells()[22*T::columns+79].ch == 'X');
    t.consume("\x1b[" + std::string(100, '9') + "m");
    check(t.consume("\x1b[?1049l> ") == "> " && !t.active());
    check(t.consume("\x1b[2J") == "\x1b[2J");
    std::cout << "ANSI SERIAL SCREEN PASS\n";
}

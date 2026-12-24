#include "cli_session.hpp"

#include <array>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <random>
#include <sstream>
#include <stdexcept>
#include <string>

namespace {
void require(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}
struct Fixtures {
    std::filesystem::path dir;
    Fixtures() {
        dir = std::filesystem::temp_directory_path()
            / ("p65 cli test " + std::to_string(std::random_device{}()));
        require(std::filesystem::create_directory(dir), "create temporary directory");
    }
    ~Fixtures() {
        std::error_code error;
        std::filesystem::remove(dir / "program.hex", error);
        std::filesystem::remove(dir / "bad.hex", error);
        std::filesystem::remove(dir / "program.bin", error);
        std::filesystem::remove(dir, error);
    }
    void write(const char* name, const std::string& data) const {
        std::ofstream file(dir / name, std::ios::binary);
        file.write(data.data(), static_cast<std::streamsize>(data.size()));
        require(static_cast<bool>(file), "create fixture");
    }
};
}

int main() {
    try {
        std::array<std::uint8_t, 8192> rom{};
        rom[0x1ffc] = 0x00;
        rom[0x1ffd] = 0x02;
        p65::Machine machine;
        machine.loadRom(rom);
        machine.reset();
        Fixtures fixtures;
        fixtures.write("program.hex", ":010400005AA1\n:0400000500000400F3\n:00000001FF\n");
        fixtures.write("bad.hex", ":010400005AA2\n:00000001FF\n");
        fixtures.write("program.bin", std::string("\x12\x34", 2));
        std::istringstream input(std::string(
            "status\n"
            "write 0200 A9428D0003DB\n"
            "set pc 0200\n"
            "disassemble 0200\n"
            "break 0202 on\n"
            "run 100\n"
            "break 0202 off\n"
            "run 100\n"
            "read 0300 1\n"
            "set pc 0200\n"
            "reset\n"
            "run 3 0200\n"
            "read FFFF 2\n"
            "write BFFF 1234\n"
            "read BFFF 1\n"
            "write 0200 $A\n"
            "load-hex ") + (fixtures.dir / "program.hex").string() + "\n"
            "read 0400 1\n"
            "load-hex " + (fixtures.dir / "bad.hex").string() + "\n"
            "read 0400 1\n"
            "load-bin 0500 " + (fixtures.dir / "program.bin").string() + "\n"
            "read 0500 2\n"
            "serial-send 474F0D\n"
            "serial-read 16\n"
            "video\n" + std::string(131101, 'x') + "\n"
            "status\n"
            "quit\n"
            "status\n");
        std::ostringstream output;
        require(runCliSession(machine, input, output) == 0, "CLI session failed");
        std::istringstream responses(output.str());
        std::string line;
        const auto next = [&] {
            require(static_cast<bool>(std::getline(responses, line)), "missing response");
            return line;
        };
        require(next().find("\"pc\":512") != std::string::npos, "reset PC");
        require(next().find("\"bytes_written\":6") != std::string::npos, "write program");
        require(next().find("\"ok\":true") != std::string::npos, "set PC");
        require(next().find("\"mnemonic\":\"LDA\"") != std::string::npos, "disassembly");
        require(next().find("\"ok\":true") != std::string::npos, "set breakpoint");
        const auto stopped = next();
        require(stopped.find("\"steps\":1") != std::string::npos
                && stopped.find("\"reason\":\"breakpoint\"") != std::string::npos
                && stopped.find("\"pc\":514") != std::string::npos, "run to breakpoint");
        require(next().find("\"ok\":true") != std::string::npos, "clear breakpoint");
        const auto halted = next();
        require(halted.find("\"steps\":2") != std::string::npos
                && halted.find("\"reason\":\"halted\"") != std::string::npos, "run to STP");
        require(next().find("\"bytes\":[66]") != std::string::npos, "read result");
        require(next().find("\"ok\":false") != std::string::npos, "reject PC change while stopped");
        require(next().find("\"ok\":true") != std::string::npos, "reset");
        const auto until = next();
        require(until.find("\"steps\":0") != std::string::npos
                && until.find("\"reason\":\"breakpoint\"") != std::string::npos, "run until current PC");
        require(next().find("\"ok\":false") != std::string::npos, "reject wrapped read");
        require(next().find("\"ok\":false") != std::string::npos, "reject RAM boundary write");
        require(next().find("\"bytes\":[0]") != std::string::npos, "failed write is atomic");
        require(next().find("\"ok\":false") != std::string::npos, "reject non-hex byte");
        require(next().find("\"entry\":1024") != std::string::npos, "load HEX and report entry");
        require(next().find("\"bytes\":[90]") != std::string::npos, "read loaded HEX");
        require(next().find("\"ok\":false") != std::string::npos, "reject invalid HEX");
        require(next().find("\"bytes\":[90]") != std::string::npos, "invalid HEX leaves RAM unchanged");
        require(next().find("\"bytes_written\":2") != std::string::npos, "load binary");
        require(next().find("\"bytes\":[18,52]") != std::string::npos, "read loaded binary");
        require(next().find("\"queued\":3") != std::string::npos, "queue serial input");
        require(next().find("\"hex\":\"\"") != std::string::npos, "read empty serial output");
        const auto video = next();
        require(video.find("\"width\":40,\"height\":25") != std::string::npos
                && video.find("\"attributes_hex\":") != std::string::npos, "video memory");
        require(next().find("Command exceeds size limit") != std::string::npos, "reject oversized command");
        require(next().find("\"command\":\"status\"") != std::string::npos, "continue after oversized command");
        require(next().find("\"command\":\"quit\"") != std::string::npos, "quit response");
        require(!std::getline(responses, line), "quit should end session");

        p65::Machine v11(p65::BoardRevision::V11_1_1);
        std::array<std::uint8_t, 0x4000> v11Rom{};
        v11Rom[0x3ffc] = 0x00;
        v11Rom[0x3ffd] = 0xc1;
        v11.loadRom(v11Rom);
        v11.reset();
        std::istringstream v11Input("status\nwrite 7FFF 5A\nread 7FFF 1\nwrite 7FFF AABB\nread 7FFF 1\nquit\n");
        std::ostringstream v11Output;
        require(runCliSession(v11, v11Input, v11Output) == 0, "v11 CLI session failed");
        std::istringstream v11Responses(v11Output.str());
        std::getline(v11Responses, line);
        require(line.find("\"board\":\"11-1-1\"") != std::string::npos
                && line.find("\"ram_bytes\":32768") != std::string::npos
                && line.find("\"gal_config\":\"Project65\"") != std::string::npos, "CLI board status");
        std::getline(v11Responses, line);
        require(line.find("\"bytes_written\":1") != std::string::npos, "v11 RAM write");
        std::getline(v11Responses, line);
        require(line.find("\"bytes\":[90]") != std::string::npos, "v11 RAM read");
        std::getline(v11Responses, line);
        require(line.find("\"ok\":false") != std::string::npos, "v11 boundary write rejected");
        std::getline(v11Responses, line);
        require(line.find("\"bytes\":[90]") != std::string::npos, "v11 boundary write atomic");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

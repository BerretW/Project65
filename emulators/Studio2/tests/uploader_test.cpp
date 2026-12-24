#include "uploader.hpp"
#include "p65/intel_hex.hpp"
#include "p65/machine.hpp"
#include <QAbstractButton>
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QElapsedTimer>
#include <QFile>
#include <QHostAddress>
#include <QLineEdit>
#include <QMessageBox>
#include <QPushButton>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QThread>
#include <QTimer>
#include <functional>
#include <iostream>
#include <span>
#include <stdexcept>

namespace {
void require(bool condition, const char* text) {
    if (!condition) throw std::runtime_error(text);
}
bool waitFor(const std::function<bool()>& condition, int milliseconds = 10000) {
    QElapsedTimer timer;
    timer.start();
    while (!condition() && timer.elapsed() < milliseconds) {
        QCoreApplication::processEvents();
        QThread::msleep(1);
    }
    return condition();
}
QString fixture(QTemporaryDir& directory, const char* name, const QByteArray& contents) {
    const auto path = directory.filePath(name);
    QFile file(path);
    require(file.open(QIODevice::WriteOnly), "open fixture");
    require(file.write(contents) == contents.size(), "write fixture");
    return path;
}

void testFirmware(QApplication& app, const QString& romPath) {
    QFile rom(romPath);
    require(rom.open(QIODevice::ReadOnly), "open AppartusOS ROM");
    const auto bytes = rom.readAll();
    p65::Machine machine(p65::BoardRevision::V11_2_1);
    machine.loadRom(std::span<const std::uint8_t>(
        reinterpret_cast<const std::uint8_t*>(bytes.constData()),
        static_cast<std::size_t>(bytes.size())));
    machine.reset();
    Uploader uploader;
    QByteArray output;
    bool done = false;
    bool success = false;
    QString result;
    QObject::connect(&uploader, &Uploader::emulatorInput, &app, [&](const QByteArray& input) {
        machine.sendSerial(std::span<const std::uint8_t>(
            reinterpret_cast<const std::uint8_t*>(input.constData()),
            static_cast<std::size_t>(input.size())));
    });
    QObject::connect(&uploader, &Uploader::output, &app,
                     [&](const QByteArray& data) { output += data; });
    QObject::connect(&uploader, &Uploader::uploadFinished, &app,
                     [&](bool ok, const QString& text) { done = true; success = ok; result = text; });
    QTimer timer;
    QObject::connect(&timer, &QTimer::timeout, &app, [&] {
        for (int i = 0; i < 10000; ++i) machine.step();
        std::array<std::uint8_t, 4096> response{};
        const auto count = machine.receiveSerial(response);
        if (count)
            uploader.receiveEmulator(QByteArray(
                reinterpret_cast<const char*>(response.data()), static_cast<qsizetype>(count)));
    });
    timer.start(1);
    require(waitFor([&] { return output.contains("> "); }, 30000), "AppartusOS shell prompt");
    QTemporaryDir directory;
    require(directory.isValid(), "firmware temporary directory");
    const auto hex = fixture(directory, "test.hex", ":03300000A92A609A\n:00000001FF\n");
    uploader.findChild<QCheckBox*>("uploadAutoRun")->setChecked(false);
    require(uploader.startUpload(hex), "start HEX against AppartusOS");
    require(waitFor([&] { return done; }, 30000), "AppartusOS HEX completion");
    if (!success) throw std::runtime_error(result.toStdString());
    require(machine.peek(0x3000) == 0xa9 && machine.peek(0x3001) == 0x2a &&
            machine.peek(0x3002) == 0x60, "AppartusOS received HEX bytes");
    done = false;
    const auto basic = fixture(directory, "demo.bas", "10 PRINT 1\n20 END\n");
    require(uploader.startUpload(basic), "start BASIC against AppartusOS");
    require(waitFor([&] { return done; }, 30000), "AppartusOS BASIC completion");
    if (!success) throw std::runtime_error(result.toStdString());
    require(result.contains("LOAD DEMO") && output.contains("Saved."),
            "AppartusOS saved BASIC in RAMDisk");
    output.clear();
    uploader.sendTerminal("BASIC\r");
    require(waitFor([&] { return output.contains("BASIC> "); }, 30000), "enter BASIC");
    output.clear();
    uploader.sendTerminal("LOAD DEMO\r");
    require(waitFor([&] { return output.contains("Loaded.") && output.contains("BASIC> "); }, 30000),
            "BASIC loaded uploaded RAMDisk file");
    output.clear();
    uploader.sendTerminal("LIST\r");
    require(waitFor([&] { return output.contains("20 END") && output.contains("BASIC> "); }, 30000) &&
            output.contains("10 PRINT 1"), "loaded BASIC program lists correctly");
}
}

int main(int argc, char** argv) {
    QApplication app(argc, argv);
    try {
        if (argc > 1) {
            testFirmware(app, QString::fromLocal8Bit(argv[1]));
            return 0;
        }
        QTemporaryDir directory;
        require(directory.isValid(), "temporary directory");
        Uploader uploader;
        auto* autoRun = uploader.findChild<QCheckBox*>("uploadAutoRun");
        require(autoRun, "auto-run control");
        bool done = false, success = false;
        QString result;
        QObject::connect(&uploader, &Uploader::uploadFinished, &app, [&](bool ok, const QString& text) {
            done = true; success = ok; result = text;
        });
        QByteArray sent, sentRecords, command, savedName, savedSize, savedAddress, savedType;
        bool promptComplete = false;
        bool sentBeforePrompt = false;
        bool echoPending = false;
        enum class Device { Hex, HexError, HexRecordError, Basic, BasicFast, BasicFastError, BasicFull, BasicMissing, WrongPrompt, Binary } device = Device::Hex;
        bool basicStarted = false;
        QObject::connect(&uploader, &Uploader::emulatorInput, &app, [&](const QByteArray& data) {
            sent.append(data);
            QByteArray response;
            bool echo = false;
            if (device == Device::Basic) {
                if (data == "\r") {
                    response = "\r\nBASIC> ";
                    basicStarted = true;
                } else if (basicStarted) response = data.toUpper();
            } else if (device != Device::Binary && data.startsWith(':')) {
                if (!promptComplete) sentBeforePrompt = true;
                sentRecords += data + '\n';
                if (data.startsWith(":00000001FF"))
                    response = device == Device::HexError ? "?iHEX chksum.\r\n> " : "\r\niHEX OK.\r\n> ";
                else
                    response = device == Device::HexRecordError || device == Device::BasicFastError ? "X" : ".";
            } else if (device != Device::Binary && data == "\r") {
                if (command == "LOAD") {
                    if (device == Device::WrongPrompt) {
                        response = "\r\n?FILE NAME (1-8 CHARS)\r\nBASIC> ";
                    } else {
                        promptComplete = false;
                        response = "Send iHEX (ESC=abort)...";
                        QTimer::singleShot(20, &uploader, [&] {
                            promptComplete = true;
                            uploader.receiveEmulator("\r\n");
                        });
                    }
                } else if (command == "DIR") {
                    response = "# NAME     SIZE LOAD  TYPE\r\n0 PROGRAM  0001 @3000 [RUN]\r\n";
                    if (!savedName.isEmpty() && device != Device::BasicMissing)
                        response += "1 " + savedName.leftJustified(8, ' ') + " " + savedSize +
                                    " @" + savedAddress + " [" + savedType + "]\r\n";
                    response += "> ";
                } else if (command.startsWith("SAVE ")) {
                    if (device == Device::BasicFull) {
                        response = "?RAMDisk full or bad args.\r\n> ";
                    } else {
                        const auto parts = command.split(' ');
                        savedName = parts[1]; savedAddress = parts[2]; savedSize = parts[3];
                        savedType = parts.size() > 4 ? "DAT" : "RUN";
                        response = "Saved.\r\n> ";
                    }
                }
                command.clear();
            } else if (device != Device::Binary) {
                require(!echoPending, "next shell character sent before echo");
                echoPending = true;
                echo = true;
                command += data;
                response = data;
            }
            if (!response.isEmpty())
                QTimer::singleShot(echo ? 2 : 0, &uploader, [&, response, echo] {
                    if (echo) echoPending = false;
                    uploader.receiveEmulator(response);
                });
        });
        const auto bad = fixture(directory, "bad.hex", ":013000006000\n:00000001FF\n");
        require(!uploader.startUpload(bad) && sent.isEmpty(), "reject corrupt HEX before transmission");
        const auto hex = fixture(directory, "program.hex", ":01300000606F\n:00000001FF\n");
        require(uploader.startUpload(hex), "start HEX");
        uploader.sendTerminal("must not interleave");
        require(waitFor([&] { return done; }) && success, "HEX upload and auto-run");
        require(!sentBeforePrompt, "wait for complete LOAD prompt before HEX");
        require(sent.contains("SAVE PROGRAM1 3000 0001\r")
                && sent.endsWith("RUN PROGRAM1\r") && !sent.contains("must not interleave"),
                "HEX upload protocol and collision-safe name");
        done = false; sent.clear(); device = Device::HexError;
        require(uploader.startUpload(hex), "start HEX for error response");
        require(waitFor([&] { return done; }) && !success && result.contains("checksum")
                && !sent.contains("DIR\r"), "reject target checksum failure without SAVE/RUN");
        done = false; sent.clear(); device = Device::HexRecordError;
        require(uploader.startUpload(hex), "start HEX for record error response");
        require(waitFor([&] { return done; }) && !success && result.contains("record error")
                && !sent.contains(":00000001FF") && !sent.contains("SAVE "),
                "target record error aborts HEX before EOF and SAVE");
        done = false; sent.clear(); device = Device::Hex;
        savedName.clear();
        const auto ioHex = fixture(directory, "io.hex",
                                   ":01C00000112E\n:01300000606F\n:00000001FF\n");
        QTimer::singleShot(0, [] {
            if (auto* dialog = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                dialog->button(QMessageBox::No)->click();
        });
        require(!uploader.startUpload(ioHex) && sent.isEmpty(), "declining I/O write sends nothing");
        QTimer::singleShot(0, [] {
            if (auto* dialog = qobject_cast<QMessageBox*>(QApplication::activeModalWidget()))
                dialog->button(QMessageBox::Yes)->click();
        });
        require(uploader.startUpload(ioHex), "accept I/O write");
        require(waitFor([&] { return done; }) && success, "I/O HEX upload");
        require(sent.indexOf(":01C00000112E") < sent.indexOf(":01300000606F")
                && sent.contains(":01C00000112E") && !sent.contains("SAVE "),
                "preserve I/O record order without auto-save");
        done = false; sent.clear(); device = Device::BasicFast;
        const auto invalidBasic = fixture(directory, "bad.bas", "10\n");
        require(!uploader.startUpload(invalidBasic) && sent.isEmpty(), "reject BASIC line without command");
        const auto basic = fixture(directory, "demo.bas", "20 END\r\n10 print 1\r\n10 print 2\r\n");
        require(uploader.startUpload(basic), "start fast BASIC");
        require(waitFor([&] { return done; }) && success, "fast BASIC saved");
        require(sent.startsWith("LOAD\r") && sent.contains("SAVE DEMO 2000 0012 DATA\r")
                && !sent.contains("RUN ") && result.contains("LOAD DEMO"), "fast BASIC shell protocol");
        const auto basicStart = sentRecords.indexOf(":10200000");
        require(basicStart >= 0, "BASIC records present");
        const auto encoded = sentRecords.mid(basicStart);
        const auto image = p65::parseIntelHex(std::string_view(encoded.constData(), encoded.size()), 0x10000);
        QByteArray decoded;
        for (const auto& segment : image.segments)
            for (const auto byte : segment.bytes) decoded.append(static_cast<char>(byte));
        QByteArray expected;
        expected.append('\x0a'); expected.append('\0'); expected.append("PRINT 2"); expected.append('\0');
        expected.append('\x14'); expected.append('\0'); expected.append("END"); expected.append('\0');
        expected.append('\0'); expected.append('\0');
        require(!image.segments.empty() && image.segments.front().address == 0x2000 && decoded == expected,
                "BASIC sorted, uppercased, duplicates replaced, and encoded");
        done = false; sent.clear(); device = Device::BasicFastError;
        require(uploader.startUpload(basic), "start fast BASIC error");
        require(waitFor([&] { return done; }) && !success && !sent.contains("SAVE "), "record error aborts BASIC upload");
        done = false; sent.clear(); device = Device::BasicFull;
        require(uploader.startUpload(basic), "start BASIC with full RAMDisk");
        require(waitFor([&] { return done; }) && !success && result.contains("RAMDisk is full"),
                "RAMDisk save failure is reported");
        done = false; sent.clear(); device = Device::BasicMissing; savedName.clear();
        require(uploader.startUpload(basic), "start BASIC with missing directory entry");
        require(waitFor([&] { return done; }) && !success && result.contains("not verified"),
                "SAVE response alone does not confirm file");
        done = false; sent.clear(); device = Device::WrongPrompt;
        require(uploader.startUpload(basic), "start BASIC from BASIC prompt");
        require(waitFor([&] { return done; }) && !success && result.contains("BYE"),
                "wrong prompt reports how to return to shell");
        QByteArray oversized;
        for (int i = 1; i <= 160; ++i)
            oversized += QByteArray::number(i) + " REM " + QByteArray(60, 'A') + "\n";
        const auto largeBasic = fixture(directory, "large.bas", oversized);
        done = false; sent.clear();
        require(!uploader.startUpload(largeBasic) && sent.isEmpty(), "reject BASIC larger than RAMDisk");
        auto* basicMode = uploader.findChild<QComboBox*>("basicUploadMode");
        require(basicMode, "BASIC mode control");
        basicMode->setCurrentIndex(1);
        done = false; sent.clear(); device = Device::Basic;
        require(uploader.startUpload(basic), "start BASIC");
        require(waitFor([&] { return done; }) && success, "BASIC upload");
        require(result.contains("RAM only") && result.contains("SAVE"), "text mode explains that it does not save");
        require(sent == "\r20 END\r10 print 1\r10 print 2\r", "BASIC acknowledged byte-by-byte");
        done = false; sent.clear(); device = Device::Binary;
        const auto bin = fixture(directory, "test.bin", QByteArray(8192, '\x5a'));
        require(uploader.startUpload(bin), "start binary");
        require(waitFor([&] { return done; }) && success, "binary upload");
        require(sent.size() == 8193 && sent.front() == 'w' && sent.mid(1) == QByteArray(8192, '\x5a'),
                "binary upload exact bytes");
        require(result.contains("not confirmed"), "binary is not falsely acknowledged");
        done = false; sent.clear();
        require(uploader.startUpload(bin), "start binary before input failure");
        uploader.emulatorInputFailed("input queue full");
        require(done && !success && result.contains("input queue full"), "emulator input failure aborts upload");
        QTcpServer server;
        require(server.listen(QHostAddress::LocalHost, 0), "listen for TCP test");
        auto* mode = uploader.findChild<QComboBox*>("uploadTarget");
        auto* host = uploader.findChild<QLineEdit*>("uploadHost");
        auto* port = uploader.findChild<QLineEdit*>("uploadTcpPort");
        auto* connectButton = uploader.findChild<QPushButton*>("uploadConnect");
        require(mode && host && port && connectButton, "TCP controls");
        mode->setCurrentIndex(2);
        host->setText("127.0.0.1");
        port->setText(QString::number(server.serverPort()));
        connectButton->click();
        require(waitFor([&] { return server.hasPendingConnections(); }), "TCP connection");
        auto* peer = server.nextPendingConnection();
        require(peer, "TCP peer");
        QByteArray received;
        QObject::connect(&uploader, &Uploader::output, &app, [&](const QByteArray& bytes) { received += bytes; });
        uploader.sendTerminal("hello\r");
        require(waitFor([&] { return peer->bytesAvailable() >= 6; }), "TCP transmit");
        require(peer->readAll() == "hello\r", "TCP bytes");
        peer->write("remote");
        require(waitFor([&] { return received.contains("remote"); }), "TCP receive");
        QByteArray tcpInput, transcript, tcpCommand, tcpSavedName, tcpSavedAddress, tcpSavedSize;
        bool receivingHex = false;
        QObject::connect(peer, &QTcpSocket::readyRead, &app, [&] {
            tcpInput += peer->readAll();
            for (;;) {
                QByteArray line;
                if (receivingHex) {
                    if (tcpInput.size() < 3) break;
                    bool ok = false;
                    const auto count = tcpInput.mid(1, 2).toUInt(&ok, 16);
                    require(ok && tcpInput.startsWith(':'), "valid TCP HEX record");
                    const auto length = static_cast<qsizetype>(11 + 2 * count);
                    if (tcpInput.size() < length) break;
                    line = tcpInput.left(length);
                    tcpInput.remove(0, length);
                } else {
                    if (tcpInput.isEmpty()) break;
                    const char ch = tcpInput.front();
                    tcpInput.remove(0, 1);
                    if (ch != '\r') {
                        tcpCommand.append(ch);
                        peer->write(QByteArray(1, ch));
                        continue;
                    }
                    line = tcpCommand;
                    tcpCommand.clear();
                }
                transcript += line + '\n';
                if (!receivingHex && line == "LOAD") {
                    receivingHex = true;
                    peer->write("Send iHEX for internal RAM $0000-$7FFF (ESC=abort)...\r\n");
                } else if (receivingHex && line == ":00000001FF") {
                    receivingHex = false;
                    peer->write("\r\niHEX OK.\r\n> ");
                } else if (receivingHex && line.startsWith(':')) {
                    peer->write(".");
                } else if (line == "DIR") {
                    QByteArray directory = "# NAME     SIZE LOAD  TYPE\r\n";
                    if (!tcpSavedName.isEmpty())
                        directory += "0 " + tcpSavedName.leftJustified(8, ' ') + " " +
                                     tcpSavedSize + " @" + tcpSavedAddress + " [DAT]\r\n";
                    peer->write(directory + "> ");
                } else if (line.startsWith("SAVE ")) {
                    const auto parts = line.split(' ');
                    tcpSavedName = parts[1]; tcpSavedAddress = parts[2]; tcpSavedSize = parts[3];
                    peer->write("Saved.\r\n> ");
                }
            }
        });
        basicMode->setCurrentIndex(0);
        autoRun->setChecked(false);
        done = false;
        require(uploader.startUpload(hex), "start HEX over TCP");
        require(waitFor([&] { return done; }) && success, "HEX upload over TCP");
        require(transcript.contains(":01300000606F") && !transcript.contains("SAVE "),
                "TCP HEX sent and no automatic save");
        done = false;
        transcript.clear();
        require(uploader.startUpload(basic), "start BASIC over TCP");
        require(waitFor([&] { return done; }) && success, "BASIC upload over TCP");
        require(transcript.contains("SAVE DEMO 2000 0012 DATA"),
                "TCP BASIC saved to RAMDisk");
        done = false;
        require(uploader.startUpload(hex), "start upload before TCP disconnect");
        peer->disconnectFromHost();
        require(waitFor([&] { return done && connectButton->text() == "Connect"; })
                && !success, "TCP disconnect aborts upload");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

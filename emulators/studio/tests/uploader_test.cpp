#include "uploader.hpp"
#include "p65/intel_hex.hpp"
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
QByteArray fileFrame(unsigned seq, const QByteArray& data) {
    QByteArray packet(133, '\x1a');
    packet[0] = 1; packet[1] = static_cast<char>(seq); packet[2] = static_cast<char>(seq ^ 255);
    packet.replace(3, data.size(), data);
    unsigned crc = 0;
    for (int i = 3; i < 131; ++i) {
        crc ^= static_cast<unsigned char>(packet[i]) << 8;
        for (int bit = 0; bit < 8; ++bit)
            crc = ((crc << 1) ^ ((crc & 0x8000) ? 0x1021 : 0)) & 0xffff;
    }
    packet[131] = static_cast<char>(crc >> 8); packet[132] = static_cast<char>(crc);
    return packet;
}
QString fixture(QTemporaryDir& directory, const char* name, const QByteArray& contents) {
    const auto path = directory.filePath(name);
    QFile file(path);
    require(file.open(QIODevice::WriteOnly), "open fixture");
    require(file.write(contents) == contents.size(), "write fixture");
    return path;
}
}

int main(int argc, char** argv) {
    QApplication app(argc, argv);
    try {
        QTemporaryDir directory;
        require(directory.isValid(), "temporary directory");
        Uploader uploader;
        auto* autoRun = uploader.findChild<QCheckBox*>("uploadAutoRun");
        auto* cancel = uploader.findChild<QPushButton*>("uploadCancel");
        require(autoRun && cancel, "upload controls");
        bool done = false, success = false;
        QString result;
        QObject::connect(&uploader, &Uploader::uploadFinished, &app, [&](bool ok, const QString& text) {
            done = true; success = ok; result = text;
        });
        QByteArray sent;
        enum class Device { Hex, HexError, Basic, BasicFast, BasicFastError, BasicFull, Binary, P65,
                            P65Refused, FileUpload, FileDownload, FileBadLength, FileRejected } device = Device::Hex;
        bool basicStarted = false;
        int frames = 0;
        bool holdP65 = false;
        QByteArray firstFrame;
        QByteArray raw(129, '\x1a');
        raw[0] = '\0'; raw[1] = '\x18'; raw[2] = '\x04'; raw[128] = '\0';
        int downloadAcks = 0;
        QObject::connect(&uploader, &Uploader::emulatorInput, &app, [&](const QByteArray& data) {
            sent.append(data);
            QByteArray response;
            if (device == Device::Hex || device == Device::HexError) {
                if (data == "LOAD\r") response = "Send iHEX (ESC=abort)...";
                else if (data.contains(":00000001FF"))
                    response = device == Device::Hex ? "iHEX OK.\r\n> " : "?iHEX chksum.\r\n> ";
                else if (data == "DIR\r") response = "# NAME     SIZE LOAD  TYPE\r\n0 PROGRAM  0001 3000 [RUN]\r\n> ";
                else if (data == "SAVE PROGRAM1 3000 0001\r") response = "Saved.\r\n> ";
                else if (data == "GO 1800\r") response = "Starting RAM.\r\n";
                else if (data.startsWith(':')) response = ".";
            } else if (device == Device::BasicFast || device == Device::BasicFastError || device == Device::BasicFull) {
                if (data == "LOAD\r") response = "Send iHEX for internal RAM $0000-$7FFF (ESC=abort)...\r\n";
                else if (data.startsWith(":00000001FF")) response = "\r\niHEX OK.\r\n> ";
                else if (data.startsWith(':')) response = device == Device::BasicFastError ? "X" : ".";
                else if (data == "DIR\r") response = "# NAME     SIZE LOAD  TYPE\r\n0 PROGRAM  0001 3000 [RUN]\r\n> ";
                else if (data.startsWith("SAVE ")) response = device == Device::BasicFull
                    ? "?RAMDisk full or bad args.\r\n> " : "Saved.\r\n> ";
            } else if (device == Device::P65) {
                if (data == "XLOAD SERIAL\r") response = "XLOAD SERIAL\r\nC";
                else if (data == QByteArray(1, '\x04')) response = "\x06" "EXRAM OK\r\n> ";
                else if (data.size() == 133) {
                    if (++frames == 1) firstFrame = data;
                    if (!holdP65) response = frames == 1 ? "\x15" : "\x06";
                }
            } else if (device == Device::P65Refused) {
                if (data == "XLOAD SERIAL\r") response = "XLOAD SERIAL\r\nC";
                else if (data == QByteArray(1, '\x04')) response = "\x06" "?MISSING IFACE\r\n> ";
                else if (data.size() == 133) response = "\x06";
            } else if (device == Device::FileUpload) {
                if (data == "RECV \"SD:/RAW.BIN\" 00000081\r" || data == "RECV \"SD:/RAW.BIN\" 00000081 /Y\r") response = data + "\nFILE RECV 00000081\r\nC";
                else if (data == QByteArray(1, '\x04')) response = "\x06" "FILE RECEIVED\r\n> ";
                else if (data.size() == 133) response = ++frames == 1 ? "\x15" : "\x06";
            } else if (device == Device::FileRejected) {
                if (data.startsWith("RECV")) response = data + "\n?VFS 06\r\n> ";
            } else if (device == Device::FileDownload || device == Device::FileBadLength) {
                if (data == "SEND \"SD:/RAW.BIN\"\r") response = data + "\nFILE SEND\r\n";
                else if (data == "C") {
                    response = fileFrame(1, raw.left(128));
                    response[132] = static_cast<char>(response[132] ^ 1);
                } else if (data == QByteArray(1, '\x15')) response = fileFrame(1, raw.left(128));
                else if (data == QByteArray(1, '\x06')) {
                    switch (++downloadAcks) {
                    case 1: response = fileFrame(1, raw.left(128)); break; // duplicate
                    case 2: response = fileFrame(2, raw.mid(128)); break;
                    case 3: response = QByteArray(1, '\x04'); break;
                    case 4: response = device == Device::FileDownload
                        ? "FILE SENT 00000081 AB8C\r\n> " : "FILE SENT 00000001 76B4\r\n> "; break;
                    }
                }
            } else if (device == Device::Basic) {
                if (data == "\r") {
                    response = "\r\nBASIC> ";
                    basicStarted = true;
                } else if (basicStarted) response = data.toUpper();
            }
            if (response.size() == 133 && (device == Device::FileDownload || device == Device::FileBadLength)) {
                QTimer::singleShot(0, &uploader, [&, response] {
                    uploader.receiveEmulator(response.left(7));
                    uploader.receiveEmulator(response.mid(7));
                });
            } else if (!response.isEmpty())
                QTimer::singleShot(0, &uploader, [&, response] { uploader.receiveEmulator(response); });
        });
        const auto bad = fixture(directory, "bad.hex", ":013000006000\n:00000001FF\n");
        require(!uploader.startUpload(bad) && sent.isEmpty(), "reject corrupt HEX before transmission");
        const auto p65 = QByteArray::fromHex(
            "50363543024000014100000000408002321cc3d00000000048454c4c4f000000"
            "000000000000000000000000000000000000000000000000010100000000000060");
        device = Device::P65;
        const auto p65Path = fixture(directory, "hello.p65", p65);
        require(uploader.startUpload(p65Path), "start P65");
        require(waitFor([&] { return done; }) && success && frames == 2, "P65 NAK retry and result");
        const qsizetype prefix = QByteArray("XLOAD SERIAL\r").size();
        require(firstFrame.left(3) == QByteArray::fromHex("0101fe") &&
                firstFrame.mid(3, p65.size()) == p65 && firstFrame[130] == '\x1a'
                && firstFrame.right(2) == QByteArray::fromHex("8164")
                && sent.mid(prefix + 133, 133) == firstFrame && sent.endsWith('\x04'),
                "P65 binary frame, CRC16, padding, identical retransmission and EOT");
        done = false; sent.clear(); frames = 0; holdP65 = true;
        require(uploader.startUpload(p65Path) && waitFor([&] { return frames != 0; }), "start cancellable P65");
        cancel->click();
        require(done && !success && result.contains("cancelled") && sent.endsWith("\x18\x18"),
                "P65 cancellation sends two CAN bytes");
        done = false; sent.clear(); frames = 0; holdP65 = false; device = Device::P65;
        const auto extension = QByteArray::fromHex(
            "503635430240000141000000004080027d59549a0000000048454c4c4f000000"
            "000000000000000000000000000000000000000000000000040100000000000060");
        require(uploader.startUpload(fixture(directory, "ext.p65", extension))
                && waitFor([&] { return done; }) && success && result.contains("BASIC"),
                "BASIC_EXT P65 upload");
        done = false; sent.clear(); holdP65 = false; device = Device::P65Refused;
        require(uploader.startUpload(p65Path), "start refused P65");
        require(waitFor([&] { return done; }) && !success && result.contains("?MISSING IFACE"),
                "P65 load error after the transfer is reported");
        done = false; sent.clear(); frames = 0; device = Device::FileUpload;
        const auto rawPath = fixture(directory, "raw.bin", raw);
        require(uploader.startFileUpload(rawPath, "SD:/RAW.BIN") &&
                waitFor([&] { return done; }) && success && frames == 3, "file upload retry and result");
        const auto filePrefix = QByteArray("RECV \"SD:/RAW.BIN\" 00000081\r").size();
        require(sent.mid(filePrefix, 133) == fileFrame(1, raw.left(128)) &&
                sent.mid(filePrefix+133, 133) == sent.mid(filePrefix, 133) &&
                sent.mid(filePrefix+266, 133) == fileFrame(2, raw.mid(128)) &&
                sent.endsWith('\x04'), "file upload preserves exact binary and sequence");
        done = false; sent.clear(); frames = 0;
        require(uploader.startFileUpload(rawPath, "SD:/RAW.BIN", true) &&
                waitFor([&] { return done; }) && success && frames == 3 &&
                sent.startsWith("RECV \"SD:/RAW.BIN\" 00000081 /Y\r"), "explicit overwrite upload");
        done = false; sent.clear(); device = Device::FileRejected;
        require(uploader.startFileUpload(rawPath, "SD:/RAW.BIN") &&
                waitFor([&] { return done; }) && !success && result.contains("?VFS 06"), "existing target refused");
        done = false; sent.clear(); downloadAcks = 0; device = Device::FileDownload;
        const auto retrieved = directory.filePath("retrieved.bin");
        require(uploader.startFileDownload("SD:/RAW.BIN", retrieved) &&
                waitFor([&] { return done; }) && success && downloadAcks == 4, "download retry and duplicate");
        QFile downloaded(retrieved);
        require(downloaded.open(QIODevice::ReadOnly) && downloaded.readAll() == raw, "download exact length and bytes");
        downloaded.close();
        done = false; sent.clear(); downloadAcks = 0; device = Device::FileBadLength;
        require(uploader.startFileDownload("SD:/RAW.BIN", retrieved) &&
                waitFor([&] { return done; }) && !success, "reject impossible final length");
        require(downloaded.open(QIODevice::ReadOnly) && downloaded.readAll() == raw, "failed download preserves old file");
        downloaded.close();
        done = false; sent.clear(); device = Device::Hex;
        const auto hex = fixture(directory, "program.hex", ":01300000606F\n:00000001FF\n");
        require(uploader.startUpload(hex), "start HEX");
        uploader.sendTerminal("must not interleave");
        require(waitFor([&] { return done; }) && success, "HEX upload and auto-run");
        require(sent.contains("SAVE PROGRAM1 3000 0001\r")
                && sent.endsWith("RUN PROGRAM1\r") && !sent.contains("must not interleave"),
                "HEX upload protocol and collision-safe name");
        done = false; sent.clear(); device = Device::HexError;
        require(uploader.startUpload(hex), "start HEX for error response");
        require(waitFor([&] { return done; }) && !success && result.contains("checksum")
                && !sent.contains("DIR\r"), "reject target checksum failure without SAVE/RUN");
        done = false; sent.clear(); device = Device::Hex;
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
        const auto hexStart = sent.indexOf(':');
        const auto hexEnd = sent.indexOf("DIR\r", hexStart);
        const auto encoded = sent.mid(hexStart, hexEnd - hexStart);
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
        require(waitFor([&] { return done; }) && !success && result.contains("did not confirm SAVE"),
                "RAMDisk save failure is reported");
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
        require(sent == "\r20 END\r10 print 1\r10 print 2\r", "BASIC acknowledged byte-by-byte");
        done = false; sent.clear(); device = Device::Binary;
        const auto bin = fixture(directory, "test.bin", QByteArray(8192, '\x5a'));
        require(uploader.startUpload(bin), "start binary");
        require(waitFor([&] { return done; }) && success, "binary upload");
        require(sent.size() == 8193 && sent.front() == 'w' && sent.mid(1) == QByteArray(8192, '\x5a'),
                "binary upload exact bytes");
        require(result.contains("not confirmed"), "binary is not falsely acknowledged");
        done = false; sent.clear(); device = Device::Hex;
        const auto largeBin = fixture(directory, "shmup.bin", QByteArray(8193, '\x5A'));
        require(uploader.startUpload(largeBin), "start large flat binary");
        require(waitFor([&] { return done; }) && success, "large binary uploaded through Intel HEX");
        require(sent.startsWith("LOAD\r:10180000") && !sent.contains("DIR\r") && !sent.contains("SAVE ")
                && sent.endsWith("GO 1800\r"), "large binary starts in RAM without a disk copy");
        const auto game = fixture(directory, "game.hex", sent.mid(5, sent.indexOf("GO ") - 5));
        done = false; sent.clear();
        require(uploader.startUpload(game) && waitFor([&] { return done; }) && success
                && sent.endsWith("GO 1800\r"), "large HEX uses the same direct start");
        done = false; sent.clear();
        const auto tooBig = fixture(directory, "overflow.bin", QByteArray(0x4601, 'A'));
        require(!uploader.startUpload(tooBig) && sent.isEmpty(), "protect the OS stack from oversized BIN");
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
        peer->disconnectFromHost();
        require(waitFor([&] { return connectButton->text() == "Connect"; }), "TCP disconnect");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

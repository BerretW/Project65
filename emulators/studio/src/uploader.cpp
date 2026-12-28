#include "uploader.hpp"
#include "p65/intel_hex.hpp"
#include "p65/p65_image.hpp"

#include <QComboBox>
#include <QCheckBox>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QInputDialog>
#include <QSaveFile>
#include <QHBoxLayout>
#include <QLabel>
#include <QLineEdit>
#include <QMessageBox>
#include <QMap>
#include <QProgressBar>
#include <QPushButton>
#include <QRegularExpression>
#include <QSerialPort>
#include <QSerialPortInfo>
#include <QSet>
#include <QTcpSocket>
#include <QTimer>
#include <QVBoxLayout>
#include <algorithm>
#include <stdexcept>
#include <string_view>

namespace {
constexpr int ramDiskCapacity = 0x1ef0;
constexpr int gameBase = 0x1800;
constexpr int gameEnd = 0x5e00;
constexpr qsizetype fileLimit = 64 * 1024 * 1024;
std::uint16_t bytesCrc(const QByteArray& data) {
    std::uint16_t crc = 0;
    for (char byte : data) {
        crc ^= static_cast<std::uint16_t>(static_cast<unsigned char>(byte) << 8);
        for (int bit = 0; bit < 8; ++bit)
            crc = static_cast<std::uint16_t>((crc << 1) ^ ((crc & 0x8000) ? 0x1021 : 0));
    }
    return crc;
}
std::uint16_t frameCrc(const QByteArray& frame) { return bytesCrc(frame.mid(3, 128)); }
QByteArray quotedPath(const QString& path) {
    const auto name = path.toUpper().toLatin1();
    if (path.isEmpty() || !name.contains(':') || QString::fromLatin1(name) != path.toUpper()
        || std::any_of(name.begin(), name.end(), [](char c) { return c < 32 || c > 126 || c == '"'; }))
        return {};
    return '"' + name + '"';
}
}

Uploader::Uploader(QWidget* parent) : QWidget(parent),
    mode_(new QComboBox), basicMode_(new QComboBox), ports_(new QComboBox), baud_(new QComboBox), host_(new QLineEdit("127.0.0.1")),
    port_(new QLineEdit("6551")), connect_(new QPushButton("Connect")),
    upload_(new QPushButton("Upload program...")), cancel_(new QPushButton("Cancel upload")),
    fileUpload_(new QPushButton("Upload file...")), fileDownload_(new QPushButton("Download file...")),
    autoRun_(new QCheckBox("Run after LOAD (RAMDisk up to 7920 bytes, GO for larger games)")),
    overwriteFile_(new QCheckBox("Overwrite target file (/Y)")),
    status_(new QLabel),
    progress_(new QProgressBar), serial_(new QSerialPort(this)),
    tcp_(new QTcpSocket(this)), timer_(new QTimer(this)), pump_(new QTimer(this)) {
    auto* layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    auto* row = new QHBoxLayout;
    mode_->addItems({"Internal emulator", "Serial hardware", "TCP"});
    mode_->setObjectName("uploadTarget");
    ports_->setObjectName("uploadPort");
    baud_->setObjectName("uploadBaud");
    for (const int rate : {19200, 9600, 4800, 2400})
        baud_->addItem(QString::number(rate), rate);
    auto* refresh = new QPushButton("Refresh");
    host_->setPlaceholderText("TCP host");
    host_->setObjectName("uploadHost");
    port_->setPlaceholderText("Port");
    port_->setObjectName("uploadTcpPort");
    connect_->setObjectName("uploadConnect");
    port_->setMaximumWidth(70);
    for (auto* widget : std::initializer_list<QWidget*>{mode_, ports_, baud_, refresh, host_, port_, connect_})
        row->addWidget(widget);
    layout->addLayout(row);
    auto* commands = new QHBoxLayout;
    auto* start = new QPushButton("Start $6000");
    auto* runP65 = new QPushButton("Run P65 (XRUN)");
    auto* monitor = new QPushButton("WozMon");
    auto* reset = new QPushButton("Restart ^R");
    for (auto* button : {upload_, cancel_, start, runP65, monitor, reset}) commands->addWidget(button);
    cancel_->setEnabled(false);
    cancel_->setObjectName("uploadCancel");
    layout->addLayout(commands);
    auto* storage = new QHBoxLayout;
    fileUpload_->setObjectName("uploadFile");
    fileDownload_->setObjectName("downloadFile");
    storage->addWidget(fileUpload_);
    storage->addWidget(fileDownload_);
    overwriteFile_->setObjectName("overwriteFile");
    storage->addWidget(overwriteFile_);
    layout->addLayout(storage);
    basicMode_->addItems({"BASIC: convert to RAMDisk from shell", "BASIC: enter text at BASIC prompt"});
    basicMode_->setObjectName("basicUploadMode");
    layout->addWidget(basicMode_);
    autoRun_->setChecked(true);
    autoRun_->setObjectName("uploadAutoRun");
    layout->addWidget(autoRun_);
    progress_->setRange(0, 100);
    progress_->setValue(0);
    layout->addWidget(progress_);
    layout->addWidget(status_);
    timer_->setSingleShot(true);
    pump_->setSingleShot(true);
    connect(timer_, &QTimer::timeout, this, [this] {
        if (stage_ == Stage::P65Reply && ++p65Retries_ < 10) {
            sendP65Block();
            return;
        }
        if (fileUploadMode_ || stage_ == Stage::FileRead || stage_ == Stage::FileResult)
            abortFile("File transfer timed out; check the target firmware and prompt.");
        else finish(false, "Upload timed out; check the target firmware and prompt.");
    });
    connect(pump_, &QTimer::timeout, this, &Uploader::process);
    connect(refresh, &QPushButton::clicked, this, &Uploader::refreshPorts);
    connect(mode_, &QComboBox::currentIndexChanged, this, &Uploader::changeMode);
    connect(connect_, &QPushButton::clicked, this, &Uploader::toggleConnection);
    connect(upload_, &QPushButton::clicked, this, [this] {
        const auto path = QFileDialog::getOpenFileName(this, "Upload program", {}, "Project65 programs (*.p65 *.bin *.hex *.ihex *.bas)");
        if (!path.isEmpty()) startUpload(path);
    });
    connect(fileUpload_, &QPushButton::clicked, this, [this] {
        const auto path = QFileDialog::getOpenFileName(this, "Upload file to storage");
        if (path.isEmpty()) return;
        bool ok = false;
        const auto target = QInputDialog::getText(this, "Target file", "VFS path:",
            QLineEdit::Normal, "SD:/" + QFileInfo(path).fileName().toUpper(), &ok);
        if (ok) startFileUpload(path, target, overwriteFile_->isChecked());
    });
    connect(fileDownload_, &QPushButton::clicked, this, [this] {
        bool ok = false;
        const auto source = QInputDialog::getText(this, "Download file", "VFS path:",
            QLineEdit::Normal, "SD:/", &ok);
        if (!ok) return;
        const auto path = QFileDialog::getSaveFileName(this, "Save downloaded file", source.section('/', -1));
        if (!path.isEmpty()) startFileDownload(source, path);
    });
    connect(cancel_, &QPushButton::clicked, this, [this] {
        if (fileUploadMode_ || stage_ == Stage::FileRead || stage_ == Stage::FileResult) {
            abortFile("File transfer cancelled.");
            return;
        }
        if (stage_ == Stage::P65Reply) {
            if (send(QByteArray(2, '\x18'))) finish(false, "P65 upload cancelled.");
            return;
        }
        finish(false, "Upload cancelled. The target may need a reset; already queued bytes may still arrive.");
    });
    connect(start, &QPushButton::clicked, this, [this] { sendTerminal("s"); });
    connect(runP65, &QPushButton::clicked, this, [this] { sendTerminal("XRUN\r"); });
    connect(monitor, &QPushButton::clicked, this, [this] { sendTerminal("m"); });
    connect(reset, &QPushButton::clicked, this, [this] { sendTerminal(QByteArray(1, '\x12')); });
    connect(serial_, &QSerialPort::readyRead, this, [this] { receive(serial_->readAll()); });
    connect(tcp_, &QTcpSocket::readyRead, this, [this] { receive(tcp_->readAll()); });
    connect(tcp_, &QTcpSocket::connected, this, [this] { status_->setText("TCP connected"); connect_->setText("Disconnect"); });
    connect(tcp_, &QTcpSocket::disconnected, this, [this] {
        connect_->setText("Connect");
        status_->setText("TCP disconnected");
        if (stage_ != Stage::Idle) finish(false, "TCP disconnected during upload.");
    });
    connect(serial_, &QSerialPort::errorOccurred, this, [this](QSerialPort::SerialPortError error) {
        if (error == QSerialPort::NoError) return;
        const auto text = serial_->errorString();
        if (error == QSerialPort::ResourceError) {
            serial_->close();
            baud_->setEnabled(true);
            connect_->setText("Connect");
        }
        if (stage_ != Stage::Idle) finish(false, "Serial error: " + text);
        else emit message("Serial error: " + text);
    });
    connect(tcp_, &QTcpSocket::errorOccurred, this, [this](QAbstractSocket::SocketError) {
        const auto text = tcp_->errorString();
        if (stage_ != Stage::Idle) finish(false, "TCP error: " + text);
        else emit message("TCP error: " + text);
    });
    refreshPorts();
    changeMode();
}

bool Uploader::isEmulator() const { return mode_->currentIndex() == 0; }
bool Uploader::connected() const {
    return isEmulator() || (mode_->currentIndex() == 1 ? serial_->isOpen()
        : tcp_->state() == QAbstractSocket::ConnectedState);
}
void Uploader::refreshPorts() {
    const auto selected = ports_->currentData().toString();
    ports_->clear();
    for (const auto& port : QSerialPortInfo::availablePorts())
        ports_->addItem(port.portName() + (port.description().isEmpty() ? "" : " — " + port.description()), port.portName());
    const auto index = ports_->findData(selected);
    if (index >= 0) ports_->setCurrentIndex(index);
}
void Uploader::changeMode() {
    if (stage_ != Stage::Idle) finish(false, "Target changed; upload aborted.");
    serial_->close();
    tcp_->abort();
    connect_->setText("Connect");
    const bool serial = mode_->currentIndex() == 1;
    const bool tcp = mode_->currentIndex() == 2;
    ports_->setEnabled(serial);
    baud_->setEnabled(serial);
    host_->setEnabled(tcp);
    port_->setEnabled(tcp);
    connect_->setEnabled(serial || tcp);
    status_->setText(isEmulator() ? "Internal emulator: load a ROM and run it before uploading." : "Disconnected");
}
void Uploader::toggleConnection() {
    if (stage_ != Stage::Idle) { emit message("Wait for the upload to finish."); return; }
    if (mode_->currentIndex() == 1) {
        if (serial_->isOpen()) { serial_->close(); baud_->setEnabled(true); connect_->setText("Connect"); status_->setText("Disconnected"); return; }
        if (ports_->currentIndex() < 0) { emit message("Select a serial port."); return; }
        serial_->setPortName(ports_->currentData().toString());
        const int rate = baud_->currentData().toInt();
        if (!serial_->setBaudRate(rate) || !serial_->setDataBits(QSerialPort::Data8)
            || !serial_->setParity(QSerialPort::NoParity) || !serial_->setStopBits(QSerialPort::OneStop)
            || !serial_->setFlowControl(QSerialPort::NoFlowControl)
            || !serial_->open(QIODevice::ReadWrite)) {
            emit message("Cannot open serial port: " + serial_->errorString()); return;
        }
        connect_->setText("Disconnect");
        baud_->setEnabled(false);
        status_->setText(QString("Serial connected — %1 baud, 8N1").arg(rate));
    } else if (mode_->currentIndex() == 2) {
        if (tcp_->state() != QAbstractSocket::UnconnectedState) { tcp_->abort(); return; }
        bool ok = false;
        const auto port = port_->text().toUInt(&ok);
        if (!ok || port == 0 || port > 65535 || host_->text().trimmed().isEmpty()) {
            emit message("Enter a TCP host and port between 1 and 65535."); return;
        }
        status_->setText("Connecting...");
        tcp_->connectToHost(host_->text().trimmed(), static_cast<quint16>(port));
    }
}
bool Uploader::send(const QByteArray& data) {
    if (!connected()) { finish(false, "Target is not connected."); return false; }
    if (isEmulator()) { emit emulatorInput(data); return true; }
    auto* device = mode_->currentIndex() == 1 ? static_cast<QIODevice*>(serial_) : static_cast<QIODevice*>(tcp_);
    if (device->write(data) != data.size()) { finish(false, "Unable to queue all bytes for transmission."); return false; }
    return true;
}
void Uploader::sendTerminal(const QByteArray& data) {
    if (stage_ != Stage::Idle) { emit message("Terminal input is disabled during upload."); return; }
    if (!connected()) { emit message("Connect to the selected target first."); return; }
    send(data);
}
void Uploader::receiveEmulator(const QByteArray& data) {
    if (isEmulator()) receive(data);
}
void Uploader::emulatorInputFailed(const QString& error) {
    if (isEmulator() && stage_ != Stage::Idle) finish(false, "Emulator input failed: " + error);
}
void Uploader::receive(const QByteArray& data) {
    // Never pass binary download packets to the text terminal.
    if (stage_ != Stage::FileRead && stage_ != Stage::FileResult) emit output(data);
    if (stage_ == Stage::Idle) return;
    pending_.append(data);
    if (pending_.size() > 65536) { finish(false, "Target response exceeded 65536 bytes."); return; }
    if (stage_ != Stage::BinDelay && stage_ != Stage::BinWrite && stage_ != Stage::HexWrite)
        process();
}
void Uploader::finish(bool success, const QString& text) {
    timer_->stop(); pump_->stop();
    stage_ = Stage::Idle;
    fileUploadMode_ = false;
    overwriteFile_->setChecked(false);
    overwriteFile_->setEnabled(true);
    fileUpload_->setEnabled(true);
    fileDownload_->setEnabled(true);
    mode_->setEnabled(true);
    basicMode_->setEnabled(true);
    autoRun_->setEnabled(true);
    upload_->setEnabled(true);
    cancel_->setEnabled(false);
    status_->setText(text);
    emit uploadFinished(success, text);
    emit message(text);
}
void Uploader::progress() {
    const auto total = payload_.size();
    progress_->setValue(total ? static_cast<int>(100 * offset_ / total) : 0);
}

void Uploader::lockTransfer() {
    mode_->setEnabled(false); basicMode_->setEnabled(false); autoRun_->setEnabled(false);
    upload_->setEnabled(false); fileUpload_->setEnabled(false); fileDownload_->setEnabled(false);
    overwriteFile_->setEnabled(false);
    cancel_->setEnabled(true); progress_->setRange(0, 100); progress_->setValue(0);
    timer_->start(30000);
}
void Uploader::abortFile(const QString& text) {
    if (send(QByteArray(2, '\x18'))) finish(false, text);
}
bool Uploader::startFileUpload(const QString& path, const QString& target, bool overwrite) {
    if (stage_ != Stage::Idle || !connected()) { emit message("Connect to an idle target first."); return false; }
    const auto name = quotedPath(target);
    QFile file(path);
    if (name.isEmpty() || !file.open(QIODevice::ReadOnly) || file.size() > fileLimit) {
        emit message("Invalid VFS path, unreadable file or file exceeds 64 MiB."); return false;
    }
    const auto bytes = file.readAll();
    if (file.error() != QFileDevice::NoError || bytes.size() != file.size() || bytes.size() > fileLimit) {
        emit message("Could not read the entire file."); return false;
    }
    auto command = "RECV " + name + " " + QByteArray::number(static_cast<qulonglong>(bytes.size()), 16).rightJustified(8, '0').toUpper();
    if (overwrite) command += " /Y";
    if (command.size() > 63) { emit message("VFS command exceeds 63 characters."); return false; }
    pending_.clear(); payload_ = bytes; offset_ = 0; p65Retries_ = 0; p65Eot_ = false;
    fileUploadMode_ = true;
    p65Loaded_ = "File uploaded and closed successfully.";
    stage_ = Stage::P65Prompt;
    lockTransfer();
    return send(command + '\r');
}
bool Uploader::startFileDownload(const QString& source, const QString& path) {
    if (stage_ != Stage::Idle || !connected()) { emit message("Connect to an idle target first."); return false; }
    const auto name = quotedPath(source);
    if (name.isEmpty() || path.isEmpty() || name.size() + 5 > 63) {
        emit message("Invalid VFS path or command exceeds 63 characters."); return false;
    }
    pending_.clear(); payload_.clear(); offset_ = 0; p65Retries_ = 0;
    fileUploadMode_ = false; fileSequence_ = 1; fileSeen_ = false; downloadPath_ = path;
    stage_ = Stage::FilePrompt;
    lockTransfer();
    return send("SEND " + name + '\r');
}

bool Uploader::startUpload(const QString& path) {
    if (stage_ != Stage::Idle || !connected()) { emit message("Connect the selected target before uploading."); return false; }
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) { emit message("Cannot read program: " + file.errorString()); return false; }
    const auto bytes = file.read(1024 * 1024 + 1);
    if (file.error() != QFileDevice::NoError || bytes.size() > 1024 * 1024) {
        emit message("Cannot read program or file exceeds 1 MiB."); return false;
    }
    fileUploadMode_ = false;
    pending_.clear(); payload_.clear(); basicLines_.clear(); offset_ = basicLine_ = basicColumn_ = 0; basicUpload_ = false;
    programAddress_ = -1; programSize_ = 0; programName_.clear();
    fileStem_ = QFileInfo(path).completeBaseName().toUpper();
    const auto record = [this](std::uint16_t address, const std::uint8_t* data, std::size_t count) {
        QByteArray encoded;
        encoded.append(static_cast<char>(count));
        encoded.append(static_cast<char>(address >> 8));
        encoded.append(static_cast<char>(address));
        encoded.append('\0');
        for (std::size_t i = 0; i < count; ++i) encoded.append(static_cast<char>(data[i]));
        unsigned sum = 0;
        for (const char byte : encoded) sum += static_cast<unsigned char>(byte);
        encoded.append(static_cast<char>(0u - sum));
        payload_.append(':');
        payload_.append(encoded.toHex().toUpper());
        payload_.append("\r\n");
    };
    if (path.endsWith(".p65", Qt::CaseInsensitive)) {
        try {
            const auto image = p65::parseP65({reinterpret_cast<const std::uint8_t*>(bytes.constData()),
                                              static_cast<std::size_t>(bytes.size())});
            p65Loaded_ = image.moduleType == 4
                ? "BASIC extension loaded. It activates when BASIC starts."
                : "P65 validated and loaded. Use XRUN to start it.";
        } catch (const std::invalid_argument& error) {
            emit message(QString::fromUtf8(error.what()));
            return false;
        }
        payload_ = bytes;
        p65Retries_ = 0;
        p65Eot_ = false;
        stage_ = Stage::P65Prompt;
    } else if (path.endsWith(".bin", Qt::CaseInsensitive)) {
        if (bytes.size() == 8192) {
            payload_ = bytes;
            stage_ = Stage::BinDelay;
        } else if (bytes.size() > 0 && bytes.size() <= gameEnd - gameBase) {
            programAddress_ = gameBase;
            programSize_ = static_cast<int>(bytes.size());
            for (qsizetype pos = 0; pos < bytes.size(); pos += 16) {
                const auto count = std::min<qsizetype>(16, bytes.size() - pos);
                record(static_cast<std::uint16_t>(gameBase + pos),
                       reinterpret_cast<const std::uint8_t*>(bytes.constData() + pos),
                       static_cast<std::size_t>(count));
            }
            payload_.append(":00000001FF");
            stage_ = Stage::HexPrompt;
        } else {
            emit message("Game BIN must contain 1–17920 bytes linked at $1800. Exactly 8192 bytes selects the raw bootloader."); return false;
        }
    } else if (path.endsWith(".hex", Qt::CaseInsensitive) || path.endsWith(".ihex", Qt::CaseInsensitive)) {
        try {
            auto image = p65::parseIntelHex(
                std::string_view(bytes.constData(), static_cast<std::size_t>(bytes.size())), 0x10000);
            const auto touchesIoOrRom = std::any_of(image.segments.begin(), image.segments.end(), [](const auto& segment) {
                return static_cast<std::uint32_t>(segment.address) + segment.bytes.size() > 0xc000;
            });
            if (touchesIoOrRom && QMessageBox::question(this, "Upload outside RAM",
                    "This HEX writes to I/O or ROM ($C000–$FFFF). On hardware this can change device state "
                    "or persistent memory. Continue?") != QMessageBox::Yes) {
                emit message("Upload cancelled; the HEX writes outside RAM.");
                return false;
            }
            auto sortedSegments = image.segments;
            std::sort(sortedSegments.begin(), sortedSegments.end(), [](const auto& a, const auto& b) {
                return a.address < b.address;
            });
            int begin = sortedSegments.front().address;
            int end = begin;
            for (const auto& segment : sortedSegments) {
                if (segment.address != end) { end = -1; break; }
                end += static_cast<int>(segment.bytes.size());
            }
            if (autoRun_->isChecked() && end - begin > ramDiskCapacity
                && (begin < gameBase || end > gameEnd)) {
                emit message("Large game overlaps reserved memory. Rebuild for $1800–$5DFF.");
                return false;
            }
            if ((!image.entry || *image.entry == begin) && begin >= 0x0200 && end > begin && end <= 0x6000) {
                programAddress_ = begin;
                programSize_ = end - begin;
            }
            for (const auto& segment : image.segments) {
                for (std::size_t offset = 0; offset < segment.bytes.size(); offset += 16) {
                    const auto count = std::min<std::size_t>(16, segment.bytes.size() - offset);
                    record(static_cast<std::uint16_t>(segment.address + offset), segment.bytes.data() + offset, count);
                }
            }
            payload_.append(":00000001FF");
        } catch (const std::invalid_argument& e) { emit message(QString::fromUtf8(e.what())); return false; }
        stage_ = Stage::HexPrompt;
    } else if (path.endsWith(".bas", Qt::CaseInsensitive)) {
        QMap<unsigned, QByteArray> basicLines;
        auto source = bytes;
        source.replace("\r\n", "\n");
        source.replace('\r', '\n');
        const auto lines = source.split('\n');
        for (auto line : lines) {
            if (std::any_of(line.begin(), line.end(), [](char ch) { return ch < 32 || ch > 126; })) {
                emit message("BASIC source must contain only printable ASCII characters."); return false;
            }
            while (line.startsWith(' ')) line.remove(0, 1);
            while (line.endsWith(' ')) line.chop(1);
            if (line.isEmpty()) continue;
            if (line.size() > 80) {
                emit message("BASIC lines must start with a line number and contain at most 80 printable ASCII characters."); return false;
            }
            qsizetype digits = 0;
            while (digits < line.size() && line[digits] >= '0' && line[digits] <= '9') ++digits;
            if (digits == 0 || line.mid(digits).trimmed().isEmpty()) {
                emit message("Each BASIC line needs a line number and a command."); return false;
            }
            bool ok = false;
            const auto number = line.left(digits).toUInt(&ok);
            if (!ok || number == 0 || number > 65535) { emit message("BASIC line number must be 1–65535."); return false; }
            basicLines.insert(number, line.mid(digits).trimmed().toUpper());
            basicLines_.push_back(line);
        }
        if (basicLines.isEmpty()) { emit message("BASIC file contains no program lines."); return false; }
        if (basicMode_->currentIndex() == 1) {
            stage_ = Stage::BasicPrompt;
        } else {
            QByteArray program;
            for (auto it = basicLines.cbegin(); it != basicLines.cend(); ++it) {
                program.append(static_cast<char>(it.key()));
                program.append(static_cast<char>(it.key() >> 8));
                program.append(it.value());
                program.append('\0');
            }
            program.append('\0');
            program.append('\0');
            if (program.size() > ramDiskCapacity) {
                emit message("BASIC program exceeds the 7920-byte RAMDisk data capacity."); return false;
            }
            programAddress_ = 0x2000;
            programSize_ = static_cast<int>(program.size());
            for (qsizetype pos = 0; pos < program.size(); pos += 16) {
                const auto count = std::min<qsizetype>(16, program.size() - pos);
                record(static_cast<std::uint16_t>(programAddress_ + pos),
                       reinterpret_cast<const std::uint8_t*>(program.constData() + pos),
                       static_cast<std::size_t>(count));
            }
            payload_.append(":00000001FF");
            basicUpload_ = true;
            stage_ = Stage::HexPrompt;
        }
    } else { emit message("Select a .p65, .bin, .hex, .ihex or .bas file."); return false; }
    lockTransfer();
    timer_->start(15000);
    if (stage_ == Stage::BinDelay) {
        if (!send("w")) return false;
        pump_->start(300);
    } else if (stage_ == Stage::HexPrompt) {
        if (!send("LOAD\r")) return false;
    } else if (stage_ == Stage::P65Prompt) {
        if (!send("XLOAD SERIAL\r")) return false;
    } else if (!send("\r")) return false;
    return true;
}

void Uploader::sendP65Block() {
    p65Eot_ = offset_ == payload_.size();
    timer_->start(fileUploadMode_ ? 30000 : 1500);
    if (p65Eot_) {
        send(QByteArray(1, '\x04'));
        return;
    }
    const auto number = static_cast<std::uint8_t>(offset_ / 128 + 1);
    QByteArray frame(133, '\x1a');
    frame[0] = '\x01';
    frame[1] = static_cast<char>(number);
    frame[2] = static_cast<char>(number ^ 0xff);
    const auto count = std::min<qsizetype>(128, payload_.size() - offset_);
    std::copy_n(payload_.constData() + offset_, count, frame.data() + 3);
    const auto crc = frameCrc(frame);
    frame[131] = static_cast<char>(crc >> 8);
    frame[132] = static_cast<char>(crc);
    send(frame);
}

void Uploader::processP65() {
    if (pending_.contains('\x18') || pending_.contains("?EXRAM") || pending_.contains("?Cmd:")) {
        finish(false, fileUploadMode_ ? "AppartusOS rejected or cancelled file upload."
                                      : "AppartusOS rejected or cancelled the P65 upload.");
        return;
    }
    if (stage_ == Stage::P65Prompt) {
        if (fileUploadMode_ && (pending_.contains("\n?") || pending_.startsWith('?'))) {
            if (pending_.contains("> ")) finish(false, "AppartusOS rejected file upload: " + QString::fromLatin1(pending_));
            return;
        }
        if (fileUploadMode_) {
            const auto marker = pending_.indexOf("FILE RECV ");
            if (marker < 0 || pending_.size() < marker + 21) return;
            const auto wanted = QByteArray::number(static_cast<qulonglong>(payload_.size()), 16).rightJustified(8, '0').toUpper();
            if (pending_.mid(marker + 10, 11) != wanted + "\r\nC") {
                abortFile("Target reported a different upload length.");
                return;
            }
        } else if (!pending_.contains("XLOAD SERIAL\r\nC")) return;
        pending_.clear();
        stage_ = Stage::P65Reply;
        sendP65Block();
        return;
    }
    const auto successMarker = fileUploadMode_ ? "FILE RECEIVED" : "EXRAM OK";
    if (stage_ == Stage::P65Reply) {
        if (p65Eot_ && pending_.contains(successMarker)) {
            progress_->setValue(100);
            finish(true, p65Loaded_);
            return;
        }
        const auto ack = pending_.indexOf('\x06');
        const auto nak = pending_.indexOf('\x15');
        if (nak >= 0 && (ack < 0 || nak < ack)) {
            pending_.clear();
            if (++p65Retries_ >= 10) {
                if (send(QByteArray(2, '\x18'))) finish(false, "P65 retry limit reached.");
            } else sendP65Block();
            return;
        }
        if (ack < 0) return;
        pending_.remove(0, ack + 1);
        if (!p65Eot_) {
            offset_ = std::min(offset_ + 128, payload_.size());
            progress();
            p65Retries_ = 0;
            sendP65Block();
            return;
        }
        stage_ = Stage::P65Result;
        timer_->start(15000);
    }
    if (pending_.contains(successMarker)) {
        progress_->setValue(100);
        finish(true, p65Loaded_);
        return;
    }
    // A missing dependency, an interface conflict or a failing init is reported
    // only after the transfer, as a line starting with "?".
    const auto error = pending_.startsWith('?') ? 0 : pending_.indexOf("\n?") + 1;
    if (!pending_.startsWith('?') && error == 0) return;
    const auto end = pending_.indexOf('\r', error);
    if (end >= 0)
        finish(false, "AppartusOS did not load the module: "
                   + QString::fromLatin1(pending_.mid(error, end - error)));
}

void Uploader::processFileDownload() {
    if (stage_ == Stage::FilePrompt) {
        const auto ready = pending_.indexOf("FILE SEND\r\n");
        if (ready < 0) {
            if ((pending_.contains("\n?") || pending_.startsWith('?')) && pending_.contains("> "))
                finish(false, "AppartusOS rejected download: " + QString::fromLatin1(pending_));
            return;
        }
        pending_.remove(0, ready + 11);
        stage_ = Stage::FileRead;
        timer_->start(30000);
        if (!send("C")) return;
    }
    while (stage_ == Stage::FileRead && !pending_.isEmpty()) {
        const auto first = static_cast<unsigned char>(pending_[0]);
        if (first == 0x18) { finish(false, "AppartusOS cancelled download."); return; }
        if (first == 4) {
            pending_.remove(0, 1);
            stage_ = Stage::FileResult;
            timer_->start(30000);
            if (!send(QByteArray(1, '\x06'))) return;
            break;
        }
        if (first != 1) { abortFile("Unexpected download packet."); return; }
        if (pending_.size() < 133) return;
        const auto frame = pending_.left(133);
        pending_.remove(0, 133);
        const auto seq = static_cast<unsigned char>(frame[1]);
        const auto inv = static_cast<unsigned char>(frame[2]);
        const auto crc = (static_cast<unsigned char>(frame[131]) << 8) | static_cast<unsigned char>(frame[132]);
        if ((seq ^ inv) != 255 || frameCrc(frame) != crc ||
            (seq != fileSequence_ && !(fileSeen_ && seq == ((fileSequence_ + 255) & 255)))) {
            if (++p65Retries_ >= 10) { abortFile("Download retry limit reached."); return; }
            timer_->start(30000);
            if (!send(QByteArray(1, '\x15'))) return;
            continue;
        }
        if (seq == fileSequence_) {
            if (payload_.size() + 128 > fileLimit) { abortFile("Download exceeds 64 MiB."); return; }
            payload_.append(frame.mid(3, 128));
            fileSequence_ = (fileSequence_ + 1) & 255;
            fileSeen_ = true;
            status_->setText(QString("Received %1 bytes (including final padding)").arg(payload_.size()));
        }
        p65Retries_ = 0;
        timer_->start(30000);
        if (!send(QByteArray(1, '\x06'))) return;
    }
    if (stage_ != Stage::FileResult) return;
    while (pending_.startsWith('\x04')) {
        pending_.remove(0, 1);
        if (!send(QByteArray(1, '\x06'))) return;
    }
    if (pending_.contains('\x18') || pending_.contains("\n?") || pending_.startsWith('?')) {
        finish(false, "AppartusOS failed to finish download."); return;
    }
    const auto at = pending_.indexOf("FILE SENT ");
    if (at < 0 || pending_.size() < at + 25) return;
    const auto length = pending_.mid(at + 10, 8);
    bool ok = false, crcOk = false;
    const auto size = length.toUInt(&ok, 16);
    const auto lengthCrc = pending_.mid(at + 19, 4).toUInt(&crcOk, 16);
    QByteArray sizeBytes;
    for (int i = 0; i < 4; ++i) sizeBytes.append(static_cast<char>(size >> (8*i)));
    if (!ok || !std::all_of(length.begin(), length.end(), [](char c) {
            return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'F');
        }) || pending_[at + 18] != ' ' || pending_.mid(at + 23, 2) != "\r\n" ||
        !crcOk || lengthCrc != bytesCrc(sizeBytes) ||
        size > payload_.size() || payload_.size() - size >= 128 ||
        (size == 0 && !payload_.isEmpty())) {
        finish(false, "Invalid final file length; no file saved."); return;
    }
    // The local destination is replaced only after complete confirmed transfer.
    QSaveFile file(downloadPath_);
    if (!file.open(QIODevice::WriteOnly) || file.write(payload_.constData(), size) != size || !file.commit()) {
        finish(false, "Cannot save downloaded file: " + file.errorString()); return;
    }
    progress_->setValue(100);
    emit output(pending_);
    finish(true, QString("Downloaded %1 bytes.").arg(size));
}

void Uploader::process() {
    if (stage_ == Stage::FilePrompt || stage_ == Stage::FileRead || stage_ == Stage::FileResult) {
        processFileDownload();
        return;
    }
    if (stage_ == Stage::P65Prompt || stage_ == Stage::P65Reply || stage_ == Stage::P65Result) {
        processP65();
        return;
    }
    const auto consume = [this](const QByteArray& marker) {
        const auto at = pending_.indexOf(marker);
        if (at < 0) return false;
        pending_.remove(0, at + marker.size());
        timer_->start(15000);
        return true;
    };
    if (stage_ == Stage::BinDelay) stage_ = Stage::BinWrite;
    if (stage_ == Stage::HexPrompt) {
        if (pending_.contains("?Cmd:")) { finish(false, "AppartusOS rejected LOAD."); return; }
        if (!consume("(ESC=abort)...")) return;
        stage_ = basicUpload_ || programSize_ > ramDiskCapacity ? Stage::Record : Stage::HexWrite;
    }
    if (stage_ == Stage::RecordAck) {
        if (pending_.contains('X')) {
            finish(false, "AppartusOS reported an Intel HEX record error; send ESC or reset the target."); return;
        }
        if (!consume(".")) return;
        stage_ = Stage::Record;
    }
    if (stage_ == Stage::Record) {
        const auto end = payload_.indexOf('\n', offset_);
        const auto next = end < 0 ? payload_.size() : end + 1;
        const auto line = payload_.mid(offset_, next - offset_);
        offset_ = next;
        progress();
        stage_ = offset_ == payload_.size() ? Stage::HexResult : Stage::RecordAck;
        send(line);
        return;
    }
    if (stage_ == Stage::BinWrite || stage_ == Stage::HexWrite) {
        const auto count = std::min<qsizetype>(128, payload_.size() - offset_);
        if (count > 0) {
            if (!send(payload_.mid(offset_, count))) return;
            offset_ += count; progress(); timer_->start(15000);
            pump_->start(70);
            return;
        }
        if (stage_ == Stage::BinWrite) { finish(true, "Binary queued; bootloader has not confirmed it. Use Start $6000."); return; }
        stage_ = Stage::HexResult;
    }
    if (stage_ == Stage::HexResult) {
        if (pending_.contains("?iHEX")) { finish(false, "AppartusOS reported an Intel HEX checksum or address error."); return; }
        if (!consume("iHEX OK.")) return;
        stage_ = Stage::HexShell;
    }
    if (stage_ == Stage::HexShell) {
        if (!consume("> ")) return;
        if (!basicUpload_ && (!autoRun_->isChecked() || programAddress_ < 0)) {
            finish(true, "Intel HEX loaded; automatic SAVE/RUN skipped.");
            return;
        }
        pending_.clear();
        if (programSize_ > ramDiskCapacity) {
            stage_ = Stage::RamStart;
            send(QString("GO %1\r").arg(programAddress_, 4, 16, QLatin1Char('0')).toUpper().toLatin1());
            return;
        }
        stage_ = Stage::HexDirectory;
        send("DIR\r");
        return;
    }
    if (stage_ == Stage::RamStart) {
        if (consume("Starting RAM.")) finish(true, "Running from RAM; no RAMDisk file created.");
        else if (pending_.contains("> ")) finish(false, "GO rejected. Load AppartusOS with GO support.");
        return;
    }
    if (stage_ == Stage::HexDirectory) {
        const auto prompt = pending_.indexOf("> ");
        if (prompt < 0) return;
        const auto directory = pending_.left(prompt);
        pending_.remove(0, prompt + 2);
        if (directory.contains("RAMDisk not formatted")) { finish(false, "HEX loaded, but RAMDisk is not formatted."); return; }
        if (!directory.contains("# NAME")) { finish(false, "HEX loaded, but DIR response was not recognized; SAVE/RUN aborted."); return; }
        QSet<QString> names;
        const QRegularExpression entry("^. ([A-Z0-9_ ]{8})");
        for (auto line : directory.split('\n')) {
            if (line.startsWith('#')) continue;
            const auto match = entry.match(QString::fromLatin1(line).toUpper());
            if (match.hasMatch()) names.insert(match.captured(1).trimmed());
        }
        if (names.size() >= 16) { finish(false, "HEX loaded, but RAMDisk is full."); return; }
        fileStem_.remove(QRegularExpression("[^A-Z0-9_]"));
        if (fileStem_.isEmpty()) fileStem_ = "PROGRAM";
        const auto base = fileStem_.left(8);
        programName_ = base;
        for (int i = 1; names.contains(programName_) && i <= 15; ++i) {
            const auto suffix = QString::number(i, 16).toUpper();
            programName_ = base.left(8 - suffix.size()) + suffix;
        }
        if (names.contains(programName_)) { finish(false, "HEX loaded, but no free RAMDisk filename is available."); return; }
        stage_ = Stage::HexSave;
        timer_->start(15000);
        send(QString("SAVE %1 %2 %3%4\r").arg(programName_)
            .arg(programAddress_, 4, 16, QLatin1Char('0'))
            .arg(programSize_, 4, 16, QLatin1Char('0'))
            .arg(basicUpload_ ? " DATA" : "").toUpper().toLatin1());
        return;
    }
    if (stage_ == Stage::HexSave) {
        const auto prompt = pending_.indexOf("> ");
        if (prompt < 0) return;
        const auto result = pending_.left(prompt);
        if (!result.contains("Saved.")) { finish(false, "HEX loaded, but AppartusOS did not confirm SAVE."); return; }
        if (basicUpload_) {
            finish(true, "BASIC saved as " + programName_ + ". In BASIC, use LOAD " + programName_ + ".");
        } else if (send(("RUN " + programName_ + "\r").toLatin1())) {
            finish(true, "HEX loaded and saved; RUN " + programName_ + " sent.");
        }
        return;
    }
    if (stage_ == Stage::BasicPrompt || stage_ == Stage::BasicLine) {
        if (!consume("\r\nBASIC> ")) return;
        if (stage_ == Stage::BasicLine) {
            ++basicLine_;
            progress_->setValue(static_cast<int>(100 * basicLine_ / basicLines_.size()));
            if (basicLine_ == static_cast<qsizetype>(basicLines_.size())) {
                finish(true, "BASIC uploaded. Type RUN in the BASIC terminal."); return;
            }
        }
        basicColumn_ = 0;
        stage_ = Stage::BasicCharacter;
        if (!send(basicLines_[basicLine_].mid(basicColumn_, 1))) return;
    }
    while (stage_ == Stage::BasicCharacter && !pending_.isEmpty()) {
        const auto expected = basicLines_[basicLine_].mid(basicColumn_, 1).toUpper();
        if (pending_.left(1) != expected) { finish(false, "Unexpected BASIC character echo."); return; }
        pending_.remove(0, 1);
        timer_->start(15000);
        if (++basicColumn_ == basicLines_[basicLine_].size()) {
            stage_ = Stage::BasicLine;
            send("\r");
        } else {
            if (!send(basicLines_[basicLine_].mid(basicColumn_, 1))) return;
        }
    }
}

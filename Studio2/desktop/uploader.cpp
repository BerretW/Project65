#include "uploader.hpp"
#include "p65/intel_hex.hpp"

#include <QComboBox>
#include <QCheckBox>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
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

Uploader::Uploader(QWidget* parent) : QWidget(parent),
    mode_(new QComboBox), basicMode_(new QComboBox), ports_(new QComboBox), host_(new QLineEdit("127.0.0.1")),
    port_(new QLineEdit("6551")), connect_(new QPushButton("Connect")),
    upload_(new QPushButton("Upload program...")), cancel_(new QPushButton("Cancel upload")),
    autoRun_(new QCheckBox("Save and run contiguous HEX in RAMDisk")),
    status_(new QLabel),
    progress_(new QProgressBar), serial_(new QSerialPort(this)),
    tcp_(new QTcpSocket(this)), timer_(new QTimer(this)), pump_(new QTimer(this)) {
    auto* layout = new QVBoxLayout(this);
    layout->setContentsMargins(0, 0, 0, 0);
    auto* row = new QHBoxLayout;
    mode_->addItems({"Internal emulator", "Serial hardware", "TCP"});
    mode_->setObjectName("uploadTarget");
    ports_->setObjectName("uploadPort");
    auto* refresh = new QPushButton("Refresh");
    host_->setPlaceholderText("TCP host");
    host_->setObjectName("uploadHost");
    port_->setPlaceholderText("Port");
    port_->setObjectName("uploadTcpPort");
    connect_->setObjectName("uploadConnect");
    port_->setMaximumWidth(70);
    for (auto* widget : std::initializer_list<QWidget*>{mode_, ports_, refresh, host_, port_, connect_})
        row->addWidget(widget);
    layout->addLayout(row);
    auto* commands = new QHBoxLayout;
    auto* start = new QPushButton("Start $6000");
    auto* monitor = new QPushButton("WozMon");
    auto* reset = new QPushButton("Restart ^R");
    for (auto* button : {upload_, cancel_, start, monitor, reset}) commands->addWidget(button);
    cancel_->setEnabled(false);
    layout->addLayout(commands);
    basicMode_->addItems({"BASIC: save to RAMDisk from shell", "BASIC: enter text at BASIC prompt (not saved)"});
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
        finish(false, stage_ == Stage::ShellEcho
            ? "Target did not echo the shell command; check the connection and AppartusOS prompt."
            : "Upload timed out; check the target firmware and prompt.");
    });
    connect(this, &Uploader::message, status_, &QLabel::setText);
    status_->setWordWrap(true);
    connect(pump_, &QTimer::timeout, this, &Uploader::process);
    connect(refresh, &QPushButton::clicked, this, &Uploader::refreshPorts);
    connect(mode_, &QComboBox::currentIndexChanged, this, &Uploader::changeMode);
    connect(connect_, &QPushButton::clicked, this, &Uploader::toggleConnection);
    connect(upload_, &QPushButton::clicked, this, [this] {
        const auto path = QFileDialog::getOpenFileName(this, "Upload program", {}, "P65 programs (*.bin *.hex *.ihex *.bas)");
        if (!path.isEmpty()) startUpload(path);
    });
    connect(cancel_, &QPushButton::clicked, this, [this] {
        finish(false, "Upload cancelled. The target may need a reset; already queued bytes may still arrive.");
    });
    connect(start, &QPushButton::clicked, this, [this] { sendTerminal("s"); });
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
bool Uploader::isUploading() const { return stage_ != Stage::Idle; }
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
    host_->setEnabled(tcp);
    port_->setEnabled(tcp);
    connect_->setEnabled(serial || tcp);
    status_->setText(isEmulator() ? "Internal emulator: load a ROM and run it before uploading." : "Disconnected");
}
void Uploader::toggleConnection() {
    if (stage_ != Stage::Idle) { emit message("Wait for the upload to finish."); return; }
    if (mode_->currentIndex() == 1) {
        if (serial_->isOpen()) { serial_->close(); connect_->setText("Connect"); status_->setText("Disconnected"); return; }
        if (ports_->currentIndex() < 0) { emit message("Select a serial port."); return; }
        serial_->setPortName(ports_->currentData().toString());
        if (!serial_->setBaudRate(19200) || !serial_->setDataBits(QSerialPort::Data8)
            || !serial_->setParity(QSerialPort::NoParity) || !serial_->setStopBits(QSerialPort::OneStop)
            || !serial_->setFlowControl(QSerialPort::NoFlowControl)
            || !serial_->open(QIODevice::ReadWrite)) {
            emit message("Cannot open serial port: " + serial_->errorString()); return;
        }
        connect_->setText("Disconnect");
        status_->setText("Serial connected — 19200 baud, 8N1");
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
    if (isEmulator()) {
        const bool uploading = isUploading();
        emit emulatorInput(data);
        return !uploading || isUploading();
    }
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
    emit output(data);
    if (stage_ == Stage::Idle) return;
    pending_.append(data);
    if (pending_.size() > 65536) { finish(false, "Target response exceeded 65536 bytes."); return; }
    if (stage_ != Stage::BinDelay && stage_ != Stage::BinWrite)
        process();
}
void Uploader::finish(bool success, const QString& text) {
    timer_->stop(); pump_->stop();
    stage_ = Stage::Idle;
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

bool Uploader::sendShellCommand(const QByteArray& command, Stage next) {
    shellCommand_ = command;
    shellOffset_ = 0;
    shellNext_ = next;
    stage_ = Stage::ShellEcho;
    return send(shellCommand_.left(1));
}

bool Uploader::startUpload(const QString& path) {
    if (stage_ != Stage::Idle || !connected()) { emit message("Connect the selected target before uploading."); return false; }
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) { emit message("Cannot read program: " + file.errorString()); return false; }
    const auto bytes = file.read(1024 * 1024 + 1);
    if (file.error() != QFileDevice::NoError || bytes.size() > 1024 * 1024) {
        emit message("Cannot read program or file exceeds 1 MiB."); return false;
    }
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
    if (path.endsWith(".bin", Qt::CaseInsensitive)) {
        if (bytes.size() != 8192) { emit message("Bootloader binary must be exactly 8192 bytes."); return false; }
        payload_ = bytes;
        stage_ = Stage::BinDelay;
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
            if (!image.entry && begin >= 0x0200 && end > begin && end <= 0x6000) {
                programAddress_ = begin;
                programSize_ = end - begin;
            }
            for (const auto& segment : image.segments) {
                for (std::size_t offset = 0; offset < segment.bytes.size(); offset += 16) {
                    const auto count = std::min<std::size_t>(16, segment.bytes.size() - offset);
                    record(static_cast<std::uint16_t>(segment.address + offset), segment.bytes.data() + offset, count);
                }
            }
            payload_.append(":00000001FF\r\n");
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
            if (program.size() > 0x1ef0) {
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
            payload_.append(":00000001FF\r\n");
            basicUpload_ = true;
            stage_ = Stage::HexPrompt;
        }
    } else { emit message("Select a .bin, .hex, .ihex or .bas file."); return false; }
    mode_->setEnabled(false); basicMode_->setEnabled(false); autoRun_->setEnabled(false); upload_->setEnabled(false);
    cancel_->setEnabled(true); progress_->setValue(0);
    timer_->start(15000);
    if (stage_ == Stage::BinDelay) {
        if (!send("w")) return false;
        pump_->start(300);
    } else if (stage_ == Stage::HexPrompt) {
        if (!sendShellCommand("LOAD", Stage::HexPrompt)) return false;
    } else if (!send("\r")) return false;
    return true;
}

void Uploader::process() {
    const auto consume = [this](const QByteArray& marker) {
        const auto at = pending_.indexOf(marker);
        if (at < 0) return false;
        pending_.remove(0, at + marker.size());
        timer_->start(15000);
        return true;
    };
    if (stage_ == Stage::ShellEcho) {
        while (stage_ == Stage::ShellEcho) {
            while (pending_.startsWith('\r') || pending_.startsWith('\n'))
                pending_.remove(0, 1);
            if (pending_.isEmpty()) return;
            if (pending_.front() != shellCommand_[shellOffset_]) {
                finish(false, "Unexpected shell command echo; check the target prompt and connection.");
                return;
            }
            pending_.remove(0, 1);
            timer_->start(15000);
            if (++shellOffset_ == shellCommand_.size()) {
                stage_ = shellNext_;
                if (!send("\r")) return;
                if (stage_ == Stage::RunSent)
                    finish(true, "HEX loaded and saved; RUN " + programName_ + " sent.");
                return;
            }
            if (!send(shellCommand_.mid(shellOffset_, 1))) return;
        }
        return;
    }
    if (stage_ == Stage::BinDelay) stage_ = Stage::BinWrite;
    if (stage_ == Stage::HexPrompt) {
        if (pending_.contains("?Cmd:")) { finish(false, "AppartusOS rejected LOAD."); return; }
        if (pending_.contains("BASIC> ")) {
            finish(false, "Target is at the BASIC prompt. Type BYE to return to the AppartusOS shell, then retry.");
            return;
        }
        if (!consume("(ESC=abort)...\r\n")) return;
        stage_ = Stage::BasicRecord;
    }
    if (stage_ == Stage::BasicRecordAck) {
        if (pending_.contains('X')) {
            finish(false, "AppartusOS reported an Intel HEX record error; send ESC or reset the target."); return;
        }
        if (!consume(".")) return;
        stage_ = Stage::BasicRecord;
    }
    if (stage_ == Stage::BasicRecord) {
        const auto end = payload_.indexOf('\n', offset_);
        const auto next = end < 0 ? payload_.size() : end + 1;
        const auto line = payload_.mid(offset_, next - offset_);
        offset_ = next;
        progress();
        stage_ = offset_ == payload_.size() ? Stage::HexResult : Stage::BasicRecordAck;
        send(line.trimmed());
        return;
    }
    if (stage_ == Stage::BinWrite) {
        const auto count = std::min<qsizetype>(128, payload_.size() - offset_);
        if (count > 0) {
            if (!send(payload_.mid(offset_, count))) return;
            offset_ += count; progress(); timer_->start(15000);
            pump_->start(70);
            return;
        }
        finish(true, "Binary queued; bootloader has not confirmed it. Use Start $6000.");
        return;
    }
    if (stage_ == Stage::HexResult) {
        if (pending_.contains("?iHEX chksum.")) { finish(false, "AppartusOS reported an Intel HEX checksum error."); return; }
        if (pending_.contains("?iHEX record or address.")) { finish(false, "AppartusOS reported an Intel HEX record or address error."); return; }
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
        sendShellCommand("DIR", Stage::HexDirectory);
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
        timer_->start(15000);
        sendShellCommand(QString("SAVE %1 %2 %3%4").arg(programName_)
            .arg(programAddress_, 4, 16, QLatin1Char('0'))
            .arg(programSize_, 4, 16, QLatin1Char('0'))
            .arg(basicUpload_ ? " DATA" : "").toUpper().toLatin1(), Stage::HexSave);
        return;
    }
    if (stage_ == Stage::HexSave) {
        const auto prompt = pending_.indexOf("> ");
        if (prompt < 0) return;
        const auto result = pending_.left(prompt);
        if (result.contains("?RAMDisk full or bad args.")) {
            finish(false, "AppartusOS could not SAVE: RAMDisk is full or the arguments were rejected.");
            return;
        }
        if (!result.contains("Saved.")) { finish(false, "HEX loaded, but AppartusOS did not confirm SAVE."); return; }
        pending_.remove(0, prompt + 2);
        sendShellCommand("DIR", Stage::HexVerify);
        return;
    }
    if (stage_ == Stage::HexVerify) {
        const auto prompt = pending_.indexOf("> ");
        if (prompt < 0) return;
        const auto directory = pending_.left(prompt);
        bool found = false;
        const QRegularExpression entry("^. ([A-Z0-9_ ]{8}) ([0-9A-F]{4}) @?([0-9A-F]{4}) \\[(DAT|RUN)\\]");
        for (const auto& line : directory.split('\n')) {
            const auto match = entry.match(QString::fromLatin1(line).toUpper());
            if (match.hasMatch() && match.captured(1).trimmed() == programName_ &&
                match.captured(2).toInt(nullptr, 16) == programSize_ &&
                match.captured(3).toInt(nullptr, 16) == programAddress_ &&
                match.captured(4) == (basicUpload_ ? "DAT" : "RUN")) {
                found = true;
                break;
            }
        }
        if (!directory.contains("# NAME") || !found) {
            finish(false, "SAVE was acknowledged, but the file was not verified in RAMDisk DIR.");
            return;
        }
        pending_.remove(0, prompt + 2);
        if (basicUpload_)
            finish(true, "BASIC verified in RAMDisk as " + programName_ + ". In BASIC, use LOAD " + programName_ + ".");
        else
            sendShellCommand(("RUN " + programName_).toLatin1(), Stage::RunSent);
        return;
    }
    if (stage_ == Stage::BasicPrompt || stage_ == Stage::BasicLine) {
        if (!consume("\r\nBASIC> ")) return;
        if (stage_ == Stage::BasicLine) {
            ++basicLine_;
            progress_->setValue(static_cast<int>(100 * basicLine_ / basicLines_.size()));
            if (basicLine_ == static_cast<qsizetype>(basicLines_.size())) {
                finish(true, "BASIC entered in RAM only. Use SAVE <name> at the BASIC prompt to create a RAMDisk file."); return;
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

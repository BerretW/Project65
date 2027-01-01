#include "p65/machine.hpp"
#include "p65/p65_image.hpp"
#include "p65/disassembler.hpp"
#include "p65/intel_hex.hpp"
#include "p65/pacing.hpp"
#include "p65/prg.hpp"
#include "p65/srecord.hpp"
#include "uploader.hpp"
#include "../../common/serial_terminal_qt.hpp"

#include <QAction>
#include <QApplication>
#include <QByteArray>
#include <QCheckBox>
#include <QCloseEvent>
#include <QComboBox>
#include <QDialog>
#include <QDialogButtonBox>
#include <QDockWidget>
#include <QElapsedTimer>
#include <QFile>
#include <QFileDialog>
#include <QFrame>
#include <QFormLayout>
#include <QGridLayout>
#include <QHBoxLayout>
#include <QFontDatabase>
#include <QImage>
#include <QInputDialog>
#include <QInputMethodEvent>
#include <QKeyEvent>
#include <QLabel>
#include <QLineEdit>
#include <QListWidget>
#include <QMainWindow>
#include <QMenuBar>
#include <QMessageBox>
#include <QPainter>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QRegularExpression>
#include <QSaveFile>
#include <QScrollBar>
#include <QSettings>
#include <QShortcut>
#include <QSignalBlocker>
#include <QStatusBar>
#include <QStackedWidget>
#include <QStringConverter>
#include <QThread>
#include <QTimer>
#include <QTextCursor>
#include <QTextBlock>
#include <QTemporaryDir>
#include <QToolBar>
#include <QToolButton>
#include <QVariantList>
#include <QVariantMap>
#include <QVBoxLayout>
#include <QWidget>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <exception>
#include <atomic>
#include <initializer_list>
#include <memory>
#include <optional>
#include <set>
#include <source_location>
#include <span>
#include <stdexcept>
#include <string_view>
#include <utility>

static bool readBoundedFile(QFile& file, qint64 limit, QByteArray& bytes, QString& error) {
    if (!file.open(QIODevice::ReadOnly)) {
        error = file.errorString();
        return false;
    }

    bytes = file.read(limit + 1);
    if (file.error() != QFileDevice::NoError) {
        error = file.errorString();
        return false;
    }
    if (bytes.size() > limit) {
        error = QString("File exceeds the %1-byte limit.").arg(limit);
        return false;
    }
    return true;
}

static std::optional<std::uint8_t> ioSlotValue(int value) {
    if (value == -1) return std::nullopt;
    if (value < 0 || value > 15)
        throw std::invalid_argument("I/O device chip select must be None or CS0-CS15.");
    return static_cast<std::uint8_t>(value);
}

static p65::IoDeviceMap ioDeviceMapFromSlots(int acia, int via, int irqLatch, int picoVga) {
    return {ioSlotValue(acia), ioSlotValue(via), ioSlotValue(irqLatch), ioSlotValue(picoVga)};
}

class SerialEntry : public QLineEdit {
    Q_OBJECT
public:
    using QLineEdit::QLineEdit;
    void setRaw(bool raw) {
        raw_ = raw;
        setReadOnly(raw);
        setPlaceholderText(raw ? "Type keys directly to ACIA" : "Send a line to ACIA");
    }
    void setUtf8(bool utf8) { utf8_ = utf8; }
    void setAnsi(bool ansi) { ansi_ = ansi; }
    bool ansi() const { return ansi_; }
    bool encodeText(const QString& text, QByteArray& bytes, bool printableOnly) const {
        if (text.size() > 4096 || !text.isValidUtf16()) return false;
        for (const auto character : text) {
            if ((printableOnly && character.unicode() < 0x20)
                || (!utf8_ && character.unicode() > 0xff)) return false;
        }
        bytes = utf8_ ? text.toUtf8() : text.toLatin1();
        return true;
    }
    bool sendText(const QString& text) {
        if (text.isEmpty()) return false;
        QByteArray bytes;
        if (!encodeText(text, bytes, true)) emit invalidInput();
        else emit bytesReady(bytes);
        return true;
    }
    bool sendRawKey(QKeyEvent* event) {
        QByteArray bytes;
        const auto modifiers = event->modifiers() & ~Qt::KeypadModifier;
        if (modifiers == Qt::ControlModifier
            && event->key() >= Qt::Key_A && event->key() <= Qt::Key_Z) {
            bytes.append(static_cast<char>(event->key() - Qt::Key_A + 1));
        } else if (modifiers == Qt::NoModifier || modifiers == Qt::ShiftModifier) {
            if (event->key() == Qt::Key_Return || event->key() == Qt::Key_Enter) bytes.append('\r');
            else if (event->key() == Qt::Key_Backspace) bytes.append('\b');
            else if (event->key() == Qt::Key_Escape) bytes.append('\x1b');
            else if (event->key() == Qt::Key_Tab && modifiers == Qt::NoModifier) bytes.append('\t');
            else if (event->key() == Qt::Key_Delete && modifiers == Qt::NoModifier) {
                if (ansi_) bytes.append("\x1b[3~"); else bytes.append('\x7f');
            }
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() == Qt::Key_Home) bytes.append("\x1b[H");
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() == Qt::Key_End) bytes.append("\x1b[F");
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() == Qt::Key_Insert) bytes.append("\x1b[2~");
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() == Qt::Key_PageUp) bytes.append("\x1b[5~");
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() == Qt::Key_PageDown) bytes.append("\x1b[6~");
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() >= Qt::Key_F1 && event->key() <= Qt::Key_F4) {
                bytes.append("\x1bO");
                bytes.append(static_cast<char>('P' + event->key() - Qt::Key_F1));
            }
            else if (ansi_ && modifiers == Qt::NoModifier && event->key() >= Qt::Key_F5 && event->key() <= Qt::Key_F12) {
                static constexpr int codes[] = {15,17,18,19,20,21,23,24};
                bytes.append("\x1b[");
                bytes.append(QByteArray::number(codes[event->key() - Qt::Key_F5]));
                bytes.append('~');
            }
            else if (modifiers == Qt::NoModifier && event->key() == Qt::Key_Up) bytes.append("\x1b[A");
            else if (modifiers == Qt::NoModifier && event->key() == Qt::Key_Down) bytes.append("\x1b[B");
            else if (modifiers == Qt::NoModifier && event->key() == Qt::Key_Right) bytes.append("\x1b[C");
            else if (modifiers == Qt::NoModifier && event->key() == Qt::Key_Left) bytes.append("\x1b[D");
            else return sendText(event->text());
        } else if (!modifiers.testFlag(Qt::MetaModifier)
                   && (modifiers.testFlag(Qt::GroupSwitchModifier)
                       || (modifiers.testFlag(Qt::ControlModifier) && modifiers.testFlag(Qt::AltModifier)))) {
            return sendText(event->text());
        }
        if (bytes.isEmpty()) return false;
        emit bytesReady(bytes);
        return true;
    }
signals:
    void bytesReady(const QByteArray& bytes);
    void invalidInput();
protected:
    void keyPressEvent(QKeyEvent* event) override {
        if (raw_ && sendRawKey(event)) event->accept();
        else QLineEdit::keyPressEvent(event);
    }
private:
    bool raw_ = false;
    bool utf8_ = false;
    bool ansi_ = false;
};

class SerialLog : public QPlainTextEdit {
public:
    explicit SerialLog(SerialEntry* entry) : entry_(entry) { setAttribute(Qt::WA_InputMethodEnabled); }
    void setRaw(bool raw) { raw_ = raw; }
protected:
    bool event(QEvent* event) override {
        if (raw_ && event->type() == QEvent::ShortcutOverride) {
            const auto* key = static_cast<QKeyEvent*>(event);
            const auto modifiers = key->modifiers() & ~Qt::KeypadModifier;
            if ((entry_->ansi() && modifiers == Qt::NoModifier && key->key() >= Qt::Key_F1 && key->key() <= Qt::Key_F12)
                || (modifiers == Qt::ControlModifier && key->key() >= Qt::Key_A && key->key() <= Qt::Key_Z)
                || modifiers.testFlag(Qt::GroupSwitchModifier)
                || (modifiers.testFlag(Qt::ControlModifier) && modifiers.testFlag(Qt::AltModifier)
                    && !modifiers.testFlag(Qt::MetaModifier))) {
                event->accept();
                return true;
            }
        }
        if (raw_ && event->type() == QEvent::KeyPress) {
            auto* key = static_cast<QKeyEvent*>(event);
            if (key->key() == Qt::Key_Tab && key->modifiers() == Qt::NoModifier && entry_->sendRawKey(key)) {
                key->accept();
                return true;
            }
        }
        return QPlainTextEdit::event(event);
    }
    void keyPressEvent(QKeyEvent* event) override {
        if (raw_ && entry_->sendRawKey(event)) event->accept();
        else QPlainTextEdit::keyPressEvent(event);
    }
    void inputMethodEvent(QInputMethodEvent* event) override {
        if (!raw_) {
            QPlainTextEdit::inputMethodEvent(event);
            return;
        }
        if (event->replacementStart() != 0 || event->replacementLength() != 0) emit entry_->invalidInput();
        else entry_->sendText(event->commitString());
        event->accept();
    }
    QVariant inputMethodQuery(Qt::InputMethodQuery query) const override {
        if (raw_ && query == Qt::ImEnabled) return true;
        return QPlainTextEdit::inputMethodQuery(query);
    }
private:
    SerialEntry* entry_;
    bool raw_ = false;
};

class ViaPinout final : public QWidget {
    Q_OBJECT
public:
    explicit ViaPinout(QWidget* parent = nullptr) : QWidget(parent) {
        setObjectName("viaPinout");
        auto* root = new QVBoxLayout(this);
        root->setContentsMargins(8, 8, 8, 8);
        root->setSpacing(8);

        auto* heading = new QHBoxLayout;
        auto* title = new QLabel("W65C22 VIA", this);
        title->setStyleSheet("font-size: 15px; font-weight: 700; color: #E4E9E8;");
        selector_ = new QComboBox(this);
        selector_->setObjectName("viaSelector");
        selector_->setMinimumWidth(190);
        heading->addWidget(title);
        heading->addStretch();
        heading->addWidget(selector_);
        root->addLayout(heading);

        auto* pinout = new QGridLayout;
        pinout->setContentsMargins(0, 0, 0, 0);
        pinout->setHorizontalSpacing(8);
        pinout->setVerticalSpacing(3);
        auto* portA = new QLabel("PORT A", this);
        auto* portB = new QLabel("PORT B", this);
        portA->setAlignment(Qt::AlignRight | Qt::AlignVCenter);
        portB->setAlignment(Qt::AlignLeft | Qt::AlignVCenter);
        portA->setStyleSheet("color: #91A0AE; font-weight: 700;");
        portB->setStyleSheet("color: #91A0AE; font-weight: 700;");
        pinout->addWidget(portA, 0, 0);
        pinout->addWidget(portB, 0, 2);

        auto* chip = new QFrame(this);
        chip->setObjectName("viaChip");
        chip->setMinimumWidth(148);
        chip->setStyleSheet(
            "QFrame#viaChip { background: #20293B; border: 2px solid #667386; }"
            "QLabel { border: none; background: transparent; color: #E4E9E8; }");
        auto* chipLayout = new QVBoxLayout(chip);
        chipLayout->setContentsMargins(10, 14, 10, 14);
        chipLayout->setSpacing(8);
        auto* chipMark = new QLabel("W65C22S", chip);
        chipMark->setAlignment(Qt::AlignCenter);
        chipMark->setStyleSheet("font-size: 14px; font-weight: 700;");
        chipDetail_ = new QLabel("No VIA detected", chip);
        chipDetail_->setObjectName("viaChipDetail");
        chipDetail_->setAlignment(Qt::AlignCenter);
        chipDetail_->setWordWrap(true);
        chipLayout->addStretch();
        chipLayout->addWidget(chipMark);
        chipLayout->addWidget(chipDetail_);
        chipLayout->addStretch();
        pinout->addWidget(chip, 1, 1, 8, 1, Qt::AlignCenter);

        for (int row = 0; row < 8; ++row) {
            const int bit = 7 - row;
            portButtons_[0][bit] = makePinButton(QString("PA%1").arg(bit), 0, bit);
            portButtons_[1][bit] = makePinButton(QString("PB%1").arg(bit), 1, bit);
            pinout->addWidget(portButtons_[0][bit], row + 1, 0);
            pinout->addWidget(portButtons_[1][bit], row + 1, 2);
        }
        pinout->setColumnStretch(0, 1);
        pinout->setColumnStretch(2, 1);
        root->addLayout(pinout);

        auto* controlTitle = new QLabel("CONTROL LINES", this);
        controlTitle->setStyleSheet("color: #91A0AE; font-weight: 700;");
        root->addWidget(controlTitle);
        auto* controls = new QHBoxLayout;
        controls->setSpacing(5);
        const QStringList names = {"CA1", "CA2", "CB1", "CB2"};
        for (int line = 0; line < 4; ++line) {
            controlButtons_[line] = makePinButton(names[line], line + 2, 0);
            controlButtons_[line]->setMinimumWidth(100);
            controls->addWidget(controlButtons_[line]);
        }
        root->addLayout(controls);
        root->addStretch();

        connect(selector_, qOverload<int>(&QComboBox::currentIndexChanged),
                this, [this] { refresh(); });
        setStyleSheet(
            "QToolButton { padding: 5px 7px; text-align: left; }"
            "QToolButton[pinDirection=\"input\"] { color: #7FD2D9; background: #17313A; border: 1px solid #397D86; }"
            "QToolButton[pinDirection=\"input\"]:checked { color: #D5FAF7; background: #285660; }"
            "QToolButton[pinDirection=\"output\"] { color: #778390; background: #292A2A; border: 1px solid #665A43; }"
            "QToolButton[pinDirection=\"output\"][pinHigh=\"true\"] { color: #F2C66D; background: #3A3020; }"
            "QToolButton:disabled { color: #66717D; background: #171D29; border-color: #303949; }");
    }

    void setSnapshot(const QVariantList& snapshots) {
        const int previousId = currentViaId();
        states_ = {};
        for (const QVariant& item : snapshots) {
            const QVariantMap map = item.toMap();
            const int id = map.value("id").toInt();
            if (id < 0 || id >= static_cast<int>(states_.size())) continue;
            State& state = states_[id];
            state.present = true;
            state.id = id;
            state.title = map.value("title").toString();
            state.base = map.value("base").toUInt();
            state.ddra = static_cast<std::uint8_t>(map.value("ddra").toUInt());
            state.ddrb = static_cast<std::uint8_t>(map.value("ddrb").toUInt());
            state.portA = static_cast<std::uint8_t>(map.value("portA").toUInt());
            state.portB = static_cast<std::uint8_t>(map.value("portB").toUInt());
            state.inputA = static_cast<std::uint8_t>(map.value("inputA").toUInt());
            state.inputB = static_cast<std::uint8_t>(map.value("inputB").toUInt());
            state.ca2Output = map.value("ca2Output").toBool();
            state.cb2Output = map.value("cb2Output").toBool();
            state.controlLevels[0] = map.value("ca1").toBool();
            state.controlLevels[1] = map.value("ca2").toBool();
            state.controlLevels[2] = map.value("cb1").toBool();
            state.controlLevels[3] = map.value("cb2").toBool();
        }

        {
            const QSignalBlocker blocker(selector_);
            selector_->clear();
            for (const State& state : states_)
                if (state.present) selector_->addItem(state.title, state.id);
            int index = selector_->findData(previousId);
            if (index < 0 && selector_->count() > 0) index = 0;
            selector_->setCurrentIndex(index);
        }
        selector_->setEnabled(selector_->count() > 0);
        refresh();
    }

signals:
    void portInputRequested(int viaId, int port, int value);
    void controlInputRequested(int viaId, int line, bool high);

private:
    struct State {
        bool present = false;
        int id = -1;
        QString title;
        unsigned int base = 0;
        std::uint8_t ddra = 0;
        std::uint8_t ddrb = 0;
        std::uint8_t portA = 0;
        std::uint8_t portB = 0;
        std::uint8_t inputA = 0xFF;
        std::uint8_t inputB = 0xFF;
        bool ca2Output = false;
        bool cb2Output = false;
        bool controlLevels[4] = {true, true, true, true};
    };

    QToolButton* makePinButton(const QString& name, int port, int bit) {
        auto* button = new QToolButton(this);
        button->setObjectName(port < 2
            ? QString("via-port-%1-bit-%2").arg(port).arg(bit)
            : QString("via-control-%1").arg(port - 2));
        button->setToolButtonStyle(Qt::ToolButtonTextOnly);
        button->setCheckable(true);
        button->setMinimumWidth(170);
        button->setText(QString("%1   SWITCH   HIGH").arg(name));
        if (port < 2) {
            connect(button, &QToolButton::toggled, this, [this, port, bit](bool high) {
                const int id = currentViaId();
                if (id < 0) return;
                State& state = states_[id];
                std::uint8_t& value = port == 0 ? state.inputA : state.inputB;
                const auto mask = static_cast<std::uint8_t>(1u << bit);
                value = high ? static_cast<std::uint8_t>(value | mask)
                             : static_cast<std::uint8_t>(value & static_cast<std::uint8_t>(~mask));
                emit portInputRequested(id, port, value);
            });
        } else {
            const int line = port - 2;
            connect(button, &QToolButton::toggled, this, [this, line](bool high) {
                const int id = currentViaId();
                if (id < 0) return;
                states_[id].controlLevels[line] = high;
                emit controlInputRequested(id, line, high);
            });
        }
        return button;
    }

    int currentViaId() const {
        return selector_->currentData().toInt();
    }

    void updatePin(QToolButton* button, const QString& name, bool input, bool high) {
        const QSignalBlocker blocker(button);
        button->setEnabled(states_[currentViaId()].present);
        button->setCheckable(input);
        button->setChecked(input && high);
        button->setText(QString("%1   %2   %3")
            .arg(name, input ? "SWITCH" : "LED", high ? "HIGH" : "LOW"));
        button->setProperty("pinDirection", input ? "input" : "output");
        button->setProperty("pinHigh", high ? "true" : "false");
        button->setToolTip(input
            ? "Toggle the virtual input level."
            : "Output level shown by the virtual LED.");
        button->style()->unpolish(button);
        button->style()->polish(button);
    }

    void refresh() {
        const int id = currentViaId();
        if (id < 0 || id >= static_cast<int>(states_.size()) || !states_[id].present) {
            chipDetail_->setText("No VIA detected");
            for (auto& port : portButtons_)
                for (QToolButton* button : port) button->setEnabled(false);
            for (QToolButton* button : controlButtons_) button->setEnabled(false);
            return;
        }

        const State& state = states_[id];
        chipDetail_->setText(QString("%1\n$%2")
            .arg(state.title)
            .arg(state.base, 4, 16, QLatin1Char('0')).toUpper());
        for (int port = 0; port < 2; ++port) {
            const std::uint8_t ddr = port == 0 ? state.ddra : state.ddrb;
            const std::uint8_t output = port == 0 ? state.portA : state.portB;
            const std::uint8_t input = port == 0 ? state.inputA : state.inputB;
            for (int bit = 0; bit < 8; ++bit) {
                const bool isOutput = (ddr & (1u << bit)) != 0;
                const bool high = ((isOutput ? output : input) & (1u << bit)) != 0;
                updatePin(portButtons_[port][bit],
                          QString("%1%2").arg(port == 0 ? "PA" : "PB").arg(bit),
                          !isOutput, high);
            }
        }
        const bool outputMode[4] = {false, state.ca2Output, false, state.cb2Output};
        const QString names[4] = {"CA1", "CA2", "CB1", "CB2"};
        for (int line = 0; line < 4; ++line)
            updatePin(controlButtons_[line], names[line], !outputMode[line],
                      state.controlLevels[line]);
    }

    QComboBox* selector_ = nullptr;
    QLabel* chipDetail_ = nullptr;
    QToolButton* portButtons_[2][8] = {};
    QToolButton* controlButtons_[4] = {};
    std::array<State, 2> states_{};
};

class EmulatorWorker : public QObject {
    Q_OBJECT
public:
    explicit EmulatorWorker(std::shared_ptr<std::atomic_bool> pending, int revision = 0,
                            int aciaSlot = 0, int viaSlot = 1, int irqLatchSlot = 2,
                            int picoSlot = 3)
        : machine_(revision == 1 ? p65::BoardRevision::V11_1_1
                                 : revision == 2 ? p65::BoardRevision::V11_2_1
                                                 : p65::BoardRevision::V10_2_1),
          pending_(std::move(pending)) {
        if (revision == 1 || revision == 2) {
            machine_.configureBoard(revision == 1
                ? p65::BoardRevision::V11_1_1
                : p65::BoardRevision::V11_2_1);
            if (!machine_.configureIoDeviceMap(
                    ioDeviceMapFromSlots(aciaSlot, viaSlot, irqLatchSlot, picoSlot)))
                throw std::invalid_argument("Invalid initial I/O device map.");
        }
    }
public slots:
    void start() {
        timer_ = new QTimer(this);
        connect(timer_, &QTimer::timeout, this, &EmulatorWorker::tick);
        clock_.start();
        visualClock_.start();
        timer_->start(4);
    }

    void loadRom(const QByteArray& data) {
        running_ = false;
        try {
            machine_.loadRom(std::span(
                reinterpret_cast<const std::uint8_t*>(data.constData()),
                static_cast<std::size_t>(data.size())));
            machine_.reset();
            loaded_ = true;
            emit status("ROM loaded; paused");
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
        publish();
    }

    // Empty path detaches the SPI NOR on /CS0.
    void attachEe0(const QString& path) {
        try {
            if (path.isEmpty()) machine_.spi().detach(0);
            else machine_.spi().attach(0, std::filesystem::path(path.toStdU16String()));
            emit status(path.isEmpty() ? "EE0 flash detached" : "EE0 flash image attached");
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
    }

    void configureExram(bool enabled) {
        if (!machine_.enableExram(enabled)) {
            emit error("EXRAM requires a V11 board and free chip selects CS8/CS9.");
            return;
        }
        running_ = false;
        publish();
        emit status(enabled ? "EXRAM enabled; paused" : "EXRAM detached; paused");
    }

    void importP65(const QByteArray& data, bool jump) {
        try {
            const std::span bytes(reinterpret_cast<const std::uint8_t*>(data.constData()),
                                  static_cast<std::size_t>(data.size()));
            const auto image = p65::parseP65(bytes);
            if (!machine_.exramEnabled()) throw std::invalid_argument("Enable EXRAM in the Board menu first.");
            const auto cpu = machine_.registers();
            if (jump && (cpu.waiting || cpu.halted))
                throw std::invalid_argument("Reset the CPU before jumping to the P65 entry.");
            if (jump && ((image.hardware & 0x1c) != 0
                || ((image.hardware & 2) && machine_.picoVgaBase() != 0xc0f0)
                || ((image.hardware & 32) && machine_.peek(0xc0ff) != 0xa5
                    && machine_.peek(0xc0ff) != 0xa6)))
                throw std::invalid_argument("Required P65 hardware is unavailable.");
            running_ = false;
            if (!machine_.loadExram(bytes) || (jump && !machine_.startExram(image.entryBank, image.entryAddress)))
                throw std::runtime_error("Unable to load or start P65.");
            emit status(QString("P65 %1 (%2 bytes, %3 banks); paused%4")
                .arg(QString::fromStdString(image.name)).arg(image.size).arg(image.banks)
                .arg(jump ? " at entry (raw debug jump; no RTS frame)" : ""));
            publish();
        } catch (const std::exception& error) {
            emit this->error(QString::fromUtf8(error.what()));
        }
    }

    void inspectExram(int bank) {
        const auto bytes = machine_.exram();
        if (bytes.empty() || bank < 0 || bank >= 32) {
            emit error("Enable EXRAM and select bank 0–31.");
            return;
        }
        QString text;
        const auto base = static_cast<std::size_t>(bank) * p65::Board::exramBankSize;
        for (std::size_t off = 0; off < p65::Board::exramBankSize; off += 16) {
            const auto chunk = bytes.subspan(base + off, 16);
            text += QString("%1  %2  %3\n").arg(base + off, 5, 16, QChar('0'))
                .arg(0x8000 + off, 4, 16, QChar('0'))
                .arg(QString::fromLatin1(QByteArray(reinterpret_cast<const char*>(chunk.data()), 16).toHex(' ')));
        }
        emit exramContents(bank, machine_.exramBank(), text);
    }

    void setBankBreakpoint(int bank, quint16 address, bool enabled) {
        if (bank < 0 || bank >= 32 || address < 0x8000 || address >= 0xc000) {
            emit error("Invalid EXRAM breakpoint.");
            return;
        }
        machine_.setBankBreakpoint(static_cast<std::uint8_t>(bank), address, enabled);
        emit status(enabled ? "EXRAM breakpoint enabled" : "EXRAM breakpoint removed");
    }

    void configureBoard(int revision, int aciaSlot, int viaSlot, int irqLatchSlot, int picoSlot) {
        running_ = false;
        runUntil_.reset();
        timer_->setInterval(4);
        if (revision < 0 || revision > 2) {
            emit error("Unknown board revision.");
            return;
        }
        try {
            const auto selected = static_cast<p65::BoardRevision>(revision);
            machine_.configureBoard(selected);
            if (p65::isV11Revision(selected)
                && !machine_.configureIoDeviceMap(
                    ioDeviceMapFromSlots(aciaSlot, viaSlot, irqLatchSlot, picoSlot)))
                throw std::invalid_argument("I/O device chip selects must be unique.");
            loaded_ = !machine_.romImage().empty();
            emit status(loaded_ ? "Board configured; ROM retained, paused"
                                : "Board configured; load a ROM to begin");
            publish();
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
    }

    void configureIoDeviceMap(int aciaSlot, int viaSlot, int irqLatchSlot, int picoSlot) {
        running_ = false;
        runUntil_.reset();
        timer_->setInterval(4);
        try {
            if (!p65::isV11Revision(machine_.boardRevision())) {
                emit error("I/O device mapping is only configurable on board V11.");
                return;
            }
            if (!machine_.configureIoDeviceMap(
                    ioDeviceMapFromSlots(aciaSlot, viaSlot, irqLatchSlot, picoSlot)))
                throw std::invalid_argument("I/O device chip selects must be unique.");
            emit status("I/O device map updated; paused");
            publish();
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
    }

    void enableVolatilePgaSd() {
        running_ = false;
        runUntil_.reset();
        timer_->setInterval(4);
        try {
            machine_.enableVolatilePgaSd();
            emit status("Volatile SD image enabled; board reconfiguration discards its contents");
            publish();
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
    }

    void loadGalConfig(const QByteArray& source) {
        running_ = false;
        runUntil_.reset();
        timer_->setInterval(4);
        try {
            machine_.loadGalConfig(std::string_view(source.constData(),
                static_cast<std::size_t>(source.size())));
            const auto name = machine_.galConfigName();
            emit status(QString("GAL configuration loaded: %1; paused")
                .arg(QString::fromUtf8(name.data(), static_cast<qsizetype>(name.size()))));
            publish();
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
    }

    void run() {
        if (!loaded_) { emit error("Load a ROM first."); return; }
        if (machine_.registers().halted) { emit error("CPU is stopped; reset it first."); return; }
        runUntil_.reset();
        running_ = true;
        pacer_.reset();
        clock_.restart();
        startRateMeasurement();
        timer_->setInterval(pacer_.unlimited() ? 0 : 1);
        emit status("Running (instruction-level timing)");
    }

    void runUntil(quint16 address) {
        run();
        if (running_) runUntil_ = RunTarget{address, std::nullopt};
    }

    void pause() {
        running_ = false;
        runUntil_.reset();
        timer_->setInterval(4);
        emit status("Paused");
        publish();
    }

    void step() {
        if (!loaded_) { emit error("Load a ROM first."); return; }
        running_ = false;
        machine_.step();
        emit status(machine_.registers().halted ? "CPU stopped" : "Paused");
        publish();
    }

    void stepOver() {
        if (!loaded_) { emit error("Load a ROM first."); return; }
        const auto cpu = machine_.registers();
        if (cpu.waiting || cpu.halted || (cpu.pc >= 0xc000 && cpu.pc < 0xe000)
            || machine_.peek(cpu.pc) != 0x20) {
            step();
            return;
        }
        run();
        if (running_) runUntil_ = RunTarget{static_cast<quint16>(cpu.pc + 3), cpu.sp};
    }

    void reset() {
        if (!loaded_) { emit error("Load a ROM first."); return; }
        running_ = false;
        machine_.reset();
        emit status("Reset; paused");
        publish();
    }

    void editRegister(const QString& name, quint16 value) {
        running_ = false;
        emit status("Paused");
        if (name == "PC") {
            if (!machine_.setPc(value)) {
                emit error("Reset the CPU before setting PC while it is in STP or WAI.");
                return;
            }
        } else {
            if (value > 0xff) {
                emit error("Register value must be between $00 and $FF.");
                return;
            }
            p65::Register8 reg;
            if (name == "A") reg = p65::Register8::A;
            else if (name == "X") reg = p65::Register8::X;
            else if (name == "Y") reg = p65::Register8::Y;
            else if (name == "SP") reg = p65::Register8::SP;
            else if (name == "P") reg = p65::Register8::P;
            else {
                emit error("Unknown CPU register.");
                return;
            }
            if (!machine_.setRegister(reg, static_cast<std::uint8_t>(value))) {
                emit error("Unable to edit CPU register.");
                return;
            }
        }
        emit status("CPU register updated; paused");
        publish();
    }

    void setFlag(quint8 mask, bool enabled) {
        if (mask != 0x80 && mask != 0x40 && mask != 0x08
            && mask != 0x04 && mask != 0x02 && mask != 0x01) {
            emit error("Invalid editable CPU flag.");
            return;
        }
        running_ = false;
        const auto current = machine_.registers().p;
        const auto value = static_cast<std::uint8_t>(enabled ? current | mask : current & ~mask);
        if (!machine_.setRegister(p65::Register8::P, value)) {
            emit error("Unable to edit CPU flag.");
            return;
        }
        emit status("CPU flag updated; paused");
        publish();
    }

    void setViaPortInput(int viaId, int port, int value) {
        if (viaId < 0 || viaId > 1 || port < 0 || port > 1 || value < 0 || value > 0xff) {
            emit error("Invalid VIA port input.");
            return;
        }
        machine_.setViaPortInput(static_cast<p65::ViaId>(viaId),
            port == 0 ? p65::BoardPort::A : p65::BoardPort::B,
            static_cast<std::uint8_t>(value));
        publish();
    }

    void setViaControlInput(int viaId, int line, bool high) {
        if (viaId < 0 || viaId > 1 || line < 0 || line > 3) {
            emit error("Invalid VIA control-line input.");
            return;
        }
        machine_.setViaControlLine(static_cast<p65::ViaId>(viaId),
            static_cast<p65::BoardControlLine>(line), high);
        publish();
    }

    void serialInput(const QByteArray& data) {
        try {
            machine_.sendSerial(std::span(
                reinterpret_cast<const std::uint8_t*>(data.constData()),
                static_cast<std::size_t>(data.size())));
        } catch (const std::exception& e) {
            const auto text = QString::fromUtf8(e.what());
            emit serialInputFailed(text);
            emit error(text);
        }
    }

    void setBreakpoint(quint16 address, bool enabled) {
        machine_.setBreakpoint(address, enabled);
    }

    void setWatchpoint(quint16 first, quint16 last, quint8 access) {
        if (access > 3) {
            emit error("Invalid memory watchpoint access type.");
            return;
        }
        try {
            machine_.setWatchpointRange(first, last, static_cast<p65::MemoryAccess>(access));
        } catch (const std::exception& e) {
            emit error(QString::fromUtf8(e.what()));
        }
    }

    void setTraceEnabled(bool enabled) {
        machine_.enableTrace(enabled);
        emit status(enabled ? "Instruction trace recording" : "Instruction trace paused");
        publish();
    }

    void clearTrace() {
        machine_.clearTrace();
        emit status("Instruction trace cleared");
        publish();
    }

    void setVideoLogEnabled(bool enabled) {
        machine_.enableVideoLog(enabled);
        emit status(enabled ? "PicoVGA write recording enabled" : "PicoVGA write recording paused");
        publish();
    }

    void clearVideoLog() {
        machine_.clearVideoLog();
        emit status("PicoVGA write log cleared");
        publish();
    }

    void exportTrace(const QString& path) {
        QByteArray data("cycles,pc,opcode,a,x,y,sp,p\n");
        for (const auto& entry : machine_.trace(p65::Machine::traceCapacity)) {
            const auto row = QString("%1,%2,%3,%4,%5,%6,%7,%8\n")
                .arg(entry.cycles)
                .arg(entry.pc, 4, 16, QLatin1Char('0'))
                .arg(entry.opcode, 2, 16, QLatin1Char('0'))
                .arg(entry.a, 2, 16, QLatin1Char('0'))
                .arg(entry.x, 2, 16, QLatin1Char('0'))
                .arg(entry.y, 2, 16, QLatin1Char('0'))
                .arg(entry.sp, 2, 16, QLatin1Char('0'))
                .arg(entry.p, 2, 16, QLatin1Char('0')).toUpper();
            data += row.toLatin1();
        }
        emit traceDump(path, data);
    }

    void setSpeed(unsigned frequencyHz) {
        pacer_.setFrequencyHz(frequencyHz);
        clock_.restart();
        if (running_) startRateMeasurement();
        timer_->setInterval(running_ ? (pacer_.unlimited() ? 0 : 1) : 4);
    }

    void selectMemory(quint16 address) {
        memoryBase_ = address;
        publish();
    }

    void selectDisassembly(quint16 address, bool follow) {
        disassemblyBase_ = address;
        followPc_ = follow;
        publish();
    }

    void freezeDisassembly() {
        disassemblyBase_ = machine_.registers().pc;
        followPc_ = false;
        publish();
    }

    void setMemoryWatch(quint16 address, bool enabled) {
        if (enabled && watches_.size() >= 64 && watches_.count(address) == 0) {
            emit error("At most 64 memory watches are supported.");
            return;
        }
        if (enabled) watches_.insert(address);
        else watches_.erase(address);
        publish();
    }

    void writeMemory(quint16 address, quint8 value) {
        running_ = false;
        if (!machine_.writeRam(address, value)) {
            emit error("Only RAM at $0000–$BFFF can be edited.");
        } else {
            emit status("RAM updated; paused");
        }
        publish();
    }

    void editPicoCell(quint16 index, quint8 character, quint8 attribute) {
        running_ = false;
        if (!machine_.editVideoCell(index, character, attribute))
            emit error("PicoVGA cell index must be between $000 and $3E7.");
        else
            emit status("PicoVGA cell updated; paused");
        publish();
    }

    void setSpriteProtocol(bool enabled) {
        running_ = false;
        machine_.enableSpriteProtocol(enabled);
        emit status(enabled ? "PicoVGA sprite protocol enabled; paused"
                            : "PicoVGA text-only firmware selected; paused");
        publish();
    }

    void loadPicoMemory(const QByteArray& data) {
        if (data.size() != 2000) {
            emit error("PicoVGA memory image must contain exactly 2000 bytes.");
            return;
        }
        running_ = false;
        for (std::size_t i = 0; i < 1000; ++i) {
            if (!machine_.editVideoCell(i, static_cast<std::uint8_t>(data[static_cast<qsizetype>(i)]),
                                        static_cast<std::uint8_t>(data[static_cast<qsizetype>(i + 1000)]))) {
                emit error("Unable to update PicoVGA memory.");
                return;
            }
        }
        emit status("PicoVGA memory loaded; paused");
        publish();
    }

    void dumpPicoMemory(const QString& path) {
        const auto memory = machine_.videoMemory();
        QByteArray data;
        data.reserve(2000);
        for (const auto byte : memory.characters) data.append(static_cast<char>(byte));
        for (const auto byte : memory.attributes) data.append(static_cast<char>(byte));
        emit picoMemoryDump(path, data);
    }

    void loadRam(const QByteArray& data, quint16 address, bool setPc) {
        running_ = false;
        if (data.isEmpty() || static_cast<std::uint32_t>(address) + data.size() > machine_.ramSize()) {
            emit error("The binary must be nonempty and fit entirely in the selected board's internal RAM.");
            return;
        }
        const auto cpu = machine_.registers();
        if (setPc && (cpu.halted || cpu.waiting)) {
            emit error("Reset the CPU before setting PC while it is in STP or WAI.");
            return;
        }
        if (!machine_.loadRam(address, std::span(
                reinterpret_cast<const std::uint8_t*>(data.constData()),
                static_cast<std::size_t>(data.size())))) {
            emit error("Unable to write RAM.");
            return;
        }
        if (setPc && !machine_.setPc(address)) {
            emit error("Unable to set PC.");
            return;
        }
        emit status("RAM binary loaded; paused");
        publish();
    }

    void loadHex(const QByteArray& data, bool setPc) {
        try {
            const auto program = p65::parseIntelHex(std::string_view(data.constData(), static_cast<std::size_t>(data.size())));
            loadProgram(program, setPc, "Intel HEX");
        } catch (const std::invalid_argument& ex) {
            emit error(QString::fromUtf8(ex.what()));
        }
    }

    void loadSRecord(const QByteArray& data, bool setPc) {
        try {
            const auto program = p65::parseSRecord(std::string_view(data.constData(), static_cast<std::size_t>(data.size())));
            loadProgram(program, setPc, "S-record");
        } catch (const std::invalid_argument& ex) {
            emit error(QString::fromUtf8(ex.what()));
        }
    }

    void dumpRam(const QString& path) {
        dumpRamRange(path, 0, static_cast<quint16>(machine_.ramSize() - 1));
    }

    void dumpRamRange(const QString& path, quint16 first, quint16 last) {
        if (first > last || last >= machine_.ramSize()) {
            emit error("RAM range must lie within the selected board's internal RAM.");
            return;
        }
        QByteArray bytes(static_cast<qsizetype>(last - first + 1), '\0');
        for (std::uint32_t address = first; address <= last; ++address)
            bytes[static_cast<qsizetype>(address - first)] =
                static_cast<char>(*machine_.peek(static_cast<std::uint16_t>(address)));
        emit ramDump(path, bytes);
    }

    void dumpRom(const QString& path) {
        if (!loaded_) {
            emit error("Load a ROM first.");
            return;
        }
        const auto image = machine_.romImage();
        QByteArray bytes(reinterpret_cast<const char*>(image.data()), static_cast<qsizetype>(image.size()));
        emit romDump(path, bytes);
    }

signals:
    void exramContents(int bank, int active, const QString& text);
    void snapshot(const QString& registers, const QString& memory, const QString& disassembly,
                  const QVector<int>& targets, const QString& stack, const QString& picoMemory,
                  const QString& io, const QString& trace, const QString& watches,
                  const QString& videoLog, const QImage& video, const QVariantList& vias);
    void serialOutput(const QByteArray& data);
    void serialInputFailed(const QString& error);
    void ramDump(const QString& path, const QByteArray& data);
    void romDump(const QString& path, const QByteArray& data);
    void picoMemoryDump(const QString& path, const QByteArray& data);
    void traceDump(const QString& path, const QByteArray& data);
    void status(const QString& text);
    void error(const QString& text);

private:
    void loadProgram(const p65::ProgramImage& program, bool setPc, const QString& format) {
        const auto cpu = machine_.registers();
        if (setPc && (cpu.halted || cpu.waiting)) {
            emit error("Reset the CPU before setting PC while it is in STP or WAI.");
            return;
        }
        for (const auto& segment : program.segments) {
            if (static_cast<std::size_t>(segment.address) + segment.bytes.size() > machine_.ramSize()) {
                emit error(format + " data must fit within the selected board's internal RAM.");
                return;
            }
        }
        running_ = false;
        for (const auto& segment : program.segments) {
            if (!machine_.loadRam(segment.address, segment.bytes)) {
                emit error("Unable to write RAM.");
                return;
            }
        }
        if (setPc && !machine_.setPc(program.entry.value_or(program.segments.front().address))) {
            emit error("Unable to set PC.");
            return;
        }
        emit status(format + " loaded; paused");
        publish();
    }

    struct RegisterHistory {
        std::optional<std::uint16_t> last;
        std::optional<std::uint16_t> previous;
        void observe(std::uint16_t value) {
            if (last && *last != value) previous = last;
            last = value;
        }
    };

    void startRateMeasurement() {
        rateCycles_ = machine_.registers().cycles;
        measuredHz_.reset();
        rateClock_.start();
    }

    void tick() {
        const auto elapsed = static_cast<std::uint64_t>(clock_.nsecsElapsed());
        clock_.restart();
        if (running_) {
            pacer_.advance(elapsed);
            QElapsedTimer slice;
            slice.start();
            for (int i = 0; i < 25000 && pacer_.canStep() && !machine_.registers().halted; ++i) {
                const auto before = machine_.registers().cycles;
                const bool hit = !runUntil_ ? machine_.runStep()
                    : runUntil_->sp ? machine_.runStepUntilStack(runUntil_->address, *runUntil_->sp)
                                    : machine_.runStepUntil(runUntil_->address);
                pacer_.consume(machine_.registers().cycles - before);
                if (hit) {
                    running_ = false;
                    const auto watch = machine_.watchHit();
                    if (watch) {
                        emit status(QString("%1 $%2 = $%3; stopped after access")
                            .arg(watch->access == p65::MemoryAccess::Read ? "Read" : "Write")
                            .arg(watch->address, 4, 16, QLatin1Char('0'))
                            .arg(watch->value, 2, 16, QLatin1Char('0')).toUpper());
                    } else {
                        const auto cpu = machine_.registers();
                        const bool reached = runUntil_ && cpu.pc == runUntil_->address
                            && (!runUntil_->sp || *runUntil_->sp == cpu.sp);
                        emit status(QString(reached ? "Reached $%1" : "Breakpoint at $%1")
                                        .arg(cpu.pc, 4, 16, QLatin1Char('0')).toUpper());
                    }
                    runUntil_.reset();
                    break;
                }
                if ((i & 255) == 255 && slice.elapsed() >= 5) break;
            }
            if (running_ && machine_.registers().halted) {
                running_ = false;
                emit status("CPU stopped");
            }
            if (running_ && rateClock_.elapsed() >= 500) {
                const auto cycles = machine_.registers().cycles;
                measuredHz_ = (cycles - rateCycles_) * 1000
                    / static_cast<std::uint64_t>(rateClock_.elapsed());
                rateCycles_ = cycles;
                rateClock_.restart();
            }
        }
        if (!running_ && timer_->interval() != 4) timer_->setInterval(4);
        if (visualClock_.elapsed() < 16) return;
        visualClock_.restart();
        if (!pending_->load()) {
            std::uint8_t buffer[4096];
            const auto count = machine_.receiveSerial(buffer);
            if (count != 0)
                emit serialOutput(QByteArray(reinterpret_cast<const char*>(buffer), static_cast<qsizetype>(count)));
        }
        publish();
    }

    void publish() {
        if (pending_->exchange(true)) return;
        const auto r = machine_.registers();
        QString registers =
            QString("A   $%1       X   $%2       Y   $%3\n"
                    "PC  $%4     SP  $%5       P   $%6\n\n"
                    "N V - B D I Z C\n%7 %8 %9 %10 %11 %12 %13 %14\n\n"
                    "Cycles  %15\nInstructions  %16\nEffective  %17\nState   %18")
                .arg(r.a, 2, 16, QLatin1Char('0')).arg(r.x, 2, 16, QLatin1Char('0'))
                .arg(r.y, 2, 16, QLatin1Char('0')).arg(r.pc, 4, 16, QLatin1Char('0'))
                .arg(r.sp, 2, 16, QLatin1Char('0')).arg(r.p, 2, 16, QLatin1Char('0'))
                .arg((r.p >> 7) & 1).arg((r.p >> 6) & 1).arg((r.p >> 5) & 1)
                .arg((r.p >> 4) & 1).arg((r.p >> 3) & 1).arg((r.p >> 2) & 1)
                .arg((r.p >> 1) & 1).arg(r.p & 1).arg(r.cycles).arg(r.instructions)
                .arg(!running_ ? "paused" : measuredHz_ ? QString("%1 Hz").arg(*measuredHz_) : "measuring")
                .arg(r.halted ? "STP" : r.waiting ? "WAI" : running_ ? "running" : "paused")
                .toUpper();
        const std::array<std::uint16_t, 6> registerValues{r.a, r.x, r.y, r.pc, r.sp, r.p};
        const std::array<const char*, 6> registerNames{"A", "X", "Y", "PC", "SP", "P"};
        registers += "\n\nRegister formats (previous displayed value)\n";
        for (std::size_t i = 0; i < registerValues.size(); ++i) {
            auto& history = registerHistory_[i];
            const auto value = registerValues[i];
            history.observe(value);
            const int width = i == 3 ? 4 : 2;
            registers += QString("%1  DEC %2  BIN %3  PREV %4\n")
                .arg(QString::fromLatin1(registerNames[i]).leftJustified(2, ' '))
                .arg(value, i == 3 ? 5 : 3)
                .arg(value, width * 4, 2, QLatin1Char('0'))
                .arg(history.previous
                    ? QString("$%1").arg(*history.previous, width, 16, QLatin1Char('0')).toUpper()
                    : "--");
        }
        QString memory = "Memory (non-invasive device inspection)\n\n      ";
        for (int col = 0; col < 16; ++col)
            memory += QString("%1 ").arg(col, 2, 16, QLatin1Char('0')).toUpper();
        memory += "\n";
        for (int row = 0; row < 16; ++row) {
            const auto rowAddress = static_cast<std::uint32_t>(memoryBase_) + row * 16;
            memory += rowAddress <= 0xffff
                ? QString("%1  ").arg(rowAddress, 4, 16, QLatin1Char('0')).toUpper()
                : "----  ";
            QString ascii;
            for (int col = 0; col < 16; ++col) {
                const auto address = rowAddress + col;
                const auto value = address <= 0xffff
                    ? machine_.peek(static_cast<std::uint16_t>(address))
                    : std::nullopt;
                memory += value ? QString("%1 ").arg(*value, 2, 16, QLatin1Char('0')).toUpper() : "-- ";
                ascii += !value ? QChar('?') : *value >= 0x20 && *value <= 0x7e
                    ? QChar(*value) : QChar('.');
            }
            memory += " |" + ascii + "|\n";
        }
        QString disassembly = "    Address  Bytes     Instruction\n";
        QVector<int> targets;
        auto cursor = followPc_ ? r.pc : disassemblyBase_;
        for (int row = 0; row < 16; ++row) {
            const auto instruction = p65::disassemble(machine_, cursor);
            targets.append(instruction.target ? *instruction.target : -1);
            QString bytes;
            for (unsigned i = 0; i < instruction.length; ++i)
                bytes += instruction.bytes[i]
                    ? QString("%1 ").arg(*instruction.bytes[i], 2, 16, QLatin1Char('0')).toUpper()
                    : "?? ";
            disassembly += QString("%1   %2     %3%4 %5\n")
                .arg(cursor == r.pc ? ">" : " ")
                .arg(cursor, 4, 16, QLatin1Char('0'))
                .arg(bytes.leftJustified(10, ' '))
                .arg(QString::fromStdString(instruction.mnemonic).leftJustified(4, ' '))
                .arg(QString::fromStdString(instruction.operand)).toUpper();
            cursor = static_cast<quint16>(cursor + instruction.length);
        }
        QString stack = QString("SP $%1 (brackets mark $01SP)\n\n")
                            .arg(r.sp, 2, 16, QLatin1Char('0')).toUpper();
        for (int row = 0; row < 16; ++row) {
            stack += QString("%1  ").arg(0x100 + row * 16, 4, 16, QLatin1Char('0')).toUpper();
            for (int col = 0; col < 16; ++col) {
                const auto offset = row * 16 + col;
                const auto value = machine_.peek(static_cast<std::uint16_t>(0x100 + offset));
                const QString data = value ? QString("%1").arg(*value, 2, 16, QLatin1Char('0')).toUpper() : "??";
                stack += offset == r.sp ? "[" + data + "]" : " " + data + " ";
            }
            stack += "\n";
        }
        const auto videoMemory = machine_.videoMemory();
        QString picoMemory = "PicoVGA memory (1000 cells, row-major)\n";
        for (std::size_t offset = 0; offset < videoMemory.characters.size(); offset += 16) {
            QString characters;
            QString attributes;
            for (std::size_t col = 0; col < 16 && offset + col < videoMemory.characters.size(); ++col) {
                characters += QString("%1 ").arg(videoMemory.characters[offset + col], 2, 16, QLatin1Char('0')).toUpper();
                attributes += QString("%1 ").arg(videoMemory.attributes[offset + col], 2, 16, QLatin1Char('0')).toUpper();
            }
            const auto address = QString("%1").arg(offset, 4, 16, QLatin1Char('0')).toUpper();
            picoMemory += address + " CHAR " + characters + "\n";
            picoMemory += address + " ATTR " + attributes + "\n";
        }
        QString io = "Non-invasive register inspection\n\n";
        const auto appendRegister = [this, &io](const char* name, std::uint16_t address) {
            const auto value = machine_.peek(address);
            io += QString("$%1  %2 %3\n")
                .arg(address, 4, 16, QLatin1Char('0'))
                .arg(QString::fromLatin1(name).leftJustified(16, ' '))
                .arg(value ? QString("%1").arg(*value, 2, 16, QLatin1Char('0')) : "--").toUpper();
        };
        const std::array<const char*, 16> viaRegisters{
            "ORB", "ORA", "DDRB", "DDRA", "T1 counter low", "T1 counter high",
            "T1 latch low", "T1 latch high", "T2 counter low", "T2 counter high",
            "Shift register", "ACR", "PCR", "IFR", "IER", "ORA no handshake"};
        const std::array<const char*, 8> picoRegisters{
            "Status", "Address low", "Address high", "Memory data",
            "Cursor X", "Cursor Y", "Color", "Control"};
        const auto appendVia = [&](const char* title, std::uint16_t base) {
            io += QString::fromLatin1(title) + "\n";
            for (std::uint16_t i = 0; i < viaRegisters.size(); ++i)
                appendRegister(viaRegisters[i], static_cast<std::uint16_t>(base + i));
            io += "\n";
        };
        const auto appendPico = [&](std::uint16_t base) {
            io += "PicoVGA\n";
            for (std::uint16_t i = 0; i < picoRegisters.size(); ++i)
                appendRegister(picoRegisters[i], static_cast<std::uint16_t>(base + i));
        };
        if (machine_.boardRevision() == p65::BoardRevision::V10_2_1) {
            appendVia("VIA1 / IC18 (NMI)", 0xcc00);
            appendVia("VIA2 / IC16 (IRQ1)", 0xcc80);
            io += "ACIA / IC19\n";
            appendRegister("RX data", 0xc800);
            appendRegister("Status", 0xc801);
            appendRegister("Command", 0xc802);
            appendRegister("Control", 0xc803);
            io += "\nPicoVGA / DEV2\n";
            appendPico(0xcf00);
            io += "\nIRQ latch\n";
            appendRegister("Encoded IRQ", 0xc480);
        } else {
            const auto galName = machine_.galConfigName();
            io += QString("GAL22V10 configuration: %1\n\n")
                .arg(QString::fromUtf8(galName.data(), static_cast<qsizetype>(galName.size())));
            if (const auto base = machine_.ioBase()) {
                const auto& map = machine_.ioDeviceMap();
                if (map.viaSlot) {
                    appendVia("Onboard VIA / IRQ1", static_cast<std::uint16_t>(
                        *base + *map.viaSlot * 16));
                } else {
                    io += "Onboard VIA / IRQ1 not mapped\n\n";
                }
                if (map.aciaSlot) {
                    const auto aciaBase = static_cast<std::uint16_t>(*base + *map.aciaSlot * 16);
                    io += "ACIA / IC19\n";
                    appendRegister("RX data", aciaBase);
                    appendRegister("Status", static_cast<std::uint16_t>(aciaBase + 1));
                    appendRegister("Command", static_cast<std::uint16_t>(aciaBase + 2));
                    appendRegister("Control", static_cast<std::uint16_t>(aciaBase + 3));
                } else {
                    io += "ACIA / IC19 not mapped\n";
                }
                if (const auto slot = machine_.picoVgaSlot()) {
                    if (const auto picoBase = machine_.picoVgaBase()) {
                        const auto address = QString("%1").arg(*picoBase, 4, 16, QLatin1Char('0')).toUpper();
                        io += QString("\nPicoVGA / CS%1 at $%2\n").arg(*slot).arg(address);
                        appendPico(*picoBase);
                    } else {
                        io += QString("\nPicoVGA / CS%1 is not selected by the GAL\n").arg(*slot);
                    }
                } else {
                    io += "\nPicoVGA not assigned to a chip select\n";
                }
                if (map.irqLatchSlot) {
                    const auto irqBase = static_cast<std::uint16_t>(*base + *map.irqLatchSlot * 16);
                    io += "\nIRQ latch\n";
                    appendRegister("Encoded IRQ", irqBase);
                } else {
                    io += "\nIRQ latch not mapped\n";
                }
            } else {
                io += "GAL does not select an unconflicted I/O page.\n";
            }
        }
        QString trace = "Latest 256 instructions (registers after execution)\n"
                        "Cycles       PC   Op A  X  Y  SP P\n";
        for (const auto& entry : machine_.trace(256)) {
            trace += QString("%1  %2 %3 %4 %5 %6 %7 %8\n")
                .arg(entry.cycles, 11)
                .arg(entry.pc, 4, 16, QLatin1Char('0'))
                .arg(entry.opcode, 2, 16, QLatin1Char('0'))
                .arg(entry.a, 2, 16, QLatin1Char('0'))
                .arg(entry.x, 2, 16, QLatin1Char('0'))
                .arg(entry.y, 2, 16, QLatin1Char('0'))
                .arg(entry.sp, 2, 16, QLatin1Char('0'))
                .arg(entry.p, 2, 16, QLatin1Char('0')).toUpper();
        }
        QString watches = "Address  Byte\n";
        for (const auto address : watches_) {
            const auto value = machine_.peek(address);
            watches += QString("$%1    %2\n")
                .arg(address, 4, 16, QLatin1Char('0'))
                .arg(value ? QString("$%1").arg(*value, 2, 16, QLatin1Char('0')) : "--").toUpper();
        }
        QString videoLog = "Latest 256 CPU writes (cycle at instruction start)\n"
                           "Cycle        Address  Register     Byte\n";
        const std::array<const char*, 8> videoRegisters{
            "DATA", "ADDR_LO", "ADDR_HI", "MEM_DATA", "CURSOR_X", "CURSOR_Y", "COLOR", "CONTROL"};
        for (const auto& entry : machine_.videoLog(256)) {
            videoLog += QString("%1  $%2    %3 $%4\n")
                .arg(entry.cycles, 11)
                .arg(entry.address, 4, 16, QLatin1Char('0'))
                .arg(QString::fromLatin1(videoRegisters[entry.address & 7]).leftJustified(12, ' '))
                .arg(entry.value, 2, 16, QLatin1Char('0')).toUpper();
        }
        const auto commands = machine_.spriteLog(p65::Machine::spriteLogCapacity);
        std::array<unsigned, 4> commandCounts{};
        unsigned invalidCommands = 0;
        for (const auto& command : commands) {
            if (command.status != p65::SpriteStatus::Applied) ++invalidCommands;
            if (command.opcode >= 1 && command.opcode <= 3) ++commandCounts[command.opcode];
        }
        videoLog += QString("\nSprite commands retained: upload %1, move %2, multicolor %3, rejected %4\n"
                            "Latest 64 completions (cycle at final byte's instruction start)\n")
            .arg(commandCounts[1]).arg(commandCounts[2]).arg(commandCounts[3]).arg(invalidCommands);
        const auto firstCommand = commands.size() > 64 ? commands.size() - 64 : 0;
        for (std::size_t i = firstCommand; i < commands.size(); ++i) {
            const auto& command = commands[i];
            videoLog += QString("%1  opcode $%2 ").arg(command.cycles, 11)
                .arg(command.opcode, 2, 16, QLatin1Char('0')).toUpper();
            if (command.status == p65::SpriteStatus::UnknownOpcode) {
                videoLog += "unknown opcode\n";
                continue;
            }
            videoLog += QString("sprite %1 x %2 y %3 enable $%4")
                .arg(command.sprite).arg(command.x).arg(command.y)
                .arg(command.visible, 2, 16, QLatin1Char('0')).toUpper();
            if (command.opcode == 1)
                videoLog += QString(" color $%1").arg(command.color, 2, 16, QLatin1Char('0')).toUpper();
            videoLog += command.status == p65::SpriteStatus::Applied ? " applied by model\n" : " invalid parameters\n";
            if (command.bitmapLength != 0) {
                videoLog += "  Bitmap:";
                for (std::size_t n = 0; n < command.bitmapLength; ++n)
                    videoLog += QString(" %1").arg(command.bitmap[n], 2, 16, QLatin1Char('0')).toUpper();
                videoLog += "\n";
            }
        }
        QImage image(320, 240, QImage::Format_RGB32);
        auto* pixels = reinterpret_cast<std::uint32_t*>(image.bits());
        machine_.renderVideo(std::span(pixels, 320 * 240));
        for (int i = 0; i < 320 * 240; ++i) pixels[i] |= 0xff000000;
        QVariantList vias;
        const bool v11 = p65::isV11Revision(machine_.boardRevision());
        std::optional<std::uint16_t> viaBase;
        if (v11 && machine_.ioDeviceMap().viaSlot) {
            if (const auto base = machine_.ioBase())
                viaBase = static_cast<std::uint16_t>(
                    *base + *machine_.ioDeviceMap().viaSlot * 16);
        }
        if (!v11 || viaBase) {
            for (int id = v11 ? 1 : 0; id < 2; ++id) {
                const auto via = machine_.via(static_cast<p65::ViaId>(id));
                const unsigned int base = v11 ? *viaBase : id == 0 ? 0xcc00u : 0xcc80u;
                QVariantMap state;
                state["id"] = id;
                state["title"] = v11 ? "VIA / IRQ1" : id == 0 ? "VIA1 / IC18 · NMI" : "VIA2 / IC16 · IRQ1";
                state["base"] = base;
                state["ddra"] = via.ddra;
                state["ddrb"] = via.ddrb;
                state["portA"] = via.portA();
                state["portB"] = via.portB();
                state["inputA"] = via.portAInput();
                state["inputB"] = via.portBInput();
                state["ca2Output"] = via.ca2OutputEnabled();
                state["cb2Output"] = via.cb2OutputEnabled();
                state["ca1"] = via.ca1Pin();
                state["ca2"] = via.ca2Pin();
                state["cb1"] = via.cb1Pin();
                state["cb2"] = via.cb2Pin();
                vias.push_back(state);
            }
        }
        emit snapshot(registers, memory, disassembly, targets, stack, picoMemory, io, trace,
                      watches, videoLog, image, vias);
    }

    p65::Machine machine_;
    std::shared_ptr<std::atomic_bool> pending_;
    p65::CyclePacer pacer_;
    QElapsedTimer clock_;
    QElapsedTimer visualClock_;
    QElapsedTimer rateClock_;
    std::uint64_t rateCycles_ = 0;
    std::optional<std::uint64_t> measuredHz_;
    QTimer* timer_ = nullptr;
    bool loaded_ = false;
    bool running_ = false;
    struct RunTarget { quint16 address; std::optional<quint8> sp; };
    std::optional<RunTarget> runUntil_;
    std::array<RegisterHistory, 6> registerHistory_;
    quint16 memoryBase_ = 0;
    quint16 disassemblyBase_ = 0;
    bool followPc_ = true;
    std::set<quint16> watches_;
};

class VideoWindow : public QWidget {
public:
    VideoWindow() {
        setObjectName("picoVideo");
        setWindowTitle("Project65 — PicoVGA");
        resize(640, 480);
        auto* fullscreen = new QShortcut(QKeySequence(Qt::Key_F11), this);
        connect(fullscreen, &QShortcut::activated, this, [this] { toggleFullScreen(); });
        auto* escape = new QShortcut(QKeySequence(Qt::Key_Escape), this);
        connect(escape, &QShortcut::activated, this, [this] {
            if (isFullScreen()) showNormal();
        });
    }
    void setFrame(const QImage& frame) { frame_ = frame; update(); }
    void setIntegerScaling(bool enabled) { integerScaling_ = enabled; update(); }
    void setSmoothScaling(bool enabled) { smoothScaling_ = enabled; update(); }
    void setAlwaysOnTop(bool enabled) {
        const bool visible = isVisible();
        const auto state = windowState();
        const auto previousGeometry = geometry();
        setWindowFlag(Qt::WindowStaysOnTopHint, enabled);
        if (!(state & (Qt::WindowFullScreen | Qt::WindowMaximized | Qt::WindowMinimized)))
            setGeometry(previousGeometry);
        setWindowState(state);
        if (visible) show();
    }
    static QRectF frameRect(const QSize& frame, const QSize& viewport, qreal deviceRatio, bool integerScaling) {
        if (frame.isEmpty() || viewport.isEmpty() || deviceRatio <= 0) return {};
        qreal scale = std::min(qreal(viewport.width()) / frame.width(),
                               qreal(viewport.height()) / frame.height());
        if (integerScaling) {
            const qreal physicalScale = std::floor(scale * deviceRatio);
            if (physicalScale >= 1) {
                const QSizeF size(frame.width() * physicalScale / deviceRatio,
                                  frame.height() * physicalScale / deviceRatio);
                return QRectF(std::floor((viewport.width() * deviceRatio - frame.width() * physicalScale) / 2) / deviceRatio,
                              std::floor((viewport.height() * deviceRatio - frame.height() * physicalScale) / 2) / deviceRatio,
                              size.width(), size.height());
            }
        }
        const QSizeF size(frame.width() * scale, frame.height() * scale);
        return QRectF((viewport.width() - size.width()) / 2,
                      (viewport.height() - size.height()) / 2, size.width(), size.height());
    }
    void toggleFullScreen() {
        if (isFullScreen()) showNormal();
        else showFullScreen();
    }
    bool saveFrame(const QString& path, QString& error) const {
        if (frame_.isNull()) {
            error = "No video frame is available yet.";
            return false;
        }
        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly)) {
            error = file.errorString();
            return false;
        }
        if (!frame_.save(&file, "PNG")) {
            error = "Unable to encode the video frame as PNG.";
            return false;
        }
        if (!file.commit()) {
            error = file.errorString();
            return false;
        }
        return true;
    }
protected:
    void paintEvent(QPaintEvent*) override {
        QPainter painter(this);
        painter.fillRect(rect(), Qt::black);
        if (frame_.isNull()) return;
        const auto target = frameRect(frame_.size(), size(), devicePixelRatioF(), integerScaling_);
        painter.setRenderHint(QPainter::SmoothPixmapTransform, smoothScaling_);
        painter.drawImage(target, frame_);
    }
private:
    QImage frame_;
    bool integerScaling_ = false;
    bool smoothScaling_ = false;
};

class MainWindow : public QMainWindow {
    Q_OBJECT
public:
    explicit MainWindow(QSettings::Format settingsFormat = QSettings::NativeFormat)
        : settings_(settingsFormat, QSettings::UserScope, "Project65", "EmulatorDebugStudio") {
        setWindowTitle("Project65 — Emulator & Debug Studio");
        resize(1100, 680);
        setDockNestingEnabled(true);
        auto* central = new QLabel("Project65\nW65C02 · BigBoard\n\nSelect a board and load its ROM.");
        central->setAlignment(Qt::AlignCenter);
        setCentralWidget(central);

        registers_ = panel("CPU registers", Qt::RightDockWidgetArea);
        registers_->setObjectName("registers");
        auto* memoryDock = new QDockWidget("Memory", this);
        memoryDock->setObjectName("Memory");
        auto* memoryWidget = new QWidget;
        auto* memoryLayout = new QVBoxLayout(memoryWidget);
        auto* memoryControls = new QWidget;
        auto* controlsLayout = new QHBoxLayout(memoryControls);
        controlsLayout->setContentsMargins(0, 0, 0, 0);
        auto* address = new QLineEdit("0000");
        address->setPlaceholderText("Hex address");
        address->setMaximumWidth(110);
        auto* go = new QPushButton("Go");
        auto* edit = new QPushButton("Edit RAM byte");
        auto* dump = new QPushButton("Save RAM");
        controlsLayout->addWidget(new QLabel("Address"));
        controlsLayout->addWidget(address);
        controlsLayout->addWidget(go);
        controlsLayout->addWidget(edit);
        controlsLayout->addWidget(dump);
        controlsLayout->addStretch();
        memory_ = new QPlainTextEdit;
        memory_->setReadOnly(true);
        memory_->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        memory_->setObjectName("memory");
        memoryLayout->setContentsMargins(0, 0, 0, 0);
        memoryLayout->addWidget(memoryControls);
        memoryLayout->addWidget(memory_);
        memoryDock->setWidget(memoryWidget);
        addDockWidget(Qt::BottomDockWidgetArea, memoryDock);
        auto* disassemblyDock = new QDockWidget("Disassembly", this);
        disassemblyDock->setObjectName("Disassembly");
        auto* disassemblyWidget = new QWidget;
        auto* disassemblyLayout = new QVBoxLayout(disassemblyWidget);
        auto* disassemblyControls = new QHBoxLayout;
        auto* disassemblyAddress = new QLineEdit("E000");
        disassemblyAddress->setMaximumWidth(110);
        disassemblyAddress->setObjectName("disassemblyAddress");
        auto* disassemblyGo = new QPushButton("Go");
        disassemblyGo->setObjectName("disassemblyGo");
        auto* disassemblyTarget = new QPushButton("Go to target");
        disassemblyTarget->setObjectName("disassemblyTarget");
        auto* runToCursor = new QPushButton("Run to cursor");
        runToCursor->setObjectName("runToCursor");
        auto* followPc = new QCheckBox("Follow PC");
        followPc->setObjectName("followPc");
        followPc->setChecked(true);
        disassemblyControls->addWidget(new QLabel("Address"));
        disassemblyControls->addWidget(disassemblyAddress);
        disassemblyControls->addWidget(disassemblyGo);
        disassemblyControls->addWidget(disassemblyTarget);
        disassemblyControls->addWidget(runToCursor);
        disassemblyControls->addWidget(followPc);
        disassemblyControls->addStretch();
        disassembly_ = new QPlainTextEdit;
        disassembly_->setObjectName("disassembly");
        disassembly_->setReadOnly(true);
        disassembly_->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        disassemblyLayout->addLayout(disassemblyControls);
        disassemblyLayout->addWidget(disassembly_);
        disassemblyDock->setWidget(disassemblyWidget);
        addDockWidget(Qt::BottomDockWidgetArea, disassemblyDock);
        tabifyDockWidget(memoryDock, disassemblyDock);
        stack_ = panel("Stack", Qt::BottomDockWidgetArea);
        stack_->setObjectName("stack");
        tabifyDockWidget(disassemblyDock, findChild<QDockWidget*>("Stack"));
        picoMemory_ = panel("PicoVGA memory", Qt::BottomDockWidgetArea);
        picoMemory_->setObjectName("picoMemory");
        tabifyDockWidget(disassemblyDock, findChild<QDockWidget*>("PicoVGA memory"));
        auto* videoLogDock = new QDockWidget("PicoVGA writes", this);
        videoLogDock->setObjectName("PicoVGA writes");
        auto* videoLogWidget = new QWidget;
        auto* videoLogLayout = new QVBoxLayout(videoLogWidget);
        auto* videoLogEnabled = new QCheckBox("Record PicoVGA writes");
        videoLogEnabled->setObjectName("videoLogEnabled");
        auto* videoLogClear = new QPushButton("Clear");
        videoLogClear->setObjectName("videoLogClear");
        videoLog_ = new QPlainTextEdit;
        videoLog_->setObjectName("videoLog");
        videoLog_->setReadOnly(true);
        videoLog_->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        videoLogLayout->addWidget(videoLogEnabled);
        videoLogLayout->addWidget(videoLogClear);
        videoLogLayout->addWidget(videoLog_);
        videoLogDock->setWidget(videoLogWidget);
        addDockWidget(Qt::BottomDockWidgetArea, videoLogDock);
        tabifyDockWidget(disassemblyDock, videoLogDock);
        io_ = panel("I/O registers", Qt::BottomDockWidgetArea);
        io_->setObjectName("ioRegisters");
        tabifyDockWidget(disassemblyDock, findChild<QDockWidget*>("I/O registers"));
        auto* viaDock = new QDockWidget("VIA pinout", this);
        viaDock->setObjectName("viaPinoutDock");
        viaPinout_ = new ViaPinout(viaDock);
        viaDock->setWidget(viaPinout_);
        addDockWidget(Qt::BottomDockWidgetArea, viaDock);
        tabifyDockWidget(disassemblyDock, viaDock);
        disassemblyDock->raise();
        auto* serialDock = new QDockWidget("ACIA serial", this);
        serialDock->setObjectName("ACIA serial");
        auto* serialWidget = new QWidget;
        auto* serialLayout = new QVBoxLayout(serialWidget);
        serialLayout->setContentsMargins(0, 0, 0, 0);
        auto* uploader = new Uploader;
        uploader->setObjectName("uploader");
        serialLayout->addWidget(uploader);
        auto* openTerminal = new QPushButton("Open terminal");
        openTerminal->setObjectName("openTerminal");
        serialLayout->addWidget(openTerminal);
        serialLayout->addStretch();
        serialDock->setWidget(serialWidget);
        addDockWidget(Qt::LeftDockWidgetArea, serialDock);

        terminal_ = new QWidget(this, Qt::Window);
        terminal_->setObjectName("serialTerminal");
        terminal_->setWindowTitle("Project65 — Serial terminal");
        terminal_->resize(900, 600);
        terminal_->setMinimumSize(420, 240);
        auto* terminalLayout = new QVBoxLayout(terminal_);
        auto* terminalTools = new QHBoxLayout;
        auto* target = new QLabel;
        target->setObjectName("terminalTarget");
        auto* targetSelector = uploader->findChild<QComboBox*>("uploadTarget");
        const auto updateTarget = [target](const QString& name) { target->setText("Target: " + name); };
        updateTarget(targetSelector->currentText());
        connect(targetSelector, &QComboBox::currentTextChanged, target, updateTarget);
        terminalTools->addWidget(target);
        terminalTools->addStretch();
        terminalTools->addWidget(new QLabel("Encoding"));
        auto* serialEncoding = new QComboBox;
        serialEncoding->setObjectName("serialEncoding");
        serialEncoding->addItems({"Latin-1", "UTF-8"});
        serialEncoding->setToolTip("Use UTF-8 only when the connected system supports it.");
        terminalTools->addWidget(serialEncoding);
        auto* clearSerial = new QPushButton("Clear");
        clearSerial->setObjectName("clearTerminal");
        auto* smallerSerial = new QPushButton("A−");
        auto* largerSerial = new QPushButton("A+");
        auto* autoScroll = new QCheckBox("Auto-scroll");
        autoScroll->setObjectName("serialAutoScroll");
        autoScroll->setChecked(true);
        terminalTools->addWidget(clearSerial);
        terminalTools->addWidget(smallerSerial);
        terminalTools->addWidget(largerSerial);
        terminalTools->addWidget(autoScroll);
        terminalLayout->addLayout(terminalTools);
        auto* serialEntry = new SerialEntry;
        serialEntry->setObjectName("serialEntry");
        serialEntry->setMaxLength(4096);
        serialEntry->setPlaceholderText("Send a line to ACIA");
        auto* serialLog = new SerialLog(serialEntry);
        serialLog->setObjectName("serialLog");
        serialLog->setReadOnly(true);
        auto terminalFont = QFontDatabase::systemFont(QFontDatabase::FixedFont);
        terminalFont.setPointSize(11);
        serialLog->setFont(terminalFont);
        serialLog->setPlaceholderText("Click here to type into the selected target.");
        serialLog->document()->setMaximumBlockCount(2000);
        auto* terminalStack = new QStackedWidget(terminal_);
        terminalStack->addWidget(serialLog);
        auto* serialScreen = new SerialLog(serialEntry);
        serialScreen->setObjectName("serialScreen");
        serialScreen->setReadOnly(true);
        serialScreen->setLineWrapMode(QPlainTextEdit::NoWrap);
        serialScreen->setFont(terminalFont);
        serialScreen->setStyleSheet("background:#000;");
        serialScreen->setCursorWidth(0);
        serialScreen->setRaw(true);
        terminalStack->addWidget(serialScreen);
        terminalLayout->addWidget(terminalStack, 1);
        auto* leaveAnsi = new QPushButton("Return to serial transcript");
        leaveAnsi->setObjectName("leaveAnsiTerminal");
        terminalTools->addWidget(leaveAnsi);
        leaveAnsi->hide();
        auto ansi = std::make_shared<studio2::SerialTerminal>();
        auto* rawSerial = new QCheckBox("Send keys immediately");
        rawSerial->setObjectName("rawSerial");
        rawSerial->setToolTip("Type directly in the terminal. Turn this off to edit a line before sending it.");
        rawSerial->setChecked(true);
        serialEntry->setRaw(true);
        serialLog->setRaw(true);
        serialEntry->hide();
        terminalLayout->addWidget(rawSerial);
        terminalLayout->addWidget(serialEntry);
        auto* terminalStatus = new QLabel;
        terminalStatus->setWordWrap(true);
        terminalStatus->setObjectName("terminalStatus");
        terminalLayout->addWidget(terminalStatus);
        struct TerminalTextState {
            QStringDecoder decoder{QStringDecoder::Utf8};
            bool previousCr = false;
            bool reportedInvalidUtf8 = false;
            void reset() {
                decoder.resetState();
                previousCr = false;
                reportedInvalidUtf8 = false;
            }
        };
        auto terminalTextState = std::make_shared<TerminalTextState>();
        const auto leaveScreen = [ansi, terminalStack, serialLog, serialEntry, rawSerial, leaveAnsi] {
            ansi->leave();
            serialEntry->setAnsi(false);
            terminalStack->setCurrentWidget(serialLog);
            leaveAnsi->hide();
            rawSerial->setEnabled(true);
            serialEntry->setVisible(!rawSerial->isChecked());
        };
        connect(leaveAnsi, &QPushButton::clicked, this, [leaveScreen, serialLog] {
            leaveScreen();
            serialLog->setFocus();
        });
        connect(targetSelector, &QComboBox::currentIndexChanged, this, [leaveScreen] { leaveScreen(); });
        connect(smallerSerial, &QPushButton::clicked, serialScreen, [serialScreen] { serialScreen->zoomOut(); });
        connect(largerSerial, &QPushButton::clicked, serialScreen, [serialScreen] { serialScreen->zoomIn(); });
        connect(serialEncoding, &QComboBox::currentIndexChanged, this,
                [serialEntry, terminalTextState, terminalStatus](int index) {
            serialEntry->setUtf8(index == 1);
            terminalTextState->reset();
            terminalStatus->clear();
        });
        connect(targetSelector, &QComboBox::currentIndexChanged, this,
                [terminalTextState] { terminalTextState->reset(); });
        connect(clearSerial, &QPushButton::clicked, this, [terminalTextState, leaveScreen] { terminalTextState->reset(); leaveScreen(); });
        connect(clearSerial, &QPushButton::clicked, serialLog, &QPlainTextEdit::clear);
        connect(smallerSerial, &QPushButton::clicked, serialLog, [serialLog] { serialLog->zoomOut(); });
        connect(largerSerial, &QPushButton::clicked, serialLog, [serialLog] { serialLog->zoomIn(); });
        connect(autoScroll, &QCheckBox::toggled, serialLog, [serialLog](bool enabled) {
            if (enabled) serialLog->verticalScrollBar()->setValue(serialLog->verticalScrollBar()->maximum());
        });
        const auto showTerminal = [this, serialLog, serialEntry, rawSerial, serialScreen, ansi] {
            terminal_->show();
            terminal_->raise();
            terminal_->activateWindow();
            (ansi->active() ? static_cast<QWidget*>(serialScreen) : rawSerial->isChecked() ? static_cast<QWidget*>(serialLog) : static_cast<QWidget*>(serialEntry))->setFocus();
        };
        connect(openTerminal, &QPushButton::clicked, this, showTerminal);
        auto* breakpointDock = new QDockWidget("Execution breakpoints", this);
        breakpointDock->setObjectName("Execution breakpoints");
        auto* breakpointWidget = new QWidget;
        auto* breakpointLayout = new QVBoxLayout(breakpointWidget);
        auto* breakpointAddress = new QLineEdit;
        breakpointAddress->setPlaceholderText("Hex address");
        auto* breakpointList = new QListWidget;
        auto* breakpointAdd = new QPushButton("Add");
        auto* breakpointRemove = new QPushButton("Remove selected");
        breakpointLayout->addWidget(breakpointAddress);
        breakpointLayout->addWidget(breakpointList);
        breakpointLayout->addWidget(breakpointAdd);
        breakpointLayout->addWidget(breakpointRemove);
        breakpointDock->setWidget(breakpointWidget);
        addDockWidget(Qt::RightDockWidgetArea, breakpointDock);
        auto* cpuDock = findChild<QDockWidget*>("CPU registers");
        tabifyDockWidget(cpuDock, breakpointDock);
        auto* accessDock = new QDockWidget("Memory breakpoints", this);
        accessDock->setObjectName("Memory breakpoints");
        auto* accessWidget = new QWidget;
        auto* accessLayout = new QVBoxLayout(accessWidget);
        auto* accessAddress = new QLineEdit;
        accessAddress->setObjectName("accessAddress");
        accessAddress->setPlaceholderText("First hex address");
        auto* accessEnd = new QLineEdit;
        accessEnd->setObjectName("accessEnd");
        accessEnd->setPlaceholderText("Last hex address (optional)");
        auto* accessType = new QComboBox;
        accessType->setObjectName("accessType");
        accessType->addItem("Read", 1);
        accessType->addItem("Write", 2);
        accessType->addItem("Read or write", 3);
        auto* accessList = new QListWidget;
        accessList->setObjectName("accessList");
        auto* accessAdd = new QPushButton("Add or update");
        accessAdd->setObjectName("accessAdd");
        auto* accessRemove = new QPushButton("Remove selected");
        accessRemove->setObjectName("accessRemove");
        accessLayout->addWidget(accessAddress);
        accessLayout->addWidget(accessEnd);
        accessLayout->addWidget(accessType);
        accessLayout->addWidget(accessList);
        accessLayout->addWidget(accessAdd);
        accessLayout->addWidget(accessRemove);
        accessDock->setWidget(accessWidget);
        addDockWidget(Qt::RightDockWidgetArea, accessDock);
        tabifyDockWidget(cpuDock, accessDock);
        auto* watchDock = new QDockWidget("Watch bytes", this);
        watchDock->setObjectName("Watch bytes");
        auto* watchWidget = new QWidget;
        auto* watchLayout = new QVBoxLayout(watchWidget);
        auto* watchAddress = new QLineEdit;
        watchAddress->setObjectName("watchAddress");
        watchAddress->setPlaceholderText("Hex address");
        auto* watchAdd = new QPushButton("Add");
        watchAdd->setObjectName("watchAdd");
        auto* watchRemove = new QPushButton("Remove");
        watchRemove->setObjectName("watchRemove");
        watches_ = new QPlainTextEdit;
        watches_->setObjectName("watches");
        watches_->setReadOnly(true);
        watches_->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        watchLayout->addWidget(watchAddress);
        watchLayout->addWidget(watchAdd);
        watchLayout->addWidget(watchRemove);
        watchLayout->addWidget(watches_);
        watchDock->setWidget(watchWidget);
        addDockWidget(Qt::RightDockWidgetArea, watchDock);
        tabifyDockWidget(cpuDock, watchDock);
        trace_ = panel("Instruction trace", Qt::RightDockWidgetArea);
        trace_->setObjectName("trace");
        tabifyDockWidget(cpuDock, findChild<QDockWidget*>("Instruction trace"));
        cpuDock->raise();
        auto* toolbar = addToolBar("Emulation");
        toolbar->setMovable(false);
        auto* open = toolbar->addAction("Open ROM");
        auto* loadRam = toolbar->addAction("Load RAM");
        auto* run = toolbar->addAction("Run");
        auto* pause = toolbar->addAction("Pause");
        auto* step = toolbar->addAction("Step");
        auto* stepOver = toolbar->addAction("Step over");
        stepOver->setObjectName("stepOver");
        auto* reset = toolbar->addAction("Reset");
        auto* video = toolbar->addAction("PicoVGA");
        toolbar->addSeparator();
        toolbar->addWidget(new QLabel("Speed "));
        auto* speed = new QComboBox;
        speed->setObjectName("speed");
        for (const auto& option : std::initializer_list<std::pair<const char*, int>>{
                 {"0.1×", 100000}, {"0.25×", 250000}, {"0.5×", 500000}, {"1×", 1000000},
                 {"2×", 2000000}, {"4×", 4000000}, {"10×", 10000000}, {"Unlimited", 0},
                 {"Custom clock...", -1}})
            speed->addItem(QString::fromUtf8(option.first), option.second);
        speed->setCurrentIndex(3);
        toolbar->addWidget(speed);
        auto* traceEnabled = new QCheckBox("Trace");
        traceEnabled->setObjectName("traceEnabled");
        toolbar->addWidget(traceEnabled);
        auto* clearTrace = toolbar->addAction("Clear trace");
        clearTrace->setObjectName("clearTrace");
        auto* boardToolbar = addToolBar("Board");
        boardToolbar->setMovable(false);
        boardToolbar->addWidget(new QLabel("Board "));
        auto* boardProfile = new QComboBox;
        boardProfile->setObjectName("boardProfile");
        boardProfile->addItem("BigBoard 10-2-1", 0);
        boardProfile->addItem("BigBoard 11-2-1", 2);
        boardProfile->addItem("BigBoard 11-1-1", 1);
        boardToolbar->addWidget(boardProfile);
        const auto isV11 = [boardProfile] {
            return p65::isV11Revision(static_cast<p65::BoardRevision>(boardProfile->currentData().toInt()));
        };
        const auto boardRamSize = [isV11] {
            return isV11() ? 0x8000u : 0xc000u;
        };
        const auto sendBoardSettings = [this, boardProfile] {
            const int revision = boardProfile->currentData().toInt();
            emit boardSettingsRequested(revision, ioSlots_[0], ioSlots_[1],
                ioSlots_[2], ioSlots_[3]);
        };
        connect(boardProfile, &QComboBox::currentIndexChanged, this,
                [sendBoardSettings](int) { sendBoardSettings(); });
        run->setObjectName("run");
        pause->setObjectName("pause");
        step->setObjectName("step");
        reset->setObjectName("reset");
        video->setObjectName("video");
        auto* fileMenu = menuBar()->addMenu("File");
        fileMenu->addAction(open);
        fileMenu->addAction(loadRam);
        auto* loadHex = fileMenu->addAction("Load Intel HEX...");
        loadHex->setObjectName("loadHex");
        auto* loadPrg = fileMenu->addAction("Load PRG...");
        auto* loadSRecord = fileMenu->addAction("Load Motorola S-record...");
        auto* importP65 = fileMenu->addAction("Import P65 into EXRAM...");
        auto* exportP65 = fileMenu->addAction("Export P65 copy / flash image...");
        const auto readP65 = [this](const QString& title) {
            const auto path = QFileDialog::getOpenFileName(this, title, {}, "P65 images (*.p65)");
            if (path.isEmpty()) return QByteArray{};
            QFile file(path);
            if (!file.open(QIODevice::ReadOnly)) {
                QMessageBox::warning(this, title, file.errorString());
                return QByteArray{};
            }
            const auto bytes = file.read(p65::Board::exramSize + 1);
            if (file.error() != QFileDevice::NoError) {
                QMessageBox::warning(this, title, file.errorString());
                return QByteArray{};
            }
            try {
                p65::parseP65({reinterpret_cast<const std::uint8_t*>(bytes.constData()),
                               static_cast<std::size_t>(bytes.size())});
                return bytes;
            } catch (const std::invalid_argument& error) {
                QMessageBox::warning(this, title, QString::fromUtf8(error.what()));
                return QByteArray{};
            }
        };
        connect(importP65, &QAction::triggered, this, [this, readP65] {
            const auto bytes = readP65("Import P65");
            if (bytes.isEmpty()) return;
            const bool jump = QMessageBox::question(this, "P65 entry",
                "Set PC to the entry for debugging? This bypasses firmware ABI checks and does not "
                "create an RTS return frame. To run with AppartusOS, use the serial uploader and XRUN.",
                QMessageBox::Yes | QMessageBox::No, QMessageBox::No) == QMessageBox::Yes;
            emit importP65Requested(bytes, jump);
        });
        connect(exportP65, &QAction::triggered, this, [this, readP65] {
            auto bytes = readP65("Select source P65");
            if (bytes.isEmpty()) return;
            QString filter = "P65 for SD (*.p65)";
            const auto path = QFileDialog::getSaveFileName(this, "Export P65", {},
                "P65 for SD (*.p65);;512 KiB flash binary (*.bin)", &filter);
            if (path.isEmpty()) return;
            if (filter.startsWith("512")) bytes = bytes.leftJustified(p65::Board::exramSize, '\xff');
            saveBytes(path, bytes, "P65");
        });
        auto* exportTrace = fileMenu->addAction("Save instruction trace...");
        auto* exportDisassembly = fileMenu->addAction("Save visible disassembly...");
        auto* exportRamRange = fileMenu->addAction("Save RAM range...");
        auto* exportRom = fileMenu->addAction("Save ROM...");
        auto* quit = fileMenu->addAction("Quit");
        connect(quit, &QAction::triggered, this, &QWidget::close);
        auto* boardMenu = menuBar()->addMenu("Board");
        auto* enableExram = boardMenu->addAction("Attach EXRAM");
        auto* detachExram = boardMenu->addAction("Detach EXRAM");
        auto* inspectExram = boardMenu->addAction("Inspect EXRAM bank...");
        auto* bankBreakpoint = boardMenu->addAction("Set EXRAM bank breakpoint...");
        auto* attachFlash = boardMenu->addAction("Attach EE0 flash image...");
        auto* detachFlash = boardMenu->addAction("Detach EE0 flash");
        connect(attachFlash, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "EE0 SPI flash image (V11 board)",
                settings_.value("storage/ee0Image", "ee0.bin").toString(),
                "Flash image (*.bin);;All files (*)", nullptr, QFileDialog::DontConfirmOverwrite);
            if (path.isEmpty()) return;
            settings_.setValue("storage/ee0Image", path);
            emit ee0Requested(path);
        });
        connect(detachFlash, &QAction::triggered, this, [this] {
            settings_.remove("storage/ee0Image");
            emit ee0Requested({});
        });
        connect(enableExram, &QAction::triggered, this, [this] { emit exramRequested(true); });
        connect(detachExram, &QAction::triggered, this, [this] { emit exramRequested(false); });
        connect(inspectExram, &QAction::triggered, this, [this] {
            bool ok = false;
            const int bank = QInputDialog::getInt(this, "Inspect EXRAM", "Bank (0–31)", 0, 0, 31, 1, &ok);
            if (ok) emit inspectExramRequested(bank);
        });
        connect(bankBreakpoint, &QAction::triggered, this, [this] {
            bool ok = false;
            const int bank = QInputDialog::getInt(this, "EXRAM breakpoint", "Bank (0–31)", 0, 0, 31, 1, &ok);
            if (!ok) return;
            const auto text = QInputDialog::getText(this, "EXRAM breakpoint", "Logical address (hex)",
                                                   QLineEdit::Normal, "8000", &ok);
            if (!ok) return;
            const auto address = text.toUInt(&ok, 16);
            if (!ok || address < 0x8000 || address >= 0xc000) {
                QMessageBox::warning(this, "EXRAM breakpoint", "Address must be $8000–$BFFF.");
                return;
            }
            const auto action = QMessageBox::question(this, "EXRAM breakpoint", "Enable this breakpoint?",
                                                       QMessageBox::Yes | QMessageBox::No | QMessageBox::Cancel);
            if (action != QMessageBox::Cancel)
                emit bankBreakpointRequested(bank, static_cast<quint16>(address), action == QMessageBox::Yes);
        });
        auto* editIoMap = boardMenu->addAction("Edit I/O device map...");
        editIoMap->setObjectName("editIoDeviceMap");
        const auto updateIoMapAction = [isV11, editIoMap] {
            editIoMap->setEnabled(isV11());
        };
        connect(boardProfile, &QComboBox::currentIndexChanged, this,
            [updateIoMapAction](int) { updateIoMapAction(); });
        updateIoMapAction();
        auto* enableSd = boardMenu->addAction("Enable volatile SD card...");
        enableSd->setObjectName("enableVolatilePgaSd");
        const auto updateSdAction = [this, isV11, enableSd] {
            enableSd->setEnabled(isV11() && ioSlots_[3] >= 3);
        };
        connect(boardProfile, &QComboBox::currentIndexChanged, this,
            [updateSdAction](int) { updateSdAction(); });
        updateSdAction();
        connect(enableSd, &QAction::triggered, this, [this] {
            const auto answer = QMessageBox::question(this, "Enable volatile SD card",
                "Create a blank FAT16 SD image in memory? It is not synchronized with host files "
                "and is discarded when the board is reconfigured.",
                QMessageBox::Yes | QMessageBox::No, QMessageBox::No);
            if (answer == QMessageBox::Yes)
                emit pgaSdRequested();
        });
        connect(editIoMap, &QAction::triggered, this, [this, updateSdAction] {
            auto* dialog = new QDialog(this);
            dialog->setObjectName("ioDeviceMapDialog");
            dialog->setWindowTitle("Edit I/O device map");
            dialog->setAttribute(Qt::WA_DeleteOnClose);
            auto* layout = new QVBoxLayout(dialog);
            auto* note = new QLabel(
                "Each CS slot maps a 16-byte register window inside the active GAL I/O page.");
            note->setWordWrap(true);
            layout->addWidget(note);
            auto* form = new QFormLayout;
            layout->addLayout(form);
            const std::array<std::pair<const char*, const char*>, 4> devices{{
                {"ACIA / IC19", "ioMapAcia"},
                {"Onboard VIA / IRQ1", "ioMapVia"},
                {"IRQ latch", "ioMapIrqLatch"},
                {"PicoVGA", "ioMapPicoVga"},
            }};
            std::array<QComboBox*, 4> selectors{};
            for (std::size_t i = 0; i < devices.size(); ++i) {
                selectors[i] = new QComboBox(dialog);
                selectors[i]->setObjectName(QString::fromLatin1(devices[i].second));
                selectors[i]->addItem("Not mapped", -1);
                for (int slot = 0; slot <= 15; ++slot)
                    selectors[i]->addItem(QString("CS%1").arg(slot), slot);
                selectors[i]->setCurrentIndex(selectors[i]->findData(ioSlots_[i]));
                form->addRow(QString::fromLatin1(devices[i].first), selectors[i]);
            }
            auto* buttons = new QDialogButtonBox(
                QDialogButtonBox::Ok | QDialogButtonBox::Cancel, dialog);
            buttons->setObjectName("ioMapButtons");
            layout->addWidget(buttons);
            connect(buttons, &QDialogButtonBox::accepted, dialog,
                [this, dialog, selectors, updateSdAction] {
                    std::set<int> assigned;
                    std::array<int, 4> selectedSlots{};
                    for (std::size_t i = 0; i < selectors.size(); ++i) {
                        selectedSlots[i] = selectors[i]->currentData().toInt();
                        if (selectedSlots[i] >= 0 && !assigned.insert(selectedSlots[i]).second) {
                            QMessageBox::warning(dialog, "Edit I/O device map",
                                "Each device must use a different CS slot.");
                            return;
                        }
                    }
                    ioSlots_ = selectedSlots;
                    updateSdAction();
                    emit ioDeviceMapRequested(
                        ioSlots_[0], ioSlots_[1], ioSlots_[2], ioSlots_[3]);
                    dialog->accept();
                });
            connect(buttons, &QDialogButtonBox::rejected, dialog, &QDialog::reject);
            dialog->open();
        });
        auto* loadGal = boardMenu->addAction("Load GAL PLD source...");
        loadGal->setObjectName("loadGalConfig");
        const auto updateGalAction = [isV11, loadGal] {
            loadGal->setEnabled(isV11());
        };
        connect(boardProfile, &QComboBox::currentIndexChanged, this,
            [updateGalAction](int) { updateGalAction(); });
        updateGalAction();
        connect(loadGal, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getOpenFileName(this, "Load GAL PLD source", {},
                "CUPL PLD sources (*.pld);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray source;
            QString error;
            if (!readBoundedFile(file, 64 * 1024, source, error)) {
                QMessageBox::critical(this, "Load GAL PLD source", error);
                return;
            }
            emit galConfigRequested(source);
        });
        connect(exportTrace, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "Save instruction trace", {}, "CSV files (*.csv)");
            if (!path.isEmpty()) emit exportTraceRequested(path);
        });
        connect(exportDisassembly, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "Save visible disassembly", {}, "Text files (*.txt)");
            if (!path.isEmpty()) emit saveDisassemblyRequested(path);
        });
        connect(exportRamRange, &QAction::triggered, this, [this, boardRamSize] {
            bool ok = false;
            const auto lastRamAddress = boardRamSize() - 1;
            const auto lastAddressText = QString("%1").arg(lastRamAddress, 4, 16, QLatin1Char('0')).toUpper();
            const auto firstInput = QInputDialog::getText(this, "Save RAM range", "First address (hex):",
                                                        QLineEdit::Normal, "0000", &ok);
            if (!ok) return;
            bool valid = false;
            const auto first = firstInput.trimmed().toUInt(&valid, 16);
            if (!valid || first > lastRamAddress) {
                QMessageBox::warning(this, "Save RAM range",
                    QString("First address must be between 0000 and %1.").arg(lastAddressText));
                return;
            }
            const auto lastInput = QInputDialog::getText(this, "Save RAM range", "Last address (hex, inclusive):",
                                                       QLineEdit::Normal, lastAddressText, &ok);
            if (!ok) return;
            const auto last = lastInput.trimmed().toUInt(&valid, 16);
            if (!valid || last > lastRamAddress || last < first) {
                QMessageBox::warning(this, "Save RAM range",
                    QString("Last address must be between the first address and %1.").arg(lastAddressText));
                return;
            }
            const auto path = QFileDialog::getSaveFileName(this, "Save RAM range", {}, "Binary files (*.bin);;All files (*)");
            if (!path.isEmpty()) emit dumpRamRangeRequested(path, static_cast<quint16>(first), static_cast<quint16>(last));
        });
        connect(exportRom, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "Save ROM", {}, "Binary files (*.bin);;All files (*)");
            if (!path.isEmpty()) emit dumpRomRequested(path);
        });
        connect(this, &MainWindow::saveDisassemblyRequested, this, [this](const QString& path) {
            saveBytes(path, disassembly_->toPlainText().toUtf8(), "Disassembly");
        });
        auto* viewMenu = menuBar()->addMenu("View");
        viewMenu->addAction(video);
        auto* terminalAction = viewMenu->addAction("Serial terminal");
        terminalAction->setObjectName("terminalAction");
        connect(terminalAction, &QAction::triggered, this, showTerminal);
        auto* fullscreenVideo = viewMenu->addAction("Toggle PicoVGA fullscreen");
        fullscreenVideo->setObjectName("fullscreenVideo");
        auto* integerVideo = viewMenu->addAction("Integer PicoVGA scaling");
        integerVideo->setObjectName("integerVideo");
        integerVideo->setCheckable(true);
        auto* smoothVideo = viewMenu->addAction("Smooth PicoVGA scaling");
        smoothVideo->setObjectName("smoothVideo");
        smoothVideo->setCheckable(true);
        auto* onTopVideo = viewMenu->addAction("PicoVGA always on top");
        onTopVideo->setObjectName("onTopVideo");
        onTopVideo->setCheckable(true);
        auto* spriteProtocol = viewMenu->addAction("PicoVGA sprite protocol");
        spriteProtocol->setObjectName("spriteProtocol");
        spriteProtocol->setCheckable(true);
        spriteProtocol->setChecked(true);
        spriteProtocol->setToolTip("Enable ESC sprite packets for newer firmware; changing this clears sprites and partial packets.");
        auto* saveFrame = viewMenu->addAction("Save PicoVGA frame...");
        auto* editPicoCell = viewMenu->addAction("Edit PicoVGA cell...");
        auto* importPicoMemory = viewMenu->addAction("Import PicoVGA memory...");
        auto* exportPicoMemory = viewMenu->addAction("Export PicoVGA memory...");
        auto* debugMenu = menuBar()->addMenu("Debug");
        auto* editRegister = debugMenu->addAction("Edit CPU register...");
        auto* editFlag = debugMenu->addAction("Set CPU flag...");
        auto* runUntilAddress = debugMenu->addAction("Run until address...");
        connect(video, &QAction::triggered, this, [this] { video_.show(); video_.raise(); });
        connect(fullscreenVideo, &QAction::triggered, this, [this] { video_.toggleFullScreen(); });
        connect(integerVideo, &QAction::toggled, this, [this](bool enabled) { video_.setIntegerScaling(enabled); });
        connect(smoothVideo, &QAction::toggled, this, [this](bool enabled) { video_.setSmoothScaling(enabled); });
        connect(onTopVideo, &QAction::toggled, this, [this](bool enabled) { video_.setAlwaysOnTop(enabled); });
        connect(integerVideo, &QAction::toggled, this, [this](bool enabled) { settings_.setValue("video/integerScaling", enabled); });
        connect(smoothVideo, &QAction::toggled, this, [this](bool enabled) { settings_.setValue("video/smoothScaling", enabled); });
        connect(onTopVideo, &QAction::toggled, this, [this](bool enabled) { settings_.setValue("video/alwaysOnTop", enabled); });
        connect(spriteProtocol, &QAction::toggled, this, [this](bool enabled) { settings_.setValue("video/spriteProtocol", enabled); });
        connect(saveFrame, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "Save PicoVGA frame", {}, "PNG images (*.png)");
            if (path.isEmpty()) return;
            QString error;
            if (!video_.saveFrame(path, error)) QMessageBox::critical(this, "Save PicoVGA frame", error);
        });
        connect(editPicoCell, &QAction::triggered, this, [this] {
            bool ok = false;
            const auto cell = QInputDialog::getText(this, "Edit PicoVGA cell",
                "Hex cell index ($000–$3E7):", QLineEdit::Normal, "000", &ok);
            if (!ok) return;
            bool valid = false;
            const auto index = cell.trimmed().toUInt(&valid, 16);
            if (!valid || index >= 1000) {
                QMessageBox::warning(this, "Edit PicoVGA cell", "Cell index must be hexadecimal 000–3E7.");
                return;
            }
            const auto characterText = QInputDialog::getText(this, "Edit PicoVGA cell",
                "Hex character byte:", QLineEdit::Normal, "20", &ok);
            if (!ok) return;
            const auto character = characterText.trimmed().toUInt(&valid, 16);
            if (!valid || character > 0xff) {
                QMessageBox::warning(this, "Edit PicoVGA cell", "Character must be hexadecimal 00–FF.");
                return;
            }
            const auto attributeText = QInputDialog::getText(this, "Edit PicoVGA cell",
                "Hex attribute byte:", QLineEdit::Normal, "02", &ok);
            if (!ok) return;
            const auto attribute = attributeText.trimmed().toUInt(&valid, 16);
            if (!valid || attribute > 0xff) {
                QMessageBox::warning(this, "Edit PicoVGA cell", "Attribute must be hexadecimal 00–FF.");
                return;
            }
            emit editPicoCellRequested(static_cast<quint16>(index),
                static_cast<quint8>(character), static_cast<quint8>(attribute));
        });
        connect(importPicoMemory, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getOpenFileName(this, "Import PicoVGA memory", {}, "Binary files (*.bin);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray bytes;
            QString error;
            if (!readBoundedFile(file, 2000, bytes, error)) {
                QMessageBox::critical(this, "Import PicoVGA memory", error);
                return;
            }
            if (bytes.size() != 2000) {
                QMessageBox::warning(this, "Import PicoVGA memory", "The image must contain exactly 2000 bytes.");
                return;
            }
            emit loadPicoMemoryRequested(bytes);
        });
        connect(exportPicoMemory, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "Export PicoVGA memory", {}, "Binary files (*.bin);;All files (*)");
            if (!path.isEmpty()) emit dumpPicoMemoryRequested(path);
        });
        connect(editRegister, &QAction::triggered, this, [this] {
            bool ok = false;
            const auto name = QInputDialog::getItem(this, "Edit CPU register", "Register:",
                {"A", "X", "Y", "SP", "P", "PC"}, 0, false, &ok);
            if (!ok) return;
            const auto input = QInputDialog::getText(this, "Edit CPU register",
                name == "PC" ? "Hex value (0000–FFFF):" : "Hex value (00–FF):",
                QLineEdit::Normal, {}, &ok);
            if (!ok) return;
            bool valid = false;
            const auto value = input.trimmed().toUInt(&valid, 16);
            if (!valid || value > (name == "PC" ? 0xffffu : 0xffu)) {
                QMessageBox::warning(this, "Edit CPU register", "Invalid hexadecimal register value.");
                return;
            }
            emit editRegisterRequested(name, static_cast<quint16>(value));
        });
        connect(editFlag, &QAction::triggered, this, [this] {
            bool ok = false;
            const auto flag = QInputDialog::getItem(this, "Set CPU flag", "Flag:",
                {"N", "V", "D", "I", "Z", "C"}, 0, false, &ok);
            if (!ok) return;
            const auto state = QInputDialog::getItem(this, "Set CPU flag", "Value:",
                {"Clear", "Set"}, 0, false, &ok);
            if (!ok) return;
            quint8 mask = 0;
            if (flag == "N") mask = 0x80;
            else if (flag == "V") mask = 0x40;
            else if (flag == "D") mask = 0x08;
            else if (flag == "I") mask = 0x04;
            else if (flag == "Z") mask = 0x02;
            else if (flag == "C") mask = 0x01;
            emit setFlagRequested(mask, state == "Set");
        });
        connect(runUntilAddress, &QAction::triggered, this, [this] {
            bool ok = false;
            const auto input = QInputDialog::getText(this, "Run until address", "Hex address:",
                                                    QLineEdit::Normal, {}, &ok);
            if (!ok) return;
            bool valid = false;
            const auto address = input.trimmed().toUInt(&valid, 16);
            if (!valid || address > 0xffff) {
                QMessageBox::warning(this, "Run until address", "Enter a hexadecimal address between 0000 and FFFF.");
                return;
            }
            emit runUntilRequested(static_cast<quint16>(address));
        });
        connect(open, &QAction::triggered, this, [this, boardProfile] {
            const auto path = QFileDialog::getOpenFileName(this, "Open ROM", {}, "ROM images (*.bin *.rom);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray bytes;
            QString error;
            if (!readBoundedFile(file, 0x4000, bytes, error)) {
                QMessageBox::critical(this, "ROM", error);
                return;
            }
            const auto revision = static_cast<p65::BoardRevision>(boardProfile->currentData().toInt());
            if (bytes.size() != 8192 && !(p65::isV11Revision(revision) && bytes.size() == 0x4000)) {
                QMessageBox::warning(this, "ROM", revision == p65::BoardRevision::V10_2_1
                    ? "Board 10-2-1 requires an 8192-byte ROM."
                    : "Board 11-1-1 accepts an 8192-byte legacy ROM or a 16384-byte bank.");
                return;
            }
            emit loadRequested(bytes);
        });
        connect(loadRam, &QAction::triggered, this, [this, boardRamSize] {
            const auto path = QFileDialog::getOpenFileName(this, "Load RAM", {}, "Binary files (*.bin);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray bytes;
            QString error;
            if (!readBoundedFile(file, boardRamSize(), bytes, error)) {
                QMessageBox::critical(this, "Load RAM", error);
                return;
            }
            if (bytes.isEmpty()) {
                QMessageBox::warning(this, "Load RAM", "The binary must not be empty.");
                return;
            }
            bool ok = false;
            const auto lastRamAddress = boardRamSize() - 1;
            const auto maxAddressText = QString("%1").arg(lastRamAddress, 4, 16, QLatin1Char('0')).toUpper();
            const auto input = QInputDialog::getText(this, "Load RAM",
                                                     QString("Hex load address ($0000–$%1):").arg(maxAddressText),
                                                     QLineEdit::Normal, "0200", &ok);
            if (!ok) return;
            bool valid = false;
            const auto address = input.trimmed().toUInt(&valid, 16);
            if (!valid || address >= boardRamSize() || address + static_cast<std::uint32_t>(bytes.size()) > boardRamSize()) {
                QMessageBox::warning(this, "Load RAM", "The binary must fit entirely within internal RAM.");
                return;
            }
            const bool setPc = QMessageBox::question(this, "Load RAM", "Set PC to the load address?")
                               == QMessageBox::Yes;
            emit loadRamRequested(bytes, static_cast<quint16>(address), setPc);
        });
        connect(loadHex, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getOpenFileName(this, "Load Intel HEX", {}, "Intel HEX files (*.hex *.ihex);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray bytes;
            QString error;
            if (!readBoundedFile(file, 1024 * 1024, bytes, error)) {
                QMessageBox::critical(this, "Load Intel HEX", error);
                return;
            }
            const bool setPc = QMessageBox::question(this, "Load Intel HEX",
                "Set PC to the start address, or the first data address if none is specified?") == QMessageBox::Yes;
            emit loadHexRequested(bytes, setPc);
        });
        connect(loadPrg, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getOpenFileName(this, "Load PRG", {}, "PRG files (*.prg);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray bytes;
            QString error;
            if (!readBoundedFile(file, 0xc002, bytes, error)) {
                QMessageBox::critical(this, "Load PRG", error);
                return;
            }
            try {
                const auto input = std::span(reinterpret_cast<const std::uint8_t*>(bytes.constData()),
                                             static_cast<std::size_t>(bytes.size()));
                const auto program = p65::parsePrg(input);
                const bool setPc = QMessageBox::question(this, "Load PRG", "Set PC to the load address?")
                                   == QMessageBox::Yes;
                emit loadRamRequested(QByteArray(reinterpret_cast<const char*>(program.bytes.data()),
                                                static_cast<qsizetype>(program.bytes.size())),
                                      program.address, setPc);
            } catch (const std::invalid_argument& ex) {
                QMessageBox::warning(this, "Load PRG", QString::fromUtf8(ex.what()));
            }
        });
        connect(loadSRecord, &QAction::triggered, this, [this] {
            const auto path = QFileDialog::getOpenFileName(this, "Load S-record", {}, "S-record files (*.s19 *.s28 *.s37 *.srec *.mot);;All files (*)");
            if (path.isEmpty()) return;
            QFile file(path);
            QByteArray bytes;
            QString error;
            if (!readBoundedFile(file, 1024 * 1024, bytes, error)) {
                QMessageBox::critical(this, "Load S-record", error);
                return;
            }
            const bool setPc = QMessageBox::question(this, "Load S-record", "Set PC to the start address?")
                               == QMessageBox::Yes;
            emit loadSRecordRequested(bytes, setPc);
        });

        auto pending = std::make_shared<std::atomic_bool>(false);
        auto* worker = new EmulatorWorker(pending, boardProfile->currentData().toInt(),
            ioSlots_[0], ioSlots_[1], ioSlots_[2], ioSlots_[3]);
        worker->moveToThread(&thread_);
        connect(&thread_, &QThread::started, worker, &EmulatorWorker::start);
        connect(&thread_, &QThread::finished, worker, &QObject::deleteLater);
        connect(this, &MainWindow::loadRequested, worker, &EmulatorWorker::loadRom);
        connect(this, &MainWindow::galConfigRequested, worker, &EmulatorWorker::loadGalConfig);
        connect(this, &MainWindow::boardSettingsRequested, worker, &EmulatorWorker::configureBoard);
        connect(this, &MainWindow::ioDeviceMapRequested,
            worker, &EmulatorWorker::configureIoDeviceMap);
        connect(this, &MainWindow::pgaSdRequested, worker, &EmulatorWorker::enableVolatilePgaSd);
        connect(this, &MainWindow::exramRequested, worker, &EmulatorWorker::configureExram);
        connect(this, &MainWindow::ee0Requested, worker, &EmulatorWorker::attachEe0);
        connect(this, &MainWindow::importP65Requested, worker, &EmulatorWorker::importP65);
        connect(this, &MainWindow::inspectExramRequested, worker, &EmulatorWorker::inspectExram);
        connect(this, &MainWindow::bankBreakpointRequested, worker, &EmulatorWorker::setBankBreakpoint);
        connect(worker, &EmulatorWorker::exramContents, this, [this](int bank, int active, const QString& text) {
            auto* dialog = new QDialog(this);
            dialog->setAttribute(Qt::WA_DeleteOnClose);
            dialog->setWindowTitle(QString("EXRAM bank %1 (active: %2)").arg(bank).arg(active));
            auto* layout = new QVBoxLayout(dialog);
            layout->addWidget(new QLabel("Physical  Logical  Data"));
            auto* dump = new QPlainTextEdit(text);
            dump->setReadOnly(true);
            dump->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
            layout->addWidget(dump);
            dialog->resize(630, 460);
            dialog->show();
        });
        connect(viaPinout_, &ViaPinout::portInputRequested, worker, &EmulatorWorker::setViaPortInput);
        connect(viaPinout_, &ViaPinout::controlInputRequested, worker, &EmulatorWorker::setViaControlInput);
        connect(this, &MainWindow::serialRequested, uploader, &Uploader::sendTerminal);
        connect(uploader, &Uploader::emulatorInput, worker, &EmulatorWorker::serialInput);
        connect(worker, &EmulatorWorker::serialInputFailed, uploader, &Uploader::emulatorInputFailed);
        connect(this, &MainWindow::selectMemoryRequested, worker, &EmulatorWorker::selectMemory);
        connect(this, &MainWindow::selectDisassemblyRequested, worker, &EmulatorWorker::selectDisassembly);
        connect(this, &MainWindow::freezeDisassemblyRequested, worker, &EmulatorWorker::freezeDisassembly);
        connect(this, &MainWindow::watchRequested, worker, &EmulatorWorker::setMemoryWatch);
        const auto updateWatch = [this, watchAddress](bool enabled) {
            bool valid = false;
            const auto address = watchAddress->text().trimmed().toUInt(&valid, 16);
            if (!valid || address > 0xffff) {
                QMessageBox::warning(this, "Watch bytes", "Enter a hexadecimal address between 0000 and FFFF.");
                return;
            }
            emit watchRequested(static_cast<quint16>(address), enabled);
        };
        connect(watchAdd, &QPushButton::clicked, this, [updateWatch] { updateWatch(true); });
        connect(watchRemove, &QPushButton::clicked, this, [updateWatch] { updateWatch(false); });
        connect(this, &MainWindow::writeMemoryRequested, worker, &EmulatorWorker::writeMemory);
        connect(this, &MainWindow::editPicoCellRequested, worker, &EmulatorWorker::editPicoCell);
        connect(this, &MainWindow::loadPicoMemoryRequested, worker, &EmulatorWorker::loadPicoMemory);
        connect(this, &MainWindow::dumpPicoMemoryRequested, worker, &EmulatorWorker::dumpPicoMemory);
        connect(this, &MainWindow::editRegisterRequested, worker, &EmulatorWorker::editRegister);
        connect(this, &MainWindow::setFlagRequested, worker, &EmulatorWorker::setFlag);
        connect(this, &MainWindow::dumpRamRequested, worker, &EmulatorWorker::dumpRam);
        connect(this, &MainWindow::dumpRamRangeRequested, worker, &EmulatorWorker::dumpRamRange);
        connect(this, &MainWindow::dumpRomRequested, worker, &EmulatorWorker::dumpRom);
        connect(this, &MainWindow::loadRamRequested, worker, &EmulatorWorker::loadRam);
        connect(this, &MainWindow::loadHexRequested, worker, &EmulatorWorker::loadHex);
        connect(this, &MainWindow::loadSRecordRequested, worker, &EmulatorWorker::loadSRecord);
        connect(this, &MainWindow::breakpointRequested, worker, &EmulatorWorker::setBreakpoint);
        connect(this, &MainWindow::watchpointRequested, worker, &EmulatorWorker::setWatchpoint);
        connect(this, &MainWindow::runUntilRequested, worker, &EmulatorWorker::runUntil);
        connect(this, &MainWindow::speedRequested, worker, &EmulatorWorker::setSpeed);
        connect(traceEnabled, &QCheckBox::toggled, worker, &EmulatorWorker::setTraceEnabled);
        connect(videoLogEnabled, &QCheckBox::toggled, worker, &EmulatorWorker::setVideoLogEnabled);
        connect(spriteProtocol, &QAction::toggled, worker, &EmulatorWorker::setSpriteProtocol);
        connect(videoLogClear, &QPushButton::clicked, worker, &EmulatorWorker::clearVideoLog);
        connect(clearTrace, &QAction::triggered, worker, &EmulatorWorker::clearTrace);
        connect(this, &MainWindow::exportTraceRequested, worker, &EmulatorWorker::exportTrace);
        connect(speed, &QComboBox::currentIndexChanged, this, [this, speed, lastIndex = 3](int index) mutable {
            const int selected = speed->itemData(index).toInt();
            if (selected < 0) {
                bool ok = false;
                const int hz = QInputDialog::getInt(this, "Custom clock",
                    "Target CPU frequency in Hz (1–100000000):", 1000000, 1, 100000000, 1, &ok);
                if (!ok) {
                    const QSignalBlocker blocker(speed);
                    speed->setCurrentIndex(lastIndex);
                    return;
                }
                speed->setItemText(index, QString("Custom: %1 Hz").arg(hz));
                lastIndex = index;
                emit speedRequested(static_cast<unsigned>(hz));
                return;
            }
            lastIndex = index;
            emit speedRequested(static_cast<unsigned>(selected));
        });
        connect(breakpointAdd, &QPushButton::clicked, this, [this, breakpointAddress, breakpointList] {
            bool valid = false;
            const auto address = breakpointAddress->text().trimmed().toUInt(&valid, 16);
            if (!valid || address > 0xffff) {
                QMessageBox::warning(this, "Breakpoint", "Enter a hexadecimal address between 0000 and FFFF.");
                return;
            }
            const auto label = QString("%1").arg(address, 4, 16, QLatin1Char('0')).toUpper();
            if (breakpointList->findItems(label, Qt::MatchExactly).isEmpty()) {
                breakpointList->addItem(label);
                emit breakpointRequested(static_cast<quint16>(address), true);
            }
        });
        connect(breakpointRemove, &QPushButton::clicked, this, [this, breakpointList] {
            auto* item = breakpointList->currentItem();
            if (!item) return;
            const auto address = item->text().toUShort(nullptr, 16);
            emit breakpointRequested(address, false);
            delete breakpointList->takeItem(breakpointList->row(item));
        });
        connect(accessAdd, &QPushButton::clicked, this, [this, accessAddress, accessEnd, accessType, accessList] {
            bool valid = false;
            const auto address = accessAddress->text().trimmed().toUInt(&valid, 16);
            if (!valid || address > 0xffff) {
                QMessageBox::warning(this, "Memory breakpoint", "Enter a hexadecimal address between 0000 and FFFF.");
                return;
            }
            auto end = address;
            if (!accessEnd->text().trimmed().isEmpty()) {
                end = accessEnd->text().trimmed().toUInt(&valid, 16);
                if (!valid || end > 0xffff || end < address) {
                    QMessageBox::warning(this, "Memory breakpoint", "Last address must be hexadecimal and not less than the first.");
                    return;
                }
            }
            QListWidgetItem* item = nullptr;
            for (int i = 0; i < accessList->count(); ++i)
                if (accessList->item(i)->data(Qt::UserRole).toUInt() == address
                    && accessList->item(i)->data(Qt::UserRole + 1).toUInt() == end) item = accessList->item(i);
            if (!item) {
                if (accessList->count() >= static_cast<int>(p65::Machine::watchpointLimit)) {
                    QMessageBox::warning(this, "Memory breakpoint", "At most 64 memory breakpoints are supported.");
                    return;
                }
                item = new QListWidgetItem(accessList);
                item->setData(Qt::UserRole, address);
                item->setData(Qt::UserRole + 1, end);
            }
            const auto first = QString("$%1").arg(address, 4, 16, QLatin1Char('0')).toUpper();
            const auto last = QString("$%1").arg(end, 4, 16, QLatin1Char('0')).toUpper();
            item->setText(first + (address == end ? "" : "–" + last) + "  " + accessType->currentText().toLower());
            emit watchpointRequested(static_cast<quint16>(address), static_cast<quint16>(end),
                                     static_cast<quint8>(accessType->currentData().toUInt()));
        });
        connect(accessRemove, &QPushButton::clicked, this, [this, accessList] {
            auto* item = accessList->currentItem();
            if (!item) return;
            emit watchpointRequested(static_cast<quint16>(item->data(Qt::UserRole).toUInt()),
                                     static_cast<quint16>(item->data(Qt::UserRole + 1).toUInt()), 0);
            delete accessList->takeItem(accessList->row(item));
        });
        connect(go, &QPushButton::clicked, this, [this, address] {
            bool ok = false;
            const auto value = address->text().trimmed().toUInt(&ok, 16);
            if (!ok || value > 0xffff) {
                QMessageBox::warning(this, "Memory", "Enter a hexadecimal address between 0000 and FFFF.");
                return;
            }
            emit selectMemoryRequested(static_cast<quint16>(value));
        });
        connect(disassemblyGo, &QPushButton::clicked, this, [this, disassemblyAddress, followPc] {
            bool ok = false;
            const auto value = disassemblyAddress->text().trimmed().toUInt(&ok, 16);
            if (!ok || value > 0xffff) {
                QMessageBox::warning(this, "Disassembly", "Enter a hexadecimal address between 0000 and FFFF.");
                return;
            }
            followPc->setChecked(false);
            emit selectDisassemblyRequested(static_cast<quint16>(value), false);
        });
        connect(followPc, &QCheckBox::toggled, this, [this](bool checked) {
            if (checked) emit selectDisassemblyRequested(0, true);
            else emit freezeDisassemblyRequested();
        });
        connect(disassemblyTarget, &QPushButton::clicked, this, [this, disassemblyAddress, followPc] {
            const auto row = disassembly_->textCursor().blockNumber() - 1;
            if (row < 0 || row >= disassemblyTargets_.size() || disassemblyTargets_[row] < 0) {
                statusBar()->showMessage("Select a branch, direct JMP or JSR with a known target.");
                return;
            }
            const auto target = static_cast<quint16>(disassemblyTargets_[row]);
            disassemblyAddress->setText(QString("%1").arg(target, 4, 16, QLatin1Char('0')).toUpper());
            followPc->setChecked(false);
            emit selectDisassemblyRequested(target, false);
        });
        connect(runToCursor, &QPushButton::clicked, this, [this] {
            const auto cursor = disassembly_->textCursor();
            bool valid = false;
            const auto address = cursor.block().text().mid(4, 4).toUInt(&valid, 16);
            if (cursor.blockNumber() == 0 || !valid || address > 0xffff) {
                statusBar()->showMessage("Select an instruction in the disassembly.");
                return;
            }
            emit runUntilRequested(static_cast<quint16>(address));
        });
        connect(edit, &QPushButton::clicked, this, [this, boardRamSize] {
            bool ok = false;
            const auto maxAddressText = QString("%1").arg(boardRamSize() - 1, 4, 16, QLatin1Char('0')).toUpper();
            const auto address = QInputDialog::getText(this, "Edit RAM",
                QString("Hex address ($0000–$%1):").arg(maxAddressText), QLineEdit::Normal, {}, &ok);
            if (!ok) return;
            bool valid = false;
            const auto location = address.trimmed().toUInt(&valid, 16);
            if (!valid || location >= boardRamSize()) {
                QMessageBox::warning(this, "Memory", "Address must be within internal RAM.");
                return;
            }
            const auto byte = QInputDialog::getText(this, "Edit RAM", "Hex byte:", QLineEdit::Normal, {}, &ok);
            if (!ok) return;
            const auto value = byte.trimmed().toUInt(&valid, 16);
            if (!valid || value > 0xff) {
                QMessageBox::warning(this, "Memory", "Value must be a hexadecimal byte 00–FF.");
                return;
            }
            emit writeMemoryRequested(static_cast<quint16>(location), static_cast<quint8>(value));
        });
        connect(dump, &QPushButton::clicked, this, [this] {
            const auto path = QFileDialog::getSaveFileName(this, "Save RAM", {}, "Binary files (*.bin);;All files (*)");
            if (!path.isEmpty()) emit dumpRamRequested(path);
        });
        connect(serialEntry, &QLineEdit::returnPressed, this, [this, serialEntry] {
            QByteArray data;
            if (!serialEntry->encodeText(serialEntry->text(), data, false)) {
                emit serialEntry->invalidInput();
                return;
            }
            data.append('\r');
            emit serialRequested(data);
            serialEntry->clear();
        });
        connect(rawSerial, &QCheckBox::toggled, serialEntry, &SerialEntry::setRaw);
        connect(rawSerial, &QCheckBox::toggled, serialLog, &SerialLog::setRaw);
        connect(rawSerial, &QCheckBox::toggled, this, [serialEntry, serialLog](bool raw) {
            serialEntry->setVisible(!raw);
            (raw ? static_cast<QWidget*>(serialLog) : static_cast<QWidget*>(serialEntry))->setFocus();
        });
        connect(serialEntry, &SerialEntry::bytesReady, this, &MainWindow::serialRequested);
        connect(serialEntry, &SerialEntry::invalidInput, this, [this, terminalStatus] {
            const auto text = "Invalid input for the selected encoding or over 4096 characters. "
                              "For Czech text, select UTF-8 if the target supports it.";
            statusBar()->showMessage(text);
            terminalStatus->setText(text);
        });
        connect(run, &QAction::triggered, worker, &EmulatorWorker::run);
        connect(pause, &QAction::triggered, worker, &EmulatorWorker::pause);
        connect(step, &QAction::triggered, worker, &EmulatorWorker::step);
        connect(stepOver, &QAction::triggered, worker, &EmulatorWorker::stepOver);
        connect(reset, &QAction::triggered, worker, &EmulatorWorker::reset);
        connect(worker, &EmulatorWorker::status, this, [this](const QString& text) {
            statusBar()->showMessage(text);
        });
        connect(worker, &EmulatorWorker::error, this, [this](const QString& e) {
            QMessageBox::warning(this, "Emulator", e);
        });
        connect(worker, &EmulatorWorker::serialOutput, uploader, &Uploader::receiveEmulator);
        connect(uploader, &Uploader::message, this, [this, terminalStatus](const QString& text) {
            statusBar()->showMessage(text, 15000);
            terminalStatus->setText(text);
        });
        connect(uploader, &Uploader::output, this, [serialLog, serialEncoding, terminalTextState, terminalStatus, autoScroll, ansi, terminalStack, serialScreen, serialEntry, rawSerial, leaveAnsi, leaveScreen](const QByteArray& bytes) {
            const bool wasActive = ansi->active();
            const auto normal = ansi->consume(std::string_view(bytes.constData(), static_cast<std::size_t>(bytes.size())));
            if (ansi->active()) {
                serialEntry->setAnsi(true);
                if (!wasActive) {
                    terminalStack->setCurrentWidget(serialScreen);
                    rawSerial->setEnabled(false);
                    serialEntry->hide();
                    leaveAnsi->show();
                    serialScreen->setFocus();
                }
                studio2::renderSerialTerminal(serialScreen, *ansi);
            } else if (wasActive) {
                leaveScreen();
                (rawSerial->isChecked() ? static_cast<QWidget*>(serialLog) : static_cast<QWidget*>(serialEntry))->setFocus();
            }
            if (normal.empty()) return;
            const QByteArray transcript(normal.data(), static_cast<qsizetype>(normal.size()));
            auto* scrollbar = serialLog->verticalScrollBar();
            const auto scrollPosition = scrollbar->value();
            QTextCursor cursor(serialLog->document());
            cursor.movePosition(QTextCursor::End);
            QString decoded;
            if (serialEncoding->currentIndex() == 1) {
                decoded = terminalTextState->decoder.decode(transcript);
                if (terminalTextState->decoder.hasError() && !terminalTextState->reportedInvalidUtf8) {
                    terminalTextState->reportedInvalidUtf8 = true;
                    terminalStatus->setText("Invalid UTF-8 received; check the target's encoding.");
                }
            } else {
                decoded = QString::fromLatin1(transcript);
            }
            QString text;
            const auto flush = [&] { if (!text.isEmpty()) { cursor.insertText(text); text.clear(); } };
            for (const auto character : decoded) {
                const auto ch = character.unicode();
                if (ch == '\r') {
                    text += '\n';
                    terminalTextState->previousCr = true;
                } else if (ch == '\n') {
                    if (!terminalTextState->previousCr) text += '\n';
                    terminalTextState->previousCr = false;
                } else {
                    terminalTextState->previousCr = false;
                    if (ch == '\b') {
                        flush();
                        if (!cursor.atBlockStart()) cursor.deletePreviousChar();
                    } else if (ch >= 0x20 || ch == '\t') {
                        text += character;
                    }
                }
            }
            flush();
            const auto excess = serialLog->document()->characterCount() - 1'000'000;
            if (excess > 0) {
                QTextCursor trim(serialLog->document());
                trim.setPosition(0);
                trim.setPosition(excess, QTextCursor::KeepAnchor);
                trim.removeSelectedText();
                cursor.movePosition(QTextCursor::End);
            }
            scrollbar->setValue(autoScroll->isChecked() ? scrollbar->maximum() : scrollPosition);
        });
        connect(worker, &EmulatorWorker::ramDump, this, [this](const QString& path, const QByteArray& bytes) {
            saveBytes(path, bytes, "RAM");
        });
        connect(worker, &EmulatorWorker::romDump, this, [this](const QString& path, const QByteArray& bytes) {
            saveBytes(path, bytes, "ROM");
        });
        connect(worker, &EmulatorWorker::picoMemoryDump, this, [this](const QString& path, const QByteArray& bytes) {
            saveBytes(path, bytes, "PicoVGA memory");
        });
        connect(worker, &EmulatorWorker::traceDump, this, [this](const QString& path, const QByteArray& bytes) {
            saveBytes(path, bytes, "Trace");
        });
        connect(worker, &EmulatorWorker::snapshot, this, [this, pending](const QString& r, const QString& m, const QString& d, const QVector<int>& targets, const QString& stack, const QString& picoMemory, const QString& io, const QString& trace, const QString& watches, const QString& videoLog, const QImage& frame, const QVariantList& vias) {
            const auto updateText = [](QPlainTextEdit* view, const QString& text) {
                if (view->toPlainText() == text) return;
                const int vertical = view->verticalScrollBar()->value();
                const int horizontal = view->horizontalScrollBar()->value();
                const int position = view->textCursor().position();
                view->setPlainText(text);
                auto cursor = view->textCursor();
                cursor.setPosition(std::min(position, static_cast<int>(text.size())));
                view->setTextCursor(cursor);
                view->verticalScrollBar()->setValue(vertical);
                view->horizontalScrollBar()->setValue(horizontal);
            };
            updateText(registers_, r);
            updateText(memory_, m);
            updateText(disassembly_, d);
            disassemblyTargets_ = targets;
            updateText(stack_, stack);
            updateText(picoMemory_, picoMemory);
            updateText(io_, io);
            updateText(trace_, trace);
            updateText(watches_, watches);
            updateText(videoLog_, videoLog);
            viaPinout_->setSnapshot(vias);
            video_.setFrame(frame);
            pending->store(false);
        });
        settings_.setFallbacksEnabled(false);
        integerVideo->setChecked(settings_.value("video/integerScaling", false).toBool());
        smoothVideo->setChecked(settings_.value("video/smoothScaling", false).toBool());
        onTopVideo->setChecked(settings_.value("video/alwaysOnTop", false).toBool());
        spriteProtocol->setChecked(settings_.value("video/spriteProtocol", true).toBool());
        serialEncoding->setCurrentIndex(settings_.value("terminal/utf8", false).toBool() ? 1 : 0);
        connect(serialEncoding, &QComboBox::currentIndexChanged, this, [this](int index) {
            settings_.setValue("terminal/utf8", index == 1);
        });
        const auto geometry = settings_.value("window/geometry").toByteArray();
        const auto layout = settings_.value("window/layout").toByteArray();
        const auto videoGeometry = settings_.value("video/geometry").toByteArray();
        const auto terminalGeometry = settings_.value("terminal/geometry").toByteArray();
        bool validLayout = true;
        if (!geometry.isEmpty()) validLayout = restoreGeometry(geometry) && validLayout;
        if (!layout.isEmpty()) validLayout = restoreState(layout, 1) && validLayout;
        if (!videoGeometry.isEmpty()) validLayout = video_.restoreGeometry(videoGeometry) && validLayout;
        if (!terminalGeometry.isEmpty()) validLayout = terminal_->restoreGeometry(terminalGeometry) && validLayout;
        statusBar()->showMessage(validLayout ? "Load a ROM to begin"
                                            : "Saved window layout is invalid; check window positions.");
        thread_.start();
        const auto ee0 = settings_.value("storage/ee0Image").toString();
        if (!ee0.isEmpty()) emit ee0Requested(ee0);
        video_.show();
        if (settings_.value("terminal/visible", true).toBool()) terminal_->show();
    }
    ~MainWindow() override {
        thread_.quit();
        thread_.wait();
    }
signals:
    void loadRequested(const QByteArray& bytes);
    void boardSettingsRequested(int revision, int aciaSlot, int viaSlot, int irqLatchSlot, int picoSlot);
    void ioDeviceMapRequested(int aciaSlot, int viaSlot, int irqLatchSlot, int picoSlot);
    void pgaSdRequested();
    void exramRequested(bool enabled);
    void ee0Requested(const QString& path);
    void importP65Requested(const QByteArray& data, bool jump);
    void inspectExramRequested(int bank);
    void bankBreakpointRequested(int bank, quint16 address, bool enabled);
    void galConfigRequested(const QByteArray& source);
    void serialRequested(const QByteArray& bytes);
    void selectMemoryRequested(quint16 address);
    void selectDisassemblyRequested(quint16 address, bool follow);
    void freezeDisassemblyRequested();
    void watchRequested(quint16 address, bool enabled);
    void writeMemoryRequested(quint16 address, quint8 value);
    void editPicoCellRequested(quint16 index, quint8 character, quint8 attribute);
    void loadPicoMemoryRequested(const QByteArray& data);
    void dumpPicoMemoryRequested(const QString& path);
    void editRegisterRequested(const QString& name, quint16 value);
    void setFlagRequested(quint8 mask, bool enabled);
    void dumpRamRequested(const QString& path);
    void dumpRamRangeRequested(const QString& path, quint16 first, quint16 last);
    void dumpRomRequested(const QString& path);
    void loadRamRequested(const QByteArray& bytes, quint16 address, bool setPc);
    void loadHexRequested(const QByteArray& bytes, bool setPc);
    void loadSRecordRequested(const QByteArray& bytes, bool setPc);
    void breakpointRequested(quint16 address, bool enabled);
    void watchpointRequested(quint16 first, quint16 last, quint8 access);
    void runUntilRequested(quint16 address);
    void speedRequested(unsigned frequencyHz);
    void exportTraceRequested(const QString& path);
    void saveDisassemblyRequested(const QString& path);
protected:
    void closeEvent(QCloseEvent* event) override {
        settings_.setValue("window/geometry", saveGeometry());
        settings_.setValue("window/layout", saveState(1));
        settings_.setValue("video/geometry", video_.saveGeometry());
        settings_.setValue("terminal/geometry", terminal_->saveGeometry());
        settings_.setValue("terminal/visible", terminal_->isVisible());
        settings_.sync();
        if (settings_.status() != QSettings::NoError)
            QMessageBox::warning(this, "Save layout", "Unable to save the window layout.");
        video_.close();
        terminal_->close();
        QMainWindow::closeEvent(event);
    }
private:
    void saveBytes(const QString& path, const QByteArray& bytes, const QString& kind) {
        QSaveFile file(path);
        if (!file.open(QIODevice::WriteOnly) || file.write(bytes) != bytes.size() || !file.commit()) {
            QMessageBox::critical(this, "Save " + kind, file.errorString());
            return;
        }
        statusBar()->showMessage(kind + " saved to " + path);
    }

    QPlainTextEdit* panel(const QString& title, Qt::DockWidgetArea area) {
        auto* dock = new QDockWidget(title, this);
        dock->setObjectName(title);
        auto* text = new QPlainTextEdit;
        text->setReadOnly(true);
        text->setFont(QFontDatabase::systemFont(QFontDatabase::FixedFont));
        dock->setWidget(text);
        addDockWidget(area, dock);
        return text;
    }
    QThread thread_;
    QSettings settings_;
    std::array<int, 4> ioSlots_{0, 1, 2, 15};
    VideoWindow video_;
    QWidget* terminal_ = nullptr;
    QPlainTextEdit* registers_ = nullptr;
    QPlainTextEdit* memory_ = nullptr;
    QPlainTextEdit* disassembly_ = nullptr;
    QPlainTextEdit* stack_ = nullptr;
    QPlainTextEdit* picoMemory_ = nullptr;
    QPlainTextEdit* io_ = nullptr;
    ViaPinout* viaPinout_ = nullptr;
    QPlainTextEdit* trace_ = nullptr;
    QPlainTextEdit* watches_ = nullptr;
    QPlainTextEdit* videoLog_ = nullptr;
    QVector<int> disassemblyTargets_;
};

#ifndef P65_STUDIO_TEST
int main(int argc, char** argv) {
    QApplication app(argc, argv);
    app.setStyleSheet(
        "QMainWindow,QWidget { background:#151b29; color:#e4e9f4; }"
        "QToolBar,QMenuBar,QStatusBar { background:#20293b; padding:4px; }"
        "QToolButton,QMenu::item { padding:6px 12px; }"
        "QToolButton:hover,QMenu::item:selected { background:#514283; }"
        "QDockWidget::title { background:#2c3650; padding:6px; }"
        "QPlainTextEdit { background:#0e1420; border:1px solid #35415a; padding:8px; }");
    const bool smoke = app.arguments().contains("--smoke");
    QTemporaryDir settingsTemp;
    if (smoke && !settingsTemp.isValid())
        return 1;
    if (smoke)
        QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, settingsTemp.path());
    MainWindow window(smoke ? QSettings::IniFormat : QSettings::NativeFormat);
    if (smoke)
        QTimer::singleShot(500, &app, &QCoreApplication::quit);
    else
        window.show();
    return app.exec();
}
#else
int main(int argc, char** argv) {
    QApplication app(argc, argv);
    QTemporaryDir settingsTemp;
    if (!settingsTemp.isValid()) return 53;
    {
        QFile file(settingsTemp.filePath("bounded.bin"));
        if (!file.open(QIODevice::WriteOnly) || file.write("123456", 6) != 6) return 75;
        file.close();
        QByteArray bytes;
        QString error;
        if (readBoundedFile(file, 5, bytes, error) || !error.contains("limit")) return 76;
        file.close();
        if (!readBoundedFile(file, 6, bytes, error) || bytes != QByteArray("123456")) return 77;
    }
    {
        EmulatorWorker worker(std::make_shared<std::atomic_bool>(false));
        QString error;
        QByteArray memory;
        QByteArray videoMemory;
        QObject::connect(&worker, &EmulatorWorker::error, &app, [&](const QString& text) { error = text; });
        QObject::connect(&worker, &EmulatorWorker::ramDump, &app,
                         [&](const QString&, const QByteArray& bytes) { memory = bytes; });
        QObject::connect(&worker, &EmulatorWorker::picoMemoryDump, &app,
                         [&](const QString&, const QByteArray& bytes) { videoMemory = bytes; });
        worker.dumpRom({});
        if (!error.contains("ROM")) return 116;
        error.clear();
        worker.loadHex(":0102000011EC\n:00000001FF\n", false);
        if (!error.isEmpty()) return 90;
        worker.loadHex(":0102000022DB\n:0102010000FD\n:00000001FF\n", false);
        if (!error.contains("checksum", Qt::CaseInsensitive)) return 91;
        worker.dumpRam({});
        if (memory.size() != 0xc000 || static_cast<unsigned char>(memory[0x0200]) != 0x11) return 92;
        error.clear();
        worker.loadSRecord("S104020022D7\nS104020100F9\nS9030200FA\n", false);
        if (!error.contains("checksum", Qt::CaseInsensitive)) return 113;
        worker.dumpRam({});
        if (static_cast<unsigned char>(memory[0x0200]) != 0x11) return 114;
        QByteArray originalVideo(2000, '\x5a');
        originalVideo[1999] = '\x17';
        worker.loadPicoMemory(originalVideo);
        error.clear();
        worker.loadPicoMemory(QByteArray(1999, '\0'));
        if (!error.contains("2000")) return 95;
        worker.dumpPicoMemory({});
        if (videoMemory != originalVideo) return 96;
        worker.writeMemory(0xbffe, 0x34);
        worker.writeMemory(0xbfff, 0x56);
        worker.dumpRamRange({}, 0xbffe, 0xbfff);
        if (memory != QByteArray("\x34\x56", 2)) return 102;
        error.clear();
        worker.dumpRamRange({}, 0xbfff, 0xc000);
        if (error.isEmpty() || memory != QByteArray("\x34\x56", 2)) return 103;
        error.clear();
        worker.dumpRamRange({}, 2, 1);
        if (error.isEmpty() || memory != QByteArray("\x34\x56", 2)) return 104;
    }
    {
        ViaPinout pinout;
        QVariantMap state;
        state["id"] = 0;
        state["title"] = "VIA1 / IC18";
        state["base"] = 0xcc00;
        state["ddra"] = 0x01;
        state["ddrb"] = 0x80;
        state["portA"] = 0x01;
        state["portB"] = 0x80;
        state["inputA"] = 0xff;
        state["inputB"] = 0xff;
        state["ca2Output"] = true;
        state["cb2Output"] = false;
        state["ca1"] = true;
        state["ca2"] = true;
        state["cb1"] = true;
        state["cb2"] = true;
        int changedVia = -1, changedPort = -1, changedValue = -1;
        int changedLine = -1;
        bool changedLevel = true;
        QObject::connect(&pinout, &ViaPinout::portInputRequested, &app,
            [&](int viaId, int port, int value) {
                changedVia = viaId;
                changedPort = port;
                changedValue = value;
            });
        QObject::connect(&pinout, &ViaPinout::controlInputRequested, &app,
            [&](int viaId, int line, bool high) {
                changedVia = viaId;
                changedLine = line;
                changedLevel = high;
            });
        pinout.setSnapshot({state});
        auto* outputPin = pinout.findChild<QToolButton*>("via-port-0-bit-0");
        auto* inputPin = pinout.findChild<QToolButton*>("via-port-1-bit-0");
        auto* ca2Pin = pinout.findChild<QToolButton*>("via-control-1");
        auto* cb1Pin = pinout.findChild<QToolButton*>("via-control-2");
        if (!outputPin || outputPin->isCheckable() || !outputPin->text().contains("LED   HIGH")
            || !inputPin || !inputPin->isCheckable() || !inputPin->isChecked()
            || !ca2Pin || ca2Pin->isCheckable()
            || !cb1Pin || !cb1Pin->isCheckable()) return 146;
        inputPin->click();
        if (changedVia != 0 || changedPort != 1 || changedValue != 0xfe) return 147;
        cb1Pin->click();
        if (changedVia != 0 || changedLine != 2 || changedLevel) return 148;
    }
    QSettings::setPath(QSettings::IniFormat, QSettings::UserScope, settingsTemp.path());
    MainWindow window(QSettings::IniFormat);
    window.show();

    auto waitFor = [](auto predicate, std::source_location caller = std::source_location::current()) {
        QElapsedTimer timer;
        timer.start();
        while (timer.elapsed() < 5000) {
            QCoreApplication::processEvents();
            if (predicate()) return true;
            QThread::msleep(5);
        }
        qWarning("Desktop test timed out at %s:%u", caller.file_name(), unsigned(caller.line()));
        return false;
    };
    auto* registers = window.findChild<QPlainTextEdit*>("registers");
    auto* serial = window.findChild<QPlainTextEdit*>("serialLog");
    auto* serialEntry = window.findChild<SerialEntry*>("serialEntry");
    auto* rawSerial = window.findChild<QCheckBox*>("rawSerial");
    auto* autoScroll = window.findChild<QCheckBox*>("serialAutoScroll");
    auto* terminal = window.findChild<QWidget*>("serialTerminal");
    auto* terminalButton = window.findChild<QPushButton*>("openTerminal");
    auto* terminalAction = window.findChild<QAction*>("terminalAction");
    auto* uploader = window.findChild<Uploader*>("uploader");
    auto* terminalTarget = window.findChild<QLabel*>("terminalTarget");
    auto* targetSelector = window.findChild<QComboBox*>("uploadTarget");
    auto* serialEncoding = window.findChild<QComboBox*>("serialEncoding");
    auto* terminalStatus = window.findChild<QLabel*>("terminalStatus");
    auto* clearTerminal = window.findChild<QPushButton*>("clearTerminal");
    auto* memory = window.findChild<QPlainTextEdit*>("memory");
    auto* disassembly = window.findChild<QPlainTextEdit*>("disassembly");
    auto* stack = window.findChild<QPlainTextEdit*>("stack");
    auto* picoMemory = window.findChild<QPlainTextEdit*>("picoMemory");
    auto* io = window.findChild<QPlainTextEdit*>("ioRegisters");
    auto* viaSelector = window.findChild<QComboBox*>("viaSelector");
    auto* viaDetail = window.findChild<QLabel*>("viaChipDetail");
    auto* trace = window.findChild<QPlainTextEdit*>("trace");
    auto* watches = window.findChild<QPlainTextEdit*>("watches");
    auto* watchAddress = window.findChild<QLineEdit*>("watchAddress");
    auto* watchAdd = window.findChild<QPushButton*>("watchAdd");
    auto* watchRemove = window.findChild<QPushButton*>("watchRemove");
    auto* traceEnabled = window.findChild<QCheckBox*>("traceEnabled");
    auto* clearTrace = window.findChild<QAction*>("clearTrace");
    auto* disassemblyAddress = window.findChild<QLineEdit*>("disassemblyAddress");
    auto* disassemblyGo = window.findChild<QPushButton*>("disassemblyGo");
    auto* disassemblyTarget = window.findChild<QPushButton*>("disassemblyTarget");
    auto* runToCursor = window.findChild<QPushButton*>("runToCursor");
    auto* followPc = window.findChild<QCheckBox*>("followPc");
    auto* step = window.findChild<QAction*>("step");
    auto* stepOver = window.findChild<QAction*>("stepOver");
    auto* run = window.findChild<QAction*>("run");
    auto* pause = window.findChild<QAction*>("pause");
    auto* speed = window.findChild<QComboBox*>("speed");
    auto* boardProfile = window.findChild<QComboBox*>("boardProfile");
    auto* editIoMap = window.findChild<QAction*>("editIoDeviceMap");
    auto* loadGalAction = window.findChild<QAction*>("loadGalConfig");
    auto* accessAddress = window.findChild<QLineEdit*>("accessAddress");
    auto* accessEnd = window.findChild<QLineEdit*>("accessEnd");
    auto* accessType = window.findChild<QComboBox*>("accessType");
    auto* accessList = window.findChild<QListWidget*>("accessList");
    auto* accessAdd = window.findChild<QPushButton*>("accessAdd");
    auto* accessRemove = window.findChild<QPushButton*>("accessRemove");
    auto* videoLogEnabled = window.findChild<QCheckBox*>("videoLogEnabled");
    auto* videoLogClear = window.findChild<QPushButton*>("videoLogClear");
    auto* videoLog = window.findChild<QPlainTextEdit*>("videoLog");
    auto* videoAction = window.findChild<QAction*>("video");
    auto* fullscreenVideo = window.findChild<QAction*>("fullscreenVideo");
    auto* integerVideo = window.findChild<QAction*>("integerVideo");
    auto* smoothVideo = window.findChild<QAction*>("smoothVideo");
    auto* onTopVideo = window.findChild<QAction*>("onTopVideo");
    auto* spriteProtocol = window.findChild<QAction*>("spriteProtocol");
    auto* reset = window.findChild<QAction*>("reset");
    VideoWindow* video = nullptr;
    for (QWidget* widget : QApplication::topLevelWidgets()) {
        if (widget->objectName() == "picoVideo") video = dynamic_cast<VideoWindow*>(widget);
    }
    if (!registers || !serial || !serialEntry || !rawSerial || !autoScroll || !terminal || !terminalButton || !terminalAction
        || !uploader || !terminalTarget || !targetSelector || !serialEncoding || !terminalStatus || !clearTerminal || !memory || !stack || !picoMemory || !io || !viaSelector || !viaDetail || !editIoMap || !loadGalAction || !trace || !watches || !watchAddress || !watchAdd || !watchRemove || !traceEnabled || !clearTrace || !disassembly || !disassemblyAddress || !disassemblyGo || !disassemblyTarget || !runToCursor || !followPc || !step || !stepOver || !run || !pause || !speed || !boardProfile || !accessAddress || !accessEnd || !accessType || !accessList || !accessAdd || !accessRemove || !videoLogEnabled || !videoLogClear || !videoLog || !reset || !videoAction || !fullscreenVideo || !integerVideo || !smoothVideo || !onTopVideo || !spriteProtocol || !video) return 1;
    const auto selectBoard = [boardProfile](p65::BoardRevision revision) {
        const int index = boardProfile->findData(static_cast<int>(revision));
        if (index < 0) return false;
        boardProfile->setCurrentIndex(index);
        return true;
    };
    auto* enableSd = window.findChild<QAction*>("enableVolatilePgaSd");
    if (!enableSd || boardProfile->count() != 3 || boardProfile->currentData().toInt() != 0
        || editIoMap->isEnabled() || loadGalAction->isEnabled() || enableSd->isEnabled()) return 135;
    if (!waitFor([&] { return viaSelector->count() == 2; })) return 149;
    for (auto revision : {p65::BoardRevision::V11_1_1, p65::BoardRevision::V11_2_1}) {
        if (!selectBoard(revision)) return 155;
        if (!waitFor([&] {
            return io->toPlainText().contains("PicoVGA / CS15 at $C0F0")
                && viaSelector->count() == 1 && viaSelector->currentData().toInt() == 1
                && viaDetail->text().contains("$C010")
                && editIoMap->isEnabled() && loadGalAction->isEnabled() && enableSd->isEnabled();
        })) return 136;
        // Wait for V10 between profiles so a stale V11 snapshot cannot satisfy the next check.
        if (revision == p65::BoardRevision::V11_1_1) {
            if (!selectBoard(p65::BoardRevision::V10_2_1)
                || !waitFor([&] { return viaSelector->count() == 2 && !editIoMap->isEnabled()
                    && !loadGalAction->isEnabled() && !enableSd->isEnabled(); })) return 156;
        }
    }
    const auto setMapSlots = [&](int viaSlot, int picoSlot) {
        editIoMap->trigger();
        if (!waitFor([&] { return window.findChild<QDialog*>("ioDeviceMapDialog") != nullptr; }))
            return false;
        auto* dialog = window.findChild<QDialog*>("ioDeviceMapDialog");
        auto* viaMap = dialog->findChild<QComboBox*>("ioMapVia");
        auto* picoMap = dialog->findChild<QComboBox*>("ioMapPicoVga");
        auto* buttons = dialog->findChild<QDialogButtonBox*>("ioMapButtons");
        if (!viaMap || !picoMap || !buttons) return false;
        viaMap->setCurrentIndex(viaMap->findData(viaSlot));
        picoMap->setCurrentIndex(picoMap->findData(picoSlot));
        buttons->button(QDialogButtonBox::Ok)->click();
        return true;
    };
    if (!setMapSlots(4, 5)
        || !waitFor([&] { return io->toPlainText().contains("PicoVGA / CS5 at $C050")
                                  && viaDetail->text().contains("$C040"); })) return 153;
    if (!setMapSlots(1, 3)
        || !waitFor([&] { return io->toPlainText().contains("PicoVGA / CS3 at $C030")
                                  && viaDetail->text().contains("$C010"); })) return 154;
    std::string customGal(p65::GalConfiguration::defaultSource());
    const auto replaceGalEquation = [&customGal](const std::string& name, const std::string& equation) {
        const auto start = customGal.find(name + " = ");
        if (start == std::string::npos) return false;
        const auto end = customGal.find(';', start);
        if (end == std::string::npos) return false;
        customGal.replace(start, end - start + 1, equation);
        return true;
    };
    if (!replaceGalEquation("ROM_CS", "ROM_CS = A15 & A14 & A13;")
        || !replaceGalEquation("IO_CS",
            "IO_CS = A15 & A14 & !A13 & A12 & !A11 & !A10 & !A9 & !A8;")) return 150;
    emit window.galConfigRequested(QByteArray(customGal.data(), static_cast<qsizetype>(customGal.size())));
    if (!waitFor([&] { return io->toPlainText().contains("GAL22V10 configuration: Project65")
                           && io->toPlainText().contains("PicoVGA / CS3 at $D030")
                           && io->toPlainText().contains("$D010"); })) return 151;
    const auto defaultGal = p65::GalConfiguration::defaultSource();
    emit window.galConfigRequested(QByteArray(defaultGal.data(), static_cast<qsizetype>(defaultGal.size())));
    if (!waitFor([&] { return io->toPlainText().contains("PicoVGA / CS3 at $C030"); })) return 152;
    if (!selectBoard(p65::BoardRevision::V10_2_1)) return 157;
    if (!waitFor([&] { return io->toPlainText().contains("VIA1 / IC18 (NMI)")
                               && viaSelector->count() == 2
                               && viaSelector->currentData().toInt() == 1
                               && !editIoMap->isEnabled()
                               && !loadGalAction->isEnabled(); })) return 137;
    if (!waitFor([&] { return terminal->isVisible(); }) || serial->window() != terminal
        || uploader->window() != &window || !rawSerial->isChecked()) return 123;
    targetSelector->setCurrentIndex(2);
    if (!terminalTarget->text().contains("TCP")) return 124;
    targetSelector->setCurrentIndex(0);
    terminal->close();
    emit uploader->output("one\r");
    emit uploader->output("\ntwo\b!\r\n");
    if (terminal->isVisible() || serial->toPlainText() != "one\ntw!\n") return 125;
    terminalButton->click();
    if (!terminal->isVisible()) return 126;
    serial->clear();
    emit uploader->output(QByteArray("line\n").repeated(200));
    QCoreApplication::processEvents();
    if (!autoScroll->isChecked() || serial->verticalScrollBar()->maximum() == 0
        || serial->verticalScrollBar()->value() != serial->verticalScrollBar()->maximum()) return 155;
    serial->verticalScrollBar()->setValue(0);
    emit uploader->output("later\n");
    if (serial->verticalScrollBar()->value() != serial->verticalScrollBar()->maximum()) return 156;
    autoScroll->setChecked(false);
    serial->verticalScrollBar()->setValue(0);
    emit uploader->output("paused\n");
    if (serial->verticalScrollBar()->value() != 0) return 127;
    autoScroll->setChecked(true);
    if (serial->verticalScrollBar()->value() != serial->verticalScrollBar()->maximum()) return 157;
    terminal->close();
    emit uploader->output(QByteArray("hidden\n").repeated(100));
    terminalButton->click();
    QCoreApplication::processEvents();
    if (serial->verticalScrollBar()->value() != serial->verticalScrollBar()->maximum()) return 158;
    serial->clear();
    emit uploader->output("selected text");
    auto selection = serial->textCursor();
    selection.setPosition(0);
    selection.setPosition(8, QTextCursor::KeepAnchor);
    serial->setTextCursor(selection);
    emit uploader->output(" more");
    if (serial->textCursor().selectedText() != "selected") return 132;
    serial->clear();
    if (!spriteProtocol->isChecked()) return 107;
    spriteProtocol->trigger();
    if (!waitFor([&] { return window.statusBar()->currentMessage().contains("text-only"); })) return 108;
    spriteProtocol->trigger();
    if (!waitFor([&] { return window.statusBar()->currentMessage().contains("sprite protocol enabled"); })) return 109;
    if (VideoWindow::frameRect({320, 240}, {1000, 800}, 1, true) != QRectF(20, 40, 960, 720)
        || VideoWindow::frameRect({320, 240}, {1001, 801}, 1, true) != QRectF(20, 40, 960, 720)
        || VideoWindow::frameRect({320, 240}, {160, 120}, 1, true) != QRectF(0, 0, 160, 120)
        || VideoWindow::frameRect({320, 240}, {800, 600}, 1.25, true) != QRectF(16, 12, 768, 576)
        || VideoWindow::frameRect({320, 240}, {1000, 800}, 1, false) != QRectF(0, 25, 1000, 750)) return 78;
    integerVideo->trigger();
    if (!integerVideo->isChecked()) return 79;
    integerVideo->trigger();
    if (integerVideo->isChecked()) return 80;
    smoothVideo->trigger();
    if (!smoothVideo->isChecked()) return 83;
    smoothVideo->trigger();
    if (smoothVideo->isChecked()) return 84;
    {
        VideoWindow scalingVideo;
        scalingVideo.resize(1000, 800);
        QImage whiteFrame(320, 240, QImage::Format_RGB32);
        whiteFrame.fill(Qt::white);
        scalingVideo.setFrame(whiteFrame);
        const auto bounds = VideoWindow::frameRect(whiteFrame.size(), scalingVideo.size(),
                                                    scalingVideo.devicePixelRatioF(), true);
        if (bounds.left() > 2) {
            const QPoint sample(static_cast<int>(bounds.left() / 2), 400);
            QImage painted(scalingVideo.size(), QImage::Format_RGB32);
            scalingVideo.setIntegerScaling(true);
            scalingVideo.render(&painted);
            if (painted.pixelColor(sample) != QColor(Qt::black)) return 81;
            scalingVideo.setIntegerScaling(false);
            scalingVideo.render(&painted);
            if (painted.pixelColor(sample) != QColor(Qt::white)) return 82;
        }
        QImage edge(2, 1, QImage::Format_RGB32);
        edge.setPixelColor(0, 0, Qt::black);
        edge.setPixelColor(1, 0, Qt::white);
        scalingVideo.resize(200, 100);
        scalingVideo.setFrame(edge);
        QImage painted(scalingVideo.size(), QImage::Format_RGB32);
        scalingVideo.setSmoothScaling(false);
        scalingVideo.render(&painted);
        const auto nearest = painted.pixelColor(99, 50).red();
        scalingVideo.setSmoothScaling(true);
        scalingVideo.render(&painted);
        const auto smooth = painted.pixelColor(99, 50).red();
        if ((nearest != 0 && nearest != 255) || smooth == 0 || smooth == 255) return 85;
    }
    QByteArray rom(8192, static_cast<char>(0xff));
    const unsigned char program[] = {0xa9, 0x41, 0x8d, 0x00, 0xcf,
                                     0xa9, 0x42, 0x8d, 0x00, 0xc8, 0xdb};
    for (std::size_t i = 0; i < sizeof(program); ++i) rom[static_cast<qsizetype>(i)] = static_cast<char>(program[i]);
    rom[0x1ffc] = 0;
    rom[0x1ffd] = static_cast<char>(0xe0);
    traceEnabled->setChecked(true);
    videoLogEnabled->setChecked(true);
    emit window.loadRequested(rom);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $E000"); })) return 2;
    emit window.loadHexRequested(":03090000A955DB1B\n:0400000500000900EE\n:00000001FF\n", true);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0900"); })) return 86;
    emit window.selectMemoryRequested(0x0900);
    if (!waitFor([&] { return memory->toPlainText().contains("0900  A9 55 DB"); })) return 87;
    step->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("A   $55"); })) return 88;
    reset->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $E000"); })) return 89;
    emit window.loadSRecordRequested("S1060900A99CDBD0\nS9030900F3\n", true);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0900"); })) return 110;
    step->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("A   $9C")
                           && registers->toPlainText().contains("PC  $0902"); })) return 111;
    reset->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $E000"); })) return 112;
    const unsigned char recursive[] = {0x20, 0x04, 0x02, 0x60, 0xca, 0xd0, 0xf9, 0x60};
    emit window.loadRamRequested(QByteArray(reinterpret_cast<const char*>(recursive), sizeof recursive), 0x0200, true);
    emit window.editRegisterRequested("X", 2);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0200")
                           && registers->toPlainText().contains("X   $02"); })) return 119;
    stepOver->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0203")
                           && registers->toPlainText().contains("X   $00")
                           && registers->toPlainText().contains("SP  $FD"); })) return 120;
    emit window.writeMemoryRequested(0x0203, 0xea);
    stepOver->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0204"); })) return 121;
    emit window.writeMemoryRequested(0x01fc, 0);
    emit window.loadRamRequested(QByteArray(sizeof recursive, '\0'), 0x0200, false);
    reset->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $E000"); })) return 122;
    emit window.editRegisterRequested("X", 0x5a);
    if (!waitFor([&] { return registers->toPlainText().contains("X   $5A")
                           && registers->toPlainText().contains("X   DEC  90  BIN 01011010  PREV $00"); })) return 52;
    emit window.setFlagRequested(0x01, true);
    if (!waitFor([&] { return registers->toPlainText().contains("P   $25"); })) return 78;
    emit window.setFlagRequested(0x01, false);
    if (!waitFor([&] { return registers->toPlainText().contains("P   $24"); })) return 79;
    if (!waitFor([&] { return io->toPlainText().contains("VIA1 / IC18 (NMI)")
                           && io->toPlainText().contains("VIA2 / IC16 (IRQ1)")
                           && io->toPlainText().contains("$CF03  MEMORY DATA"); })) return 38;
    if (!waitFor([&] { return disassembly->toPlainText().contains("LDA  #$41"); })) return 26;
    {
        QTemporaryDir output;
        if (!output.isValid()) return 80;
        const auto path = output.filePath("disassembly.txt");
        emit window.saveDisassemblyRequested(path);
        QFile saved(path);
        if (!saved.open(QIODevice::ReadOnly) || !saved.readAll().contains("LDA  #$41")) return 81;
    }
    const unsigned char ramCode[] = {0xa9, 0x39, 0x48, 0xdb};
    emit window.loadRamRequested(QByteArray(reinterpret_cast<const char*>(ramCode), 4), 0x0300, true);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0300"); })) return 13;
    if (!waitFor([&] { return disassembly->toPlainText().contains("LDA  #$39"); })) return 27;
    disassemblyAddress->setText("E000");
    disassemblyGo->click();
    if (!waitFor([&] { return !followPc->isChecked() && disassembly->toPlainText().contains("LDA  #$41"); })) return 28;
    followPc->setChecked(true);
    if (!waitFor([&] { return disassembly->toPlainText().contains("LDA  #$39"); })) return 29;
    const unsigned char branchCode[] = {0x80, 0x02, 0xea, 0xea, 0xa9, 0x77};
    emit window.loadRamRequested(QByteArray(reinterpret_cast<const char*>(branchCode), 6), 0x0400, false);
    disassemblyAddress->setText("0400");
    disassemblyGo->click();
    if (!waitFor([&] { return disassembly->toPlainText().contains("BRA  $0404"); })) return 30;
    auto cursor = disassembly->textCursor();
    cursor.movePosition(QTextCursor::Start);
    cursor.movePosition(QTextCursor::NextBlock);
    disassembly->setTextCursor(cursor);
    disassemblyTarget->click();
    if (!waitFor([&] { return disassembly->toPlainText().contains("LDA  #$77")
                          && disassemblyAddress->text() == "0404"; })) return 31;
    followPc->setChecked(true);
    step->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("A   $39"); })) return 14;
    if (!waitFor([&] { return trace->toPlainText().contains("0300 A9 39"); })) return 42;
    step->trigger();
    if (!waitFor([&] {
        return stack->toPlainText().contains("SP $FC")
            && stack->toPlainText().contains("[00] 39");
    })) return 32;
    traceEnabled->setChecked(false);
    QTemporaryDir traceTemp;
    if (!traceTemp.isValid()) return 44;
    const auto tracePath = traceTemp.filePath("trace.csv");
    emit window.exportTraceRequested(tracePath);
    if (!waitFor([&] { return QFile::exists(tracePath); })) return 45;
    QFile traceFile(tracePath);
    if (!traceFile.open(QIODevice::ReadOnly)) return 46;
    const auto traceBytes = traceFile.readAll();
    if (!traceBytes.startsWith("cycles,pc,opcode,a,x,y,sp,p\n")
        || !traceBytes.contains(",0300,A9,39,")) return 47;
    clearTrace->trigger();
    if (!waitFor([&] { return !trace->toPlainText().contains("0300 A9 39"); })) return 43;
    emit window.loadRamRequested(QByteArray(reinterpret_cast<const char*>(branchCode), 6), 0x0400, true);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0400")
                           && disassembly->toPlainText().contains("BRA  $0404"); })) return 59;
    cursor = disassembly->textCursor();
    cursor.movePosition(QTextCursor::Start);
    for (int i = 0; i < 4; ++i) cursor.movePosition(QTextCursor::NextBlock);
    if (!cursor.block().text().contains("0404")) return 60;
    disassembly->setTextCursor(cursor);
    runToCursor->click();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0404")
                           && window.statusBar()->currentMessage().contains("REACHED $0404"); })) return 61;
    reset->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $E000"); })) return 15;
    step->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $E002"); })) return 3;
    accessAddress->setText("CF00");
    accessEnd->setText("CF07");
    accessType->setCurrentIndex(accessType->findData(2));
    accessAdd->click();
    if (accessList->count() != 1) return 56;
    speed->setCurrentIndex(0);
    run->trigger();
    if (!waitFor([&] {
        return registers->toPlainText().contains("PC  $E005")
            && registers->toPlainText().contains("STATE   PAUSED")
            && window.statusBar()->currentMessage().contains("WRITE $CF00 = $41");
    })) return 16;
    if (!waitFor([&] { return videoLog->toPlainText().contains("$CF00    DATA         $41"); })) return 62;
    videoLogEnabled->setChecked(false);
    videoLogClear->click();
    if (!waitFor([&] { return !videoLog->toPlainText().contains("$CF00    DATA"); })) return 63;
    accessList->setCurrentRow(0);
    accessRemove->click();
    if (accessList->count() != 0) return 57;
    emit window.breakpointRequested(0xe005, true);
    run->trigger();
    if (!waitFor([&] {
        return window.statusBar()->currentMessage().contains("BREAKPOINT AT $E005");
    })) return 58;
    emit window.breakpointRequested(0xe005, false);
    speed->setCurrentIndex(speed->findData(0));
    run->trigger();
    if (!waitFor([&] {
        return registers->toPlainText().contains("STATE   STP") && serial->toPlainText().contains('B');
    })) return 4;
    if (!waitFor([&] { return picoMemory->toPlainText().contains("0000 CHAR 41 ")
                           && picoMemory->toPlainText().contains("0000 ATTR 02 "); })) return 36;
    emit window.editPicoCellRequested(999, 0xa5, 0x17);
    if (!waitFor([&] { return picoMemory->toPlainText().contains("03E0 CHAR 20 20 20 20 20 20 20 A5")
                           && picoMemory->toPlainText().contains("03E0 ATTR 02 02 02 02 02 02 02 17"); })) return 37;
    emit window.writeMemoryRequested(0x0200, 0x5a);
    emit window.selectMemoryRequested(0x0200);
    if (!waitFor([&] { return memory->toPlainText().contains("0200  5A ")
                           && memory->toPlainText().contains("|Z...............|"); })) return 8;
    watchAddress->setText("0200");
    watchAdd->click();
    if (!waitFor([&] { return watches->toPlainText().contains("$0200    $5A"); })) return 48;
    emit window.writeMemoryRequested(0x0200, 0x7b);
    if (!waitFor([&] { return watches->toPlainText().contains("$0200    $7B"); })) return 49;
    watchRemove->click();
    if (!waitFor([&] { return !watches->toPlainText().contains("$0200"); })) return 50;
    watchAddress->setText("CE00");
    watchAdd->click();
    if (!waitFor([&] { return watches->toPlainText().contains("$CE00    --"); })) return 51;
    watchRemove->click();
    emit window.writeMemoryRequested(0x0200, 0x5a);
    QTemporaryDir temp;
    if (!temp.isValid()) return 9;
    const auto romDump = temp.filePath("rom.bin");
    emit window.dumpRomRequested(romDump);
    if (!waitFor([&] { return QFile::exists(romDump); })) return 117;
    QFile romDumpFile(romDump);
    if (!romDumpFile.open(QIODevice::ReadOnly) || romDumpFile.readAll() != rom) return 118;
    const auto videoDump = temp.filePath("picomemory.bin");
    emit window.dumpPicoMemoryRequested(videoDump);
    if (!waitFor([&] { return QFile::exists(videoDump); })) return 97;
    QFile videoDumpFile(videoDump);
    if (!videoDumpFile.open(QIODevice::ReadOnly)) return 98;
    const auto savedVideo = videoDumpFile.readAll();
    if (savedVideo.size() != 2000 || savedVideo[0] != 'A'
        || static_cast<unsigned char>(savedVideo[999]) != 0xa5
        || static_cast<unsigned char>(savedVideo[1999]) != 0x17) return 99;
    auto editedVideo = savedVideo;
    editedVideo[0] = 'Q';
    editedVideo[1000] = '\x44';
    emit window.loadPicoMemoryRequested(editedVideo);
    if (!waitFor([&] { return picoMemory->toPlainText().contains("0000 CHAR 51 ")
                           && picoMemory->toPlainText().contains("0000 ATTR 44 "); })) return 100;
    emit window.loadPicoMemoryRequested(savedVideo);
    if (!waitFor([&] { return picoMemory->toPlainText().contains("0000 CHAR 41 ")
                           && picoMemory->toPlainText().contains("0000 ATTR 02 "); })) return 101;
    const auto dump = temp.filePath("ram.bin");
    emit window.dumpRamRequested(dump);
    if (!waitFor([&] { return QFile::exists(dump); })) return 10;
    QFile dumpFile(dump);
    if (!dumpFile.open(QIODevice::ReadOnly) || !dumpFile.seek(0x0200)
        || dumpFile.read(1) != QByteArray(1, char(0x5a)) || dumpFile.size() != 0xc000) return 11;
    const auto rangeDump = temp.filePath("range.bin");
    emit window.dumpRamRangeRequested(rangeDump, 0x0200, 0x0200);
    if (!waitFor([&] { return QFile::exists(rangeDump); })) return 105;
    QFile rangeDumpFile(rangeDump);
    if (!rangeDumpFile.open(QIODevice::ReadOnly) || rangeDumpFile.readAll() != QByteArray(1, char(0x5a))) return 106;
    emit window.selectMemoryRequested(0xce00);
    if (!waitFor([&] { return memory->toPlainText().contains("CE00  -- --")
                           && memory->toPlainText().contains("|????????????????|"); })) return 12;
    if (!waitFor([&] {
        const auto image = video->grab().toImage();
        for (int y = 40; y < 56; ++y)
            for (int x = 0; x < 16; ++x)
                if (qGreen(image.pixel(x, y)) > 0) return true;
        return false;
    })) return 5;
    video->close();
    if (video->isVisible()) return 6;
    onTopVideo->trigger();
    if (video->isVisible() || !(video->windowFlags() & Qt::WindowStaysOnTopHint)) return 93;
    videoAction->trigger();
    if (!video->isVisible()) return 7;
    fullscreenVideo->trigger();
    if (!video->isFullScreen()) return 21;
    onTopVideo->trigger();
    if (!video->isVisible() || !video->isFullScreen()
        || (video->windowFlags() & Qt::WindowStaysOnTopHint)) return 94;
    fullscreenVideo->trigger();
    if (video->isFullScreen()) return 22;
    QString frameError;
    const auto framePath = temp.filePath("pico.png");
    if (!video->saveFrame(framePath, frameError)) return 23;
    const QImage savedFrame(framePath);
    if (savedFrame.size() != QSize(320, 240)) return 24;
    bool coloredPixel = false;
    for (int y = 20; y < 28; ++y)
        for (int x = 0; x < 8; ++x)
            coloredPixel |= qGreen(savedFrame.pixel(x, y)) > 0;
    if (!coloredPixel) return 25;

    rom[0] = static_cast<char>(0x80);
    rom[1] = static_cast<char>(0xfe);
    emit window.loadRequested(rom);
    if (!waitFor([&] {
        return registers->toPlainText().contains("PC  $E000")
            && registers->toPlainText().contains("STATE   PAUSED");
    })) return 17;
    auto cycles = [&]() {
        const auto match = QRegularExpression("CYCLES\\s+(\\d+)").match(registers->toPlainText());
        return match.hasMatch() ? match.captured(1).toULongLong() : 0ULL;
    };
    const auto initialCycles = cycles();
    speed->setCurrentIndex(0);
    QElapsedTimer measured;
    measured.start();
    run->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("STATE   RUNNING"); })) return 18;
    while (measured.elapsed() < 650) {
        QCoreApplication::processEvents();
        QThread::msleep(1);
    }
    const auto rate = QRegularExpression("EFFECTIVE\\s+(\\d+) HZ").match(registers->toPlainText());
    if (!rate.hasMatch() || rate.captured(1).toULongLong() == 0
        || rate.captured(1).toULongLong() > 220000) return 41;
    pause->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("STATE   PAUSED"); })) return 19;
    const auto elapsed = static_cast<quint64>(measured.elapsed());
    const auto executed = cycles() - initialCycles;
    if (executed == 0 || executed > elapsed * 200 + 10000) return 20;
    QByteArray sent;
    QObject::connect(&window, &MainWindow::serialRequested, &window,
                     [&sent](const QByteArray& data) { sent += data; });
    rawSerial->setChecked(true);
    QKeyEvent a(QEvent::KeyPress, Qt::Key_A, Qt::NoModifier, "a");
    QKeyEvent controlR(QEvent::KeyPress, Qt::Key_R, Qt::ControlModifier);
    QKeyEvent enter(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier);
    QCoreApplication::sendEvent(serial, &a);
    QCoreApplication::sendEvent(serial, &controlR);
    QCoreApplication::sendEvent(serial, &enter);
    if (sent != QByteArray("a\x12\r", 3)) return 33;
    QKeyEvent invalid(QEvent::KeyPress, Qt::Key_unknown, Qt::NoModifier, QString::fromUtf8("\xe2\x82\xac"));
    QCoreApplication::sendEvent(serial, &invalid);
    if (sent.size() != 3 || !window.statusBar()->currentMessage().contains("UTF-8")) return 34;
    QKeyEvent tab(QEvent::KeyPress, Qt::Key_Tab, Qt::NoModifier);
    QKeyEvent up(QEvent::KeyPress, Qt::Key_Up, Qt::NoModifier);
    QCoreApplication::sendEvent(serial, &tab);
    QCoreApplication::sendEvent(serial, &up);
    if (sent != QByteArray("a\x12\r\t\x1b[A", 7)) return 128;
    rawSerial->setChecked(false);
    serialEntry->setText("OK");
    QCoreApplication::sendEvent(serialEntry, &enter);
    if (sent != QByteArray("a\x12\r\t\x1b[AOK\r", 10)) return 35;
    sent.clear();
    rawSerial->setChecked(true);
    QKeyEvent altGrDollar(QEvent::KeyPress, Qt::Key_4, Qt::ControlModifier | Qt::AltModifier, "$");
    QKeyEvent groupSwitch(QEvent::KeyPress, Qt::Key_V, Qt::GroupSwitchModifier, "@");
    QKeyEvent numpad5(QEvent::KeyPress, Qt::Key_5, Qt::KeypadModifier, "5");
    QKeyEvent numpadPlus(QEvent::KeyPress, Qt::Key_Plus, Qt::KeypadModifier, "+");
    QKeyEvent numpadEnter(QEvent::KeyPress, Qt::Key_Enter, Qt::KeypadModifier, "\r");
    QCoreApplication::sendEvent(serial, &altGrDollar);
    QCoreApplication::sendEvent(serial, &groupSwitch);
    QCoreApplication::sendEvent(serial, &numpad5);
    QCoreApplication::sendEvent(serial, &numpadPlus);
    QCoreApplication::sendEvent(serial, &numpadEnter);
    if (sent != QByteArray("$@5+\r")) return 133;
    QKeyEvent shortcut(QEvent::ShortcutOverride, Qt::Key_4, Qt::ControlModifier | Qt::AltModifier, "$");
    shortcut.setAccepted(false);
    QCoreApplication::sendEvent(serial, &shortcut);
    if (!shortcut.isAccepted()) return 134;
    QKeyEvent latin1(QEvent::KeyPress, Qt::Key_unknown, Qt::NoModifier, QString::fromUtf8("\xc3\xa9"));
    QCoreApplication::sendEvent(serial, &latin1);
    if (sent != QByteArray("$@5+\r\xe9", 6)) return 135;
    QKeyEvent czech(QEvent::KeyPress, Qt::Key_unknown, Qt::NoModifier, QString::fromUtf8("\xc4\x9b"));
    QCoreApplication::sendEvent(serial, &czech);
    if (sent.size() != 6 || !terminalStatus->text().contains("UTF-8")) return 136;
    serialEncoding->setCurrentIndex(1);
    QCoreApplication::sendEvent(serial, &czech);
    QInputMethodEvent composed;
    composed.setCommitString(QString::fromUtf8("\xc4\x8d"));
    QCoreApplication::sendEvent(serial, &composed);
    if (sent.mid(6) != QByteArray("\xc4\x9b\xc4\x8d", 4)) return 137;
    rawSerial->setChecked(false);
    serialEntry->setText(QString::fromUtf8("\xc5\xbe"));
    QCoreApplication::sendEvent(serialEntry, &enter);
    if (!sent.endsWith(QByteArray("\xc5\xbe\r", 3))) return 138;
    serial->clear();
    emit uploader->output(QByteArray("\xc4", 1));
    if (!serial->toPlainText().isEmpty()) return 139;
    emit uploader->output(QByteArray("\x8d\r", 2));
    emit uploader->output(QByteArray("\n", 1));
    if (serial->toPlainText() != QString::fromUtf8("\xc4\x8d\n")) return 140;
    emit uploader->output(QByteArray("\xff", 1));
    if (!terminalStatus->text().contains("Invalid UTF-8")) return 141;
    serial->clear();
    emit uploader->output(QByteArray("\xc4", 1));
    targetSelector->setCurrentIndex(2);
    targetSelector->setCurrentIndex(0);
    emit uploader->output("Q");
    if (serial->toPlainText() != "Q") return 146;
    emit uploader->output(QByteArray("\xc4", 1));
    clearTerminal->click();
    emit uploader->output("R");
    if (serial->toPlainText() != "R") return 147;
    serialEncoding->setCurrentIndex(0);
    serial->clear();
    rawSerial->setChecked(true);
    emit uploader->output("before\r\n\x1b[?10");
    emit uploader->output("49h\x1b[2J\x1b[5;10H\x1b[37;44mHello");
    auto* screen = window.findChild<QPlainTextEdit*>("serialScreen");
    if (!screen || !screen->toPlainText().contains("Hello") || serial->toPlainText() != "before\n") return 159;
    sent.clear();
    QKeyEvent f5(QEvent::KeyPress, Qt::Key_F5, Qt::NoModifier);
    QKeyEvent pgup(QEvent::KeyPress, Qt::Key_PageUp, Qt::NoModifier);
    QKeyEvent del(QEvent::KeyPress, Qt::Key_Delete, Qt::NoModifier);
    QCoreApplication::sendEvent(screen, &f5);
    QCoreApplication::sendEvent(screen, &pgup);
    QCoreApplication::sendEvent(screen, &del);
    if (sent != QByteArray("\x1b[15~\x1b[5~\x1b[3~")) return 160;
    emit uploader->output("\x1b[?1049lafter");
    if (serial->toPlainText() != "before\nafter" || screen->isVisible()) return 161;
    serial->clear();
    rawSerial->setChecked(false);
    unsigned requestedHz = 0;
    QObject::connect(&window, &MainWindow::speedRequested, &window,
                     [&requestedHz](unsigned value) { requestedHz = value; });
    speed->setCurrentIndex(0);
    QTimer::singleShot(0, &window, [] {
        if (auto* dialog = qobject_cast<QInputDialog*>(QApplication::activeModalWidget())) {
            dialog->setIntValue(2500000);
            dialog->accept();
        }
    });
    QTimer::singleShot(2000, &window, [] {
        if (auto* dialog = qobject_cast<QInputDialog*>(QApplication::activeModalWidget())) dialog->reject();
    });
    speed->setCurrentIndex(speed->findData(-1));
    if (requestedHz != 2500000 || !speed->currentText().contains("2500000")) return 39;
    speed->setCurrentIndex(3);
    QTimer::singleShot(0, &window, [] {
        if (auto* dialog = qobject_cast<QInputDialog*>(QApplication::activeModalWidget())) dialog->reject();
    });
    speed->setCurrentIndex(speed->findData(-1));
    if (speed->currentIndex() != 3 || requestedHz != 1000000) return 40;
    QByteArray spriteProgram;
    for (const auto byte : std::initializer_list<unsigned char>{0x1b, 2, 3, 0x2c, 1, 11, 1, 0x1b, 0x7f}) {
        spriteProgram.append(char(0xa9));
        spriteProgram.append(char(byte));
        spriteProgram.append(char(0x8d));
        spriteProgram.append(char(0x00));
        spriteProgram.append(char(0xcf));
    }
    const auto appendSpriteWrite = [&spriteProgram](unsigned char byte) {
        spriteProgram.append(char(0xa9)); spriteProgram.append(char(byte));
        spriteProgram.append(char(0x8d)); spriteProgram.append(char(0)); spriteProgram.append(char(0xcf));
    };
    for (const auto byte : std::initializer_list<unsigned char>{0x1b, 1, 0, 10, 0, 20, 5})
        appendSpriteWrite(byte);
    for (unsigned char byte = 0; byte < 32; ++byte) appendSpriteWrite(byte);
    appendSpriteWrite(1);
    spriteProgram.append(char(0xdb));
    emit window.loadRamRequested(spriteProgram, 0x0500, true);
    if (!waitFor([&] { return registers->toPlainText().contains("PC  $0500"); })) return 69;
    videoLogEnabled->setChecked(true);
    run->trigger();
    if (!waitFor([&] { return registers->toPlainText().contains("STATE   STP")
                           && videoLog->toPlainText().contains("SPRITE 3 X 300 Y 11 ENABLE $01 applied by model")
                           && videoLog->toPlainText().contains("OPCODE $7F unknown opcode")
                           && videoLog->toPlainText().contains("Bitmap: 00 01 02 03"); })) return 70;
    auto* watchDock = window.findChild<QDockWidget*>("Watch bytes");
    if (!watchDock) return 54;
    watchDock->hide();
    integerVideo->setChecked(true);
    smoothVideo->setChecked(true);
    onTopVideo->setChecked(true);
    spriteProtocol->setChecked(false);
    terminal->resize(720, 440);
    window.close();
    MainWindow restored(QSettings::IniFormat);
    restored.show();
    auto* restoredWatchDock = restored.findChild<QDockWidget*>("Watch bytes");
    if (!restoredWatchDock || !restoredWatchDock->isHidden()) return 55;
    auto* restoredTerminal = restored.findChild<QWidget*>("serialTerminal");
    auto* restoredTerminalAction = restored.findChild<QAction*>("terminalAction");
    auto* restoredRaw = restored.findChild<QCheckBox*>("rawSerial");
    if (!restoredTerminal || !restoredTerminalAction || !restoredRaw
        || restoredTerminal->size() != QSize(720, 440)) return 129;
    const auto restoredAction = [&restored](const char* name) { return restored.findChild<QAction*>(name); };
    if (!restoredAction("integerVideo") || !restoredAction("integerVideo")->isChecked()
        || !restoredAction("smoothVideo") || !restoredAction("smoothVideo")->isChecked()
        || !restoredAction("onTopVideo") || !restoredAction("onTopVideo")->isChecked()
        || !restoredAction("spriteProtocol") || restoredAction("spriteProtocol")->isChecked()) return 115;
    const auto appartusPath = qEnvironmentVariable("P65_TEST_APPARTUS_ROM");
    if (!appartusPath.isEmpty()) {
        QFile appartus(appartusPath);
        if (!appartus.open(QIODevice::ReadOnly) || appartus.size() != 8192) return 64;
        const auto firmware = appartus.readAll();
        if (appartus.error() != QFileDevice::NoError || firmware.size() != 8192) return 65;
        auto* output = restored.findChild<QPlainTextEdit*>("serialLog");
        auto* input = restored.findChild<SerialEntry*>("serialEntry");
        auto* restoredRun = restored.findChild<QAction*>("run");
        auto* restoredSpeed = restored.findChild<QComboBox*>("speed");
        if (!output || !input || !restoredRun || !restoredSpeed) return 66;
        restoredSpeed->setCurrentIndex(restoredSpeed->findData(0));
        emit restored.loadRequested(firmware);
        restoredRun->trigger();
        if (!waitFor([&] { return output->toPlainText().contains("AppartusOS")
                               && output->toPlainText().contains("> "); })) return 67;
        const auto keyboardStart = output->toPlainText().size();
        QCoreApplication::sendEvent(output, &altGrDollar);
        if (!waitFor([&] { return output->toPlainText().mid(keyboardStart).contains('$'); })) return 142;
        QCoreApplication::sendEvent(output, &numpad5);
        if (!waitFor([&] { return output->toPlainText().mid(keyboardStart).contains("$5"); })) return 143;
        QKeyEvent backspace(QEvent::KeyPress, Qt::Key_Backspace, Qt::NoModifier);
        QCoreApplication::sendEvent(output, &backspace);
        if (!waitFor([&] { return output->toPlainText().endsWith('$'); })) return 144;
        QCoreApplication::sendEvent(output, &backspace);
        QCoreApplication::sendEvent(output, &enter);
        if (!waitFor([&] { return output->toPlainText().mid(keyboardStart).contains("> "); })) return 145;
        const auto previousLength = output->toPlainText().size();
        restoredRaw->setChecked(false);
        input->setText("VER");
        QKeyEvent enter(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier, "\r");
        QApplication::sendEvent(input, &enter);
        if (!waitFor([&] {
            const auto response = output->toPlainText().mid(previousLength);
            return response.contains("AppartusOS") && response.contains("> ");
        })) return 68;
        auto* restoredUploader = restored.findChild<Uploader*>("uploader");
        auto* autoRun = restored.findChild<QCheckBox*>("uploadAutoRun");
        if (!restoredUploader || !autoRun) return 117;
        const auto uploadPath = settingsTemp.filePath("program.hex");
        {
            QFile file(uploadPath);
            if (!file.open(QIODevice::WriteOnly)
                || file.write(":01300000606F\n:00000001FF\n") != 26) return 118;
        }
        bool uploadDone = false, uploadOk = false;
        QObject::connect(restoredUploader, &Uploader::uploadFinished, &restored,
                         [&](bool ok, const QString&) { uploadDone = true; uploadOk = ok; });
        autoRun->setChecked(true);
        restoredTerminal->close();
        if (!restoredUploader->startUpload(uploadPath)) return 119;
        if (!waitFor([&] { return uploadDone; }) || !uploadOk) return 120;
        if (restoredTerminal->isVisible()) return 130;
        restoredTerminalAction->trigger();
        if (!restoredTerminal->isVisible()) return 131;
        if (!waitFor([&] { return output->toPlainText().contains("RUN PROGRAM"); })) return 122;
        emit restored.selectMemoryRequested(0x3000);
        auto* restoredMemory = restored.findChild<QPlainTextEdit*>("memory");
        if (!restoredMemory || !waitFor([&] {
                return restoredMemory->toPlainText().contains("3000  60 ");
            })) return 121;
        auto* restoredPause = restored.findChild<QAction*>("pause");
        auto* restoredRegisters = restored.findChild<QPlainTextEdit*>("registers");
        auto* restoredPicoMemory = restored.findChild<QPlainTextEdit*>("picoMemory");
        if (!restoredPause || !restoredRegisters || !restoredPicoMemory) return 71;
        restoredPause->trigger();
        if (!waitFor([&] { return restoredRegisters->toPlainText().contains("STATE   PAUSED"); })) return 72;
        QByteArray picoProgram(0x25, char(0));
        const unsigned char apiCode[] = {
            0x20, 0x51, 0xff,       // JSR OS_FIO_INIT
            0xa9, 0x20, 0xa2, 0x10, // name at $1020
            0x20, 0x54, 0xff,       // JSR OS_FOPEN
            0xb0, 0x0e,             // BCS failure
            0xaa, 0xa9, 0x50,       // TAX; LDA #'P'
            0x20, 0x5d, 0xff,       // JSR OS_FPUTC
            0xb0, 0x06,             // BCS failure
            0xa9, 0x56,             // LDA #'V'
            0x20, 0x60, 0xff,       // JSR PICO_PUTC
            0xdb, 0xdb              // STP; failure: STP
        };
        for (std::size_t i = 0; i < sizeof(apiCode); ++i) picoProgram[static_cast<qsizetype>(i)] = char(apiCode[i]);
        picoProgram.replace(0x20, 5, QByteArray("PICO\0", 5));
        emit restored.loadRamRequested(picoProgram, 0x1000, true);
        if (!waitFor([&] { return restoredRegisters->toPlainText().contains("PC  $1000"); })) return 73;
        restoredRun->trigger();
        if (!waitFor([&] { return restoredRegisters->toPlainText().contains("STATE   STP")
                               && restoredPicoMemory->toPlainText().contains("0000 CHAR 50 56 "); })) return 74;
    }
    restored.close();
    return 0;
}
#endif

#include "desktop.moc"

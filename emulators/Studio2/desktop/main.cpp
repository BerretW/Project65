#include "device_manager.hpp"
#include "device_package.hpp"
#include "uploader.hpp"
#include "../../common/serial_terminal_qt.hpp"
#include "p65/disassembler.hpp"
#include "p65/intel_hex.hpp"
#include "p65/machine.hpp"
#include "p65/prg.hpp"
#include "p65/srecord.hpp"
#include "studio2/machine_designer.hpp"
#include "studio2/profile_loader.hpp"

#include <QApplication>
#include <QAbstractItemView>
#include <QAction>
#include <QApplication>
#include <QClipboard>
#include <QCoreApplication>
#include <QComboBox>
#include <QDockWidget>
#include <QFile>
#include <QFileDialog>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QHeaderView>
#include <QImage>
#include <QInputDialog>
#include <QLabel>
#include <QLineEdit>
#include <QKeyEvent>
#include <QMainWindow>
#include <QMenu>
#include <QMenuBar>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QPixmap>
#include <QSignalBlocker>
#include <QStatusBar>
#include <QStackedWidget>
#include <QTextCharFormat>
#include <QFont>
#include <QColor>
#include <QTableWidget>
#include <QTimer>
#include <QToolBar>
#include <QTreeWidget>
#include <QTextCursor>
#include <QVBoxLayout>
#include <QWidget>

#include <array>
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <limits>
#include <memory>
#include <nlohmann/json.hpp>
#include <optional>
#include <span>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

constexpr auto kDark = "#1b2225";
constexpr auto kPanel = "#242d30";
constexpr auto kLine = "#465356";
constexpr auto kText = "#dce5df";
constexpr auto kMuted = "#91a19a";
constexpr auto kBoard = "#8baa83";
constexpr auto kCopper = "#cf9563";

QString hexValue(unsigned value, int width = 2) {
    return QString("%1").arg(value, width, 16, QLatin1Char('0')).toUpper();
}

std::uint32_t parseAddress(const nlohmann::json& value) {
    if (value.is_number_unsigned() || value.is_number_integer())
        return value.get<std::uint32_t>();
    if (value.is_string()) {
        const auto text = value.get<std::string>();
        const auto prefixed = text.starts_with("0x") || text.starts_with("0X");
        const auto digits = prefixed ? text.substr(2) : text;
        std::size_t consumed = 0;
        const auto parsed = std::stoul(digits, &consumed, prefixed ? 16 : 10);
        if (digits.empty() || consumed != digits.size() ||
            parsed > std::numeric_limits<std::uint32_t>::max())
            throw std::invalid_argument("Profile address is not a 32-bit integer.");
        return static_cast<std::uint32_t>(parsed);
    }
    throw std::invalid_argument("Profile address must be an integer or string.");
}

bool readBoundedFile(const std::filesystem::path& path,
                     std::size_t limit,
                     std::string& content,
                     std::string& error) {
    std::error_code fileError;
    const auto size = std::filesystem::file_size(path, fileError);
    if (fileError || size > limit) {
        error = "File is unavailable or exceeds its size limit.";
        return false;
    }
    std::ifstream file(path, std::ios::binary);
    if (!file) {
        error = "Could not open the file.";
        return false;
    }
    std::string replacement(static_cast<std::size_t>(size), '\0');
    if (size != 0) {
        file.read(replacement.data(), static_cast<std::streamsize>(size));
        if (!file || file.gcount() != static_cast<std::streamsize>(size)) {
            error = "File changed or could not be read completely.";
            return false;
        }
    }
    char extra = 0;
    if (file.get(extra)) {
        error = "File grew beyond its size limit while being read.";
        return false;
    }
    if (file.bad()) {
        error = "File read failed.";
        return false;
    }
    content = std::move(replacement);
    return true;
}

QString statusText(const p65::Registers& registers) {
    return QString("PC $%1   A $%2   X $%3   Y $%4   SP $%5   P $%6   cycles %7   instructions %8")
        .arg(hexValue(registers.pc, 4))
        .arg(hexValue(registers.a))
        .arg(hexValue(registers.x))
        .arg(hexValue(registers.y))
        .arg(hexValue(registers.sp))
        .arg(hexValue(registers.p))
        .arg(registers.cycles)
        .arg(registers.instructions);
}

class Studio2Window final : public QMainWindow {
    struct LuaMapping {
        std::string packageId;
        std::uint16_t baseAddress;
        std::uint16_t size;
    };

    struct PreparedLuaMapping {
        std::string instanceId;
        studio2::DevicePackageInfo package;
        std::string script;
        std::uint16_t baseAddress;
        std::uint16_t size;
    };

public:
    Studio2Window()
        : machine_(std::make_unique<p65::Machine>(p65::BoardRevision::V11_2_1)) {
        machine_->configureBoard(p65::BoardRevision::V11_2_1, 15);
        setWindowTitle("Project65 Studio2");
        resize(1440, 900);
        setStyleSheet(QStringLiteral(
            "QMainWindow,QWidget{background:%1;color:%2;font:10pt 'Segoe UI';}"
            "QMenuBar,QMenu,QToolBar{background:%3;color:%2;}"
            "QMenu::item:selected,QTabBar::tab:selected{background:%4;color:%1;}"
            "QDockWidget::title{background:%3;padding:6px;color:%5;}"
            "QTableWidget,QTreeWidget,QPlainTextEdit,QLineEdit,QComboBox{"
            "background:%1;color:%2;border:1px solid %6;selection-background-color:%4;}"
            "QHeaderView::section{background:%3;color:%5;border:0;padding:5px;}"
            "QPushButton{background:%3;color:%2;border:1px solid %6;padding:6px 12px;}"
            "QPushButton:hover{border-color:%5;}QPushButton:pressed{background:%4;}"
            "QStatusBar{background:%3;color:%5;}"
        ).arg(kDark, kText, kPanel, kBoard, kCopper, kLine));

        makeCentralTabs();
        makeActions();
        makeDocks();
        refreshLuaAddresses();
        refreshTopology();

        refreshTimer_.setInterval(250);
        connect(&refreshTimer_, &QTimer::timeout, this, [this] {
            if (running_) {
                if (!uploader_->isEmulator() || !uploader_->isUploading())
                    executeBatch(1200);
                refreshViews();
            }
        });
        refreshTimer_.start();
        uploadTimer_.setInterval(10);
        connect(&uploadTimer_, &QTimer::timeout, this, [this] {
            if (running_ && uploader_->isEmulator() && uploader_->isUploading()) {
                executeBatch(10000);
                refreshSerial();
            }
        });
        uploadTimer_.start();
        machine_->enableTrace(true);
        statusBar()->showMessage("No ROM loaded. Open a board profile and ROM to begin.");
        refreshViews();
        loadStartupRom();
    }

private:
    std::unique_ptr<p65::Machine> machine_;
    studio2::MachineDesigner designer_;
    studio2::DeviceManager deviceManager_;
    studio2::DesignerProfile designerProfile_;
    studio2::DevicePackageInfo selectedPackage_;
    std::unordered_map<std::string, LuaMapping> luaMappings_;
    QString profileId_;
    QString profilePath_;
    bool running_ = false;
    bool refreshing_ = false;
    QTimer refreshTimer_;
    QTimer uploadTimer_;

    QTabWidget* workspace_ = nullptr;
    QPlainTextEdit* disassembly_ = nullptr;
    QLabel* video_ = nullptr;
    QTableWidget* registers_ = nullptr;
    QTableWidget* memory_ = nullptr;
    QTableWidget* profileDevices_ = nullptr;
    QTreeWidget* topology_ = nullptr;
    QTreeWidget* packageList_ = nullptr;
    QPlainTextEdit* luaEditor_ = nullptr;
    QPlainTextEdit* trace_ = nullptr;
    QPlainTextEdit* terminalOutput_ = nullptr;
    QPlainTextEdit* terminalScreen_ = nullptr;
    QStackedWidget* terminalStack_ = nullptr;
    QPushButton* terminalLeave_ = nullptr;
    studio2::SerialTerminal ansiTerminal_;
    QLineEdit* terminalInput_ = nullptr;
    Uploader* uploader_ = nullptr;
    QTableWidget* viaRegisters_ = nullptr;
    QLineEdit* memoryAddress_ = nullptr;
    QComboBox* boardChoice_ = nullptr;
    QComboBox* deviceAddress_ = nullptr;
    QPushButton* runButton_ = nullptr;

    void makeCentralTabs() {
        workspace_ = new QTabWidget(this);
        workspace_->setDocumentMode(true);

        disassembly_ = new QPlainTextEdit(workspace_);
        disassembly_->setReadOnly(true);
        disassembly_->setLineWrapMode(QPlainTextEdit::NoWrap);
        disassembly_->setStyleSheet("font:11pt 'Cascadia Mono','Consolas';");
        workspace_->addTab(disassembly_, "Disassembly");

        video_ = new QLabel("Load a ROM to view the PicoVGA output", workspace_);
        video_->setAlignment(Qt::AlignCenter);
        video_->setMinimumSize(640, 480);
        video_->setStyleSheet(QString("background:%1;color:%2;").arg(kDark, kMuted));
        workspace_->addTab(video_, "PicoVGA");

        trace_ = new QPlainTextEdit(workspace_);
        trace_->setReadOnly(true);
        trace_->setLineWrapMode(QPlainTextEdit::NoWrap);
        trace_->setStyleSheet("font:10pt 'Cascadia Mono','Consolas';");
        workspace_->addTab(trace_, "Instruction trace");
        setCentralWidget(workspace_);
    }

    QAction* addAction(QMenu* menu, const QString& text, auto callback,
                       QKeySequence shortcut = {}) {
        auto* action = menu->addAction(text);
        if (!shortcut.isEmpty())
            action->setShortcut(shortcut);
        connect(action, &QAction::triggered, this, callback);
        return action;
    }

    void makeActions() {
        auto* file = menuBar()->addMenu("&File");
        addAction(file, "Open machine profile…", [this] { openProfile(); }, QKeySequence::Open);
        addAction(file, "Open ROM…", [this] { openRom(); }, QKeySequence("Ctrl+Shift+O"));
        addAction(file, "Upload program to emulator…", [this] { uploadProgram(); },
                  QKeySequence("Ctrl+U"));
        addAction(file, "Save edited profile…", [this] { saveProfile(); }, QKeySequence::Save);
        file->addSeparator();
        addAction(file, "Exit", [this] { close(); }, QKeySequence::Quit);

        auto* machine = menuBar()->addMenu("&Machine");
        addAction(machine, "Run / pause", [this] { toggleRun(); }, QKeySequence("F5"));
        addAction(machine, "Step instruction", [this] { stepInstruction(); }, QKeySequence("F7"));
        addAction(machine, "Reset", [this] { resetMachine(); }, QKeySequence("Ctrl+F5"));
        addAction(machine, "Attach EXRAM", [this] {
            if (!machine_->enableExram()) {
                reportError("EXRAM requires a V11 board and free chip selects CS8/CS9.");
                return;
            }
            machine_->reset();
            refreshViews();
        });
        addAction(machine, "Detach EXRAM", [this] {
            if (!machine_->enableExram(false))
                reportError("EXRAM is not available on this board.");
            else {
                machine_->reset();
                refreshViews();
            }
        });
        addAction(machine, "Attach EE0 flash image…", [this] {
            const auto path = QFileDialog::getSaveFileName(this, "EE0 SPI flash image (V11 board)",
                "ee0.bin", "Flash image (*.bin);;All files (*)", nullptr,
                QFileDialog::DontConfirmOverwrite);
            if (path.isEmpty()) return;
            try {
                machine_->spi().attach(0, std::filesystem::path(path.toStdU16String()));
            } catch (const std::exception& error) {
                reportError(QString::fromUtf8(error.what()));
            }
        });
        addAction(machine, "Detach EE0 flash", [this] { machine_->spi().detach(0); });

        auto* view = menuBar()->addMenu("&View");
        auto* debug = menuBar()->addMenu("&Debug");

        auto* toolbar = addToolBar("Machine");
        toolbar->setMovable(false);
        toolbar->setVisible(true);
        boardChoice_ = new QComboBox(toolbar);
        boardChoice_->addItem("BigBoard 11-2-1", "v11-2-1");
        boardChoice_->addItem("BigBoard 11-1-1", "v11");
        boardChoice_->addItem("BigBoard 10-2-1", "v10");
        toolbar->addWidget(boardChoice_);
        connect(boardChoice_, qOverload<int>(&QComboBox::currentIndexChanged),
                this, [this](int index) {
            const auto board = index == 0 ? p65::BoardRevision::V11_2_1
                                          : index == 1 ? p65::BoardRevision::V11_1_1
                                                       : p65::BoardRevision::V10_2_1;
            try {
                const bool exramWasEnabled = machine_->exramEnabled();
                if (p65::isV11Revision(board))
                    machine_->configureBoard(board, 15);
                else
                    machine_->configureBoard(board);
                if (exramWasEnabled && p65::isV11Revision(board))
                    machine_->enableExram();
                machine_->reset();
                refreshLuaAddresses();
                refreshViews();
            } catch (const std::exception& error) {
                const QSignalBlocker blocker(boardChoice_);
                boardChoice_->setCurrentIndex(
                    machine_->boardRevision() == p65::BoardRevision::V11_2_1 ? 0
                    : machine_->boardRevision() == p65::BoardRevision::V11_1_1 ? 1 : 2);
                reportError(QString::fromUtf8(error.what()));
            }
        });
        runButton_ = new QPushButton("Run", toolbar);
        toolbar->addWidget(runButton_);
        connect(runButton_, &QPushButton::clicked, this, [this] { toggleRun(); });
        auto* step = new QPushButton("Step", toolbar);
        toolbar->addWidget(step);
        connect(step, &QPushButton::clicked, this, [this] { stepInstruction(); });
        auto* reset = new QPushButton("Reset", toolbar);
        toolbar->addWidget(reset);
        connect(reset, &QPushButton::clicked, this, [this] { resetMachine(); });

        addDockMenuAction(view, "CPU registers", "Registers");
        addDockMenuAction(view, "Memory inspector", "Memory");
        addDockMenuAction(view, "Machine topology", "Topology");
        addDockMenuAction(view, "Profile editor", "Profile");
        addDockMenuAction(view, "Device manager", "Devices");
        addDockMenuAction(view, "VIA registers", "VIA");
        addDockMenuAction(view, "Serial terminal", "Terminal");

        addAction(debug, "Add execution breakpoint…", [this] { addBreakpoint(); });
        addAction(debug, "Clear instruction trace", [this] {
            machine_->clearTrace();
            refreshTrace();
        });
    }

    void addDockMenuAction(QMenu* menu, const QString& text, const QString& dockId) {
        auto* action = menu->addAction(text);
        connect(action, &QAction::triggered, this, [this, dockId] {
            if (auto* dock = findChild<QDockWidget*>(dockId))
                dock->show();
        });
    }

    QDockWidget* dock(const QString& title, const QString& id,
                      Qt::DockWidgetArea area, QWidget* content) {
        auto* result = new QDockWidget(title, this);
        result->setObjectName(id);
        result->setWidget(content);
        addDockWidget(area, result);
        return result;
    }

    void makeDocks() {
        makeRegistersDock();
        makeMemoryDock();
        makeTopologyDock();
        makeProfileDock();
        makeDeviceDock();
        makeViaDock();
        makeTerminalDock();
    }

    void makeRegistersDock() {
        registers_ = new QTableWidget(10, 2, this);
        registers_->setHorizontalHeaderLabels({"Register", "Value"});
        registers_->verticalHeader()->hide();
        registers_->horizontalHeader()->setStretchLastSection(true);
        registers_->setEditTriggers(QAbstractItemView::NoEditTriggers);
        dock("CPU registers", "Registers", Qt::RightDockWidgetArea, registers_);
    }

    void makeMemoryDock() {
        auto* panel = new QWidget(this);
        auto* layout = new QVBoxLayout(panel);
        auto* controls = new QHBoxLayout;
        memoryAddress_ = new QLineEdit("0000", panel);
        memoryAddress_->setMaximumWidth(110);
        auto* go = new QPushButton("Go to address", panel);
        controls->addWidget(new QLabel("Address", panel));
        controls->addWidget(memoryAddress_);
        controls->addWidget(go);
        controls->addStretch();
        layout->addLayout(controls);
        memory_ = new QTableWidget(24, 17, panel);
        memory_->setHorizontalHeaderLabels(
            {"Address", "0", "1", "2", "3", "4", "5", "6", "7",
             "8", "9", "A", "B", "C", "D", "E", "F"});
        memory_->verticalHeader()->hide();
        memory_->horizontalHeader()->setSectionResizeMode(QHeaderView::ResizeToContents);
        memory_->setStyleSheet("font:10pt 'Cascadia Mono','Consolas';");
        layout->addWidget(memory_);
        connect(go, &QPushButton::clicked, this, [this] { refreshMemory(); });
        connect(memory_, &QTableWidget::cellChanged, this,
                [this](int row, int column) { writeMemoryCell(row, column); });
        dock("Memory inspector", "Memory", Qt::BottomDockWidgetArea, panel);
    }

    void makeTopologyDock() {
        topology_ = new QTreeWidget(this);
        topology_->setHeaderLabels({"Machine", "Address / detail"});
        topology_->setColumnCount(2);
        topology_->header()->setStretchLastSection(true);
        dock("Machine topology", "Topology", Qt::LeftDockWidgetArea, topology_);
    }

    void makeProfileDock() {
        auto* panel = new QWidget(this);
        auto* layout = new QVBoxLayout(panel);
        auto* actions = new QHBoxLayout;
        auto* add = new QPushButton("Add virtual device", panel);
        auto* remove = new QPushButton("Remove selected", panel);
        actions->addWidget(add);
        actions->addWidget(remove);
        layout->addLayout(actions);
        profileDevices_ = new QTableWidget(0, 4, panel);
        profileDevices_->setHorizontalHeaderLabels({"Instance", "Type", "Base", "Size"});
        profileDevices_->horizontalHeader()->setStretchLastSection(true);
        profileDevices_->setSelectionBehavior(QAbstractItemView::SelectRows);
        layout->addWidget(profileDevices_);
        profileDevices_->setEditTriggers(QAbstractItemView::NoEditTriggers);
        auto* note = new QLabel(
            "Lua devices with a package ID are mapped to the selected board's I/O "
            "decode. Other profile device declarations remain descriptive.",
            panel);
        note->setWordWrap(true);
        note->setStyleSheet(QString("color:%1;").arg(kMuted));
        layout->addWidget(note);
        connect(add, &QPushButton::clicked, this, [this] { addProfileDevice(); });
        connect(remove, &QPushButton::clicked, this, [this] { removeProfileDevice(); });
        dock("Profile editor", "Profile", Qt::LeftDockWidgetArea, panel);
    }

    void makeDeviceDock() {
        auto* panel = new QWidget(this);
        auto* layout = new QVBoxLayout(panel);
        packageList_ = new QTreeWidget(panel);
        packageList_->setHeaderLabels({"Installed Lua packages", "Runtime"});
        layout->addWidget(packageList_);
        auto* controls = new QHBoxLayout;
        auto* scan = new QPushButton("Scan packages", panel);
        auto* activate = new QPushButton("Create instance", panel);
        auto* reload = new QPushButton("Reload selected script", panel);
        auto* remove = new QPushButton("Remove instance", panel);
        controls->addWidget(scan);
        controls->addWidget(activate);
        controls->addWidget(reload);
        controls->addWidget(remove);
        layout->addLayout(controls);
        auto* mapping = new QHBoxLayout;
        mapping->addWidget(new QLabel("Bus address", panel));
        deviceAddress_ = new QComboBox(panel);
        mapping->addWidget(deviceAddress_);
        layout->addLayout(mapping);
        luaEditor_ = new QPlainTextEdit(panel);
        luaEditor_->setPlaceholderText("Select a package to inspect its Lua source.");
        luaEditor_->setStyleSheet("font:10pt 'Cascadia Mono','Consolas';");
        layout->addWidget(luaEditor_);
        auto* note = new QLabel(
            "Lua registers are mapped to free I/O regions. Handlers run synchronously "
            "on the emulation thread and have instruction and memory limits.",
            panel);
        note->setWordWrap(true);
        note->setStyleSheet(QString("color:%1;").arg(kMuted));
        layout->addWidget(note);
        connect(scan, &QPushButton::clicked, this, [this] { scanPackages(); });
        connect(activate, &QPushButton::clicked, this, [this] { activatePackage(); });
        connect(reload, &QPushButton::clicked, this, [this] { reloadPackage(); });
        connect(remove, &QPushButton::clicked, this, [this] { removePackageInstance(); });
        connect(packageList_, &QTreeWidget::currentItemChanged, this,
                [this](QTreeWidgetItem* item) { selectPackage(item); });
        dock("Device manager", "Devices", Qt::RightDockWidgetArea, panel);
        scanPackages();
    }

    void makeViaDock() {
        viaRegisters_ = new QTableWidget(16, 3, this);
        viaRegisters_->setHorizontalHeaderLabels({"Offset", "VIA 1", "VIA 2"});
        viaRegisters_->verticalHeader()->hide();
        viaRegisters_->horizontalHeader()->setStretchLastSection(true);
        viaRegisters_->setEditTriggers(QAbstractItemView::NoEditTriggers);
        dock("VIA register inspector", "VIA", Qt::RightDockWidgetArea, viaRegisters_);
    }

    void makeTerminalDock() {
        auto* panel = new QWidget(this);
        auto* layout = new QVBoxLayout(panel);
        uploader_ = new Uploader(panel);
        uploader_->setObjectName("uploader");
        layout->addWidget(uploader_);
        terminalOutput_ = new QPlainTextEdit(panel);
        terminalOutput_->setObjectName("serialTerminalOutput");
        terminalOutput_->setReadOnly(true);
        terminalOutput_->setStyleSheet("font:10pt 'Cascadia Mono','Consolas';");
        terminalOutput_->setPlaceholderText("Click here and type to send serial input");
        terminalOutput_->setFocusPolicy(Qt::StrongFocus);
        terminalOutput_->installEventFilter(this);
        terminalInput_ = new QLineEdit(panel);
        terminalInput_->setPlaceholderText("Type a line and press Enter");
        terminalStack_ = new QStackedWidget(panel);
        terminalStack_->addWidget(terminalOutput_);
        terminalScreen_ = new QPlainTextEdit(panel);
        terminalScreen_->setObjectName("serialTerminalScreen");
        terminalScreen_->setReadOnly(true);
        terminalScreen_->setLineWrapMode(QPlainTextEdit::NoWrap);
        terminalScreen_->setStyleSheet("font:10pt 'Cascadia Mono','Consolas';background:#000;");
        terminalScreen_->setCursorWidth(0);
        terminalScreen_->installEventFilter(this);
        terminalStack_->addWidget(terminalScreen_);
        layout->addWidget(terminalStack_);
        terminalLeave_ = new QPushButton("Return to serial transcript", panel);
        terminalLeave_->hide();
        layout->addWidget(terminalLeave_);
        connect(terminalLeave_, &QPushButton::clicked, this, [this] {
            ansiTerminal_.leave();
            terminalStack_->setCurrentWidget(terminalOutput_);
            terminalLeave_->hide();
            terminalOutput_->setFocus();
        });
        terminalInput_->hide();
        connect(terminalInput_, &QLineEdit::returnPressed, this, [this] {
            uploader_->sendTerminal(terminalInput_->text().toUtf8() + '\r');
            terminalInput_->clear();
        });
        connect(uploader_, &Uploader::emulatorInput, this, [this](const QByteArray& bytes) {
            if (uploader_->isUploading() && (!running_ || machine_->romImage().empty())) {
                uploader_->emulatorInputFailed("Load a ROM and run the emulator first.");
                statusBar()->showMessage("Load a ROM and run the emulator first.");
                return;
            }
            try {
                const auto* data = reinterpret_cast<const std::uint8_t*>(bytes.constData());
                machine_->sendSerial(std::span<const std::uint8_t>(
                    data, static_cast<std::size_t>(bytes.size())));
            } catch (const std::exception& error) {
                uploader_->emulatorInputFailed(QString::fromUtf8(error.what()));
                statusBar()->showMessage(QString::fromUtf8(error.what()));
            }
        });
        connect(uploader_, &Uploader::message, this, [this](const QString& message) {
            statusBar()->showMessage(message);
        });
        connect(uploader_, &Uploader::output, this, [this](const QByteArray& output) {
            const auto transcript = ansiTerminal_.consume(
                std::string_view(output.constData(), static_cast<std::size_t>(output.size())));
            if (!transcript.empty()) {
                terminalOutput_->moveCursor(QTextCursor::End);
                terminalOutput_->insertPlainText(QString::fromLatin1(
                    transcript.data(), static_cast<qsizetype>(transcript.size())));
            }
            auto* next = ansiTerminal_.active() ? terminalScreen_ : terminalOutput_;
            if (terminalStack_->currentWidget() != next) {
                const bool focused = terminalStack_->currentWidget()->hasFocus();
                terminalStack_->setCurrentWidget(next);
                if (focused) next->setFocus();
            }
            terminalLeave_->setVisible(ansiTerminal_.active());
            if (ansiTerminal_.active()) studio2::renderSerialTerminal(terminalScreen_, ansiTerminal_);
        });
        dock("Serial terminal", "Terminal", Qt::BottomDockWidgetArea, panel);
    }

    void openProfile() {
        const auto path = QFileDialog::getOpenFileName(
            this, "Open machine profile", QString::fromStdString(resourceRoot().string()),
            "Machine profiles (*.json)");
        if (path.isEmpty())
            return;
        if (QFileInfo(path).size() > 1024 * 1024) {
            reportError("Machine profile exceeds the 1 MiB file limit.");
            return;
        }

        const auto result = studio2::loadProfile(path.toStdString());
        if (!result.valid) {
            reportError(QString::fromStdString(result.error));
            return;
        }
        if (!luaMappings_.empty()) {
            reportError("Remove mapped Lua devices before loading another profile.");
            return;
        }
        try {
            std::ifstream file(path.toStdString(), std::ios::binary);
            const auto json = nlohmann::json::parse(file);
            const auto isV11 = result.profileId.find(".v11") != std::string::npos;
            const auto isV11_2 = result.profileId.find(".v11-2-1") != std::string::npos ||
                                 result.profileId.find(".v11_2_1") != std::string::npos;
            const auto revision = isV11_2 ? p65::BoardRevision::V11_2_1
                                : isV11 ? p65::BoardRevision::V11_1_1
                                        : p65::BoardRevision::V10_2_1;
            studio2::DesignerProfile loadedProfile;
            loadedProfile.id = json.at("id").get<std::string>();
            loadedProfile.name = json.at("name").get<std::string>();
            loadedProfile.addressBits =
                json.value("bus", nlohmann::json::object()).value("address_bits", 16u);
            loadedProfile.cpuFrequency =
                json.value("cpu", nlohmann::json::object()).value("frequency", 1000000u);
            for (const auto& memory : json.value("memory", nlohmann::json::array())) {
                loadedProfile.memory.push_back({
                    memory.value("instance", std::string{}),
                    memory.value("type", std::string{}),
                    parseAddress(memory.value("base", nlohmann::json(0))),
                    memory.value("size", 0u)
                });
            }
            std::vector<PreparedLuaMapping> preparedMappings;
            for (const auto& device : json.value("devices", nlohmann::json::array())) {
                const auto instanceId = device.value("instance", std::string{});
                const auto typeId = device.value("type", std::string{});
                const auto baseAddress =
                    parseAddress(device.value("base", nlohmann::json(0)));
                const auto size = device.value("size", 16u);
                const auto packageId = device.value("package", std::string{});
                loadedProfile.devices.push_back(
                    {instanceId, typeId, baseAddress, size, packageId});
                if (typeId == "p65.lua_device") {
                    PreparedLuaMapping prepared;
                    std::string mappingError;
                    if (!prepareLuaMapping(
                            instanceId, packageId, baseAddress, size, revision,
                            prepared, mappingError)) {
                        reportError(QString("Lua mapping %1 is invalid: %2")
                            .arg(QString::fromStdString(instanceId),
                                 QString::fromStdString(mappingError)));
                        return;
                    }
                    preparedMappings.push_back(std::move(prepared));
                }
            }

            studio2::MachineDesigner profileValidator;
            profileValidator.setProfile(loadedProfile);
            const auto validation = profileValidator.validate();
            if (!validation.valid) {
                QString details;
                for (const auto& error : validation.errors)
                    details += QString::fromStdString(error) + '\n';
                reportError("Profile validation failed:\n" + details);
                return;
            }

            p65::Machine mappingValidator(revision);
            if (isV11)
                mappingValidator.configureBoard(revision, 15);
            for (const auto& prepared : preparedMappings) {
                p65::MappedIoDevice device;
                device.instanceId = prepared.instanceId;
                device.baseAddress = prepared.baseAddress;
                device.size = prepared.size;
                device.read = [](std::uint16_t, std::uint8_t&, std::string&) {
                    return true;
                };
                device.write = [](std::uint16_t, std::uint8_t, std::string&) {
                    return true;
                };
                if (!mappingValidator.mapIoDevice(std::move(device))) {
                    reportError(QString("Lua mapping %1 conflicts with this board.")
                        .arg(QString::fromStdString(prepared.instanceId)));
                    return;
                }
            }

            if (isV11)
                machine_->configureBoard(revision, 15);
            else
                machine_->configureBoard(revision);
            profileId_ = QString::fromStdString(result.profileId);
            profilePath_ = path;
            setWindowTitle("Project65 Studio2 — " + profileId_);
            {
                const QSignalBlocker blocker(boardChoice_);
                boardChoice_->setCurrentIndex(isV11 ? 0 : 1);
            }
            designerProfile_ = std::move(loadedProfile);
            designer_.setProfile(designerProfile_);
            std::vector<std::string> installedMappings;
            for (const auto& prepared : preparedMappings) {
                std::string mappingError;
                if (!installLuaMapping(prepared, false, mappingError)) {
                    for (const auto& instance : installedMappings) {
                        std::string ignored;
                        removeLuaMapping(instance, false, ignored);
                    }
                    reportError(QString("Could not activate Lua device %1: %2")
                        .arg(QString::fromStdString(prepared.instanceId),
                             QString::fromStdString(mappingError)));
                    return;
                }
                installedMappings.push_back(prepared.instanceId);
            }
            refreshProfile();
            refreshTopology();
            refreshLuaAddresses();
            statusBar()->showMessage(
                QString("Loaded profile %1 with %2 Lua device mapping(s).")
                    .arg(profileId_)
                    .arg(preparedMappings.size()));
        } catch (const std::exception& error) {
            reportError(QString("Profile could not be opened: %1")
                            .arg(QString::fromUtf8(error.what())));
        }
        refreshViews();
    }

    void loadStartupRom() {
        const std::filesystem::path appDir(QCoreApplication::applicationDirPath().toStdString());
        const std::array<std::filesystem::path, 4> candidates{{
            std::filesystem::path(STUDIO2_FIRMWARE_OUTPUT) / "APPARTUS_OS.bin",
            appDir / ".." / "firmware" / "APPARTUS_OS.bin",
            appDir / ".." / ".." / "firmware" / "APPARTUS_OS.bin",
            appDir / ".." / ".." / ".." / "firmware" / "APPARTUS_OS.bin"
        }};
        for (const auto& romPath : candidates) {
            std::ifstream file(romPath, std::ios::binary);
            if (!file)
                continue;
            std::vector<std::uint8_t> bytes(
                (std::istreambuf_iterator<char>(file)),
                std::istreambuf_iterator<char>());
            try {
                machine_->loadRom(bytes);
                machine_->reset();
                statusBar()->showMessage(
                    QString("Loaded startup ROM: %1")
                        .arg(QString::fromStdString(romPath.filename().string())));
                refreshViews();
                return;
            } catch (const std::exception&) {
            }
        }
    }

    void openRom() {
        const auto path = QFileDialog::getOpenFileName(
            this, "Open ROM image", QString::fromStdString(resourceRoot().string()),
            "ROM images (*.bin *.rom);;All files (*)");
        if (path.isEmpty())
            return;
        const auto size = QFileInfo(path).size();
        if (size <= 0 || size > 16 * 1024) {
            reportError("ROM image must be between 1 byte and 16 KiB.");
            return;
        }
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly)) {
            reportError("Could not read the selected ROM image.");
            return;
        }
        const auto content = file.readAll();
        std::vector<std::uint8_t> bytes;
        bytes.reserve(static_cast<std::size_t>(content.size()));
        for (const auto value : content)
            bytes.push_back(static_cast<std::uint8_t>(value));
        try {
            machine_->loadRom(bytes);
            statusBar()->showMessage(QString("Loaded ROM: %1").arg(QFileInfo(path).fileName()));
        } catch (const std::exception& error) {
            reportError(QString::fromUtf8(error.what()));
        }
        refreshViews();
    }

    void uploadProgram() {
        const auto path = QFileDialog::getOpenFileName(
            this, "Upload program to emulator", {},
            "Program files (*.bin *.hex *.ihex *.srec *.s19 *.mot *.prg);;All files (*)");
        if (path.isEmpty())
            return;

        std::string contents;
        std::string error;
        if (!readBoundedFile(path.toStdString(), 1024 * 1024, contents, error)) {
            reportError(QString("Could not read program: %1")
                            .arg(QString::fromStdString(error)));
            return;
        }

        p65::ProgramImage image;
        std::optional<std::uint16_t> entry;
        const auto extension = QFileInfo(path).suffix().toLower();
        try {
            if (extension == "bin") {
                if (contents.size() != 8192)
                    throw std::invalid_argument(
                        "Raw bootloader binaries must be exactly 8192 bytes.");
                const auto* bytes = reinterpret_cast<const std::uint8_t*>(contents.data());
                image.segments.push_back({
                    0x6000, std::vector<std::uint8_t>(bytes, bytes + contents.size())});
            } else if (extension == "hex" || extension == "ihex") {
                image = p65::parseIntelHex(contents, machine_->ramSize());
            } else if (extension == "srec" || extension == "s19" || extension == "mot") {
                image = p65::parseSRecord(contents);
            } else if (extension == "prg") {
                const auto* bytes = reinterpret_cast<const std::uint8_t*>(contents.data());
                const auto program = p65::parsePrg(
                    std::span<const std::uint8_t>(bytes, contents.size()));
                image.segments.push_back({program.address, program.bytes});
            } else {
                throw std::invalid_argument(
                    "Select a .bin, .hex, .ihex, .srec, .s19, .mot or .prg file.");
            }
        } catch (const std::exception& exception) {
            reportError(QString("Program could not be loaded: %1")
                            .arg(QString::fromUtf8(exception.what())));
            return;
        }

        auto firstAddress = std::numeric_limits<std::uint16_t>::max();
        std::size_t totalBytes = 0;
        for (const auto& segment : image.segments) {
            const auto end = static_cast<std::uint32_t>(segment.address) +
                             static_cast<std::uint32_t>(segment.bytes.size());
            if (segment.bytes.empty() || end > machine_->ramSize()) {
                reportError(QString("Program data at $%1 is outside this board's RAM.")
                                .arg(hexValue(segment.address, 4)));
                return;
            }
            firstAddress = std::min(firstAddress, segment.address);
            totalBytes += segment.bytes.size();
        }
        if (image.entry && *image.entry >= machine_->ramSize()) {
            reportError("Program entry address is outside this board's RAM.");
            return;
        }
        entry = image.entry.value_or(firstAddress);

        running_ = false;
        runButton_->setText("Run");
        for (const auto& segment : image.segments) {
            if (!machine_->loadRam(segment.address, segment.bytes)) {
                reportError(QString("Could not write program data at $%1.")
                                .arg(hexValue(segment.address, 4)));
                refreshViews();
                return;
            }
        }
        if (!machine_->setPc(*entry)) {
            reportError(QString("Loaded %1 bytes into RAM, but the CPU is halted or waiting; "
                                "its PC was not changed.")
                            .arg(totalBytes));
            refreshViews();
            return;
        }
        refreshViews();
        statusBar()->showMessage(
            QString("Uploaded %1 bytes from %2 to RAM; PC set to $%3.")
                .arg(totalBytes)
                .arg(QFileInfo(path).fileName())
                .arg(hexValue(*entry, 4)));
    }

    void saveProfile() {
        const auto validation = designer_.validate();
        if (!validation.valid) {
            QString details;
            for (const auto& error : validation.errors)
                details += QString::fromStdString(error) + '\n';
            reportError("Profile validation failed:\n" + details);
            return;
        }
        auto path = profilePath_;
        if (path.isEmpty())
            path = QFileDialog::getSaveFileName(
                this, "Save machine profile", {}, "Machine profiles (*.json)");
        if (path.isEmpty())
            return;
        if (!designer_.saveJson(path.toStdString())) {
            reportError("Could not write the profile file.");
            return;
        }
        profilePath_ = path;
        designerProfile_ = designer_.profile();
        statusBar()->showMessage("Saved profile " + path);
    }

    void addProfileDevice() {
        bool accepted = false;
        const auto id = QInputDialog::getText(
            this, "Add virtual device", "Instance name", QLineEdit::Normal, {}, &accepted);
        if (!accepted || id.trimmed().isEmpty())
            return;
        bool baseAccepted = false;
        const auto base = QInputDialog::getText(
            this, "Device address", "Base address (hex)", QLineEdit::Normal,
            "CD00", &baseAccepted);
        if (!baseAccepted)
            return;
        try {
            const auto address = static_cast<std::uint32_t>(
                std::stoul(base.toStdString(), nullptr, 16));
            if (!designer_.addDevice(
                    {id.toStdString(), "p65.virtual", address, 1})) {
                reportError("A device with this instance name already exists.");
                return;
            }
            designerProfile_ = designer_.profile();
            refreshProfile();
            refreshTopology();
        } catch (const std::exception&) {
            reportError("Enter a hexadecimal address such as CD00.");
        }
    }

    void removeProfileDevice() {
        const auto row = profileDevices_->currentRow();
        if (row < 0 || static_cast<std::size_t>(row) >= designerProfile_.devices.size())
            return;
        const auto instanceId = designerProfile_.devices[static_cast<std::size_t>(row)].instanceId;
        if (luaMappings_.contains(instanceId)) {
            std::string error;
            if (!removeLuaMapping(instanceId, true, error))
                reportError(QString::fromStdString(error));
            return;
        }
        designer_.removeDevice(instanceId);
        designerProfile_ = designer_.profile();
        refreshProfile();
        refreshTopology();
        refreshLuaAddresses();
    }

    void refreshProfile() {
        const QSignalBlocker blocker(profileDevices_);
        profileDevices_->setRowCount(static_cast<int>(designerProfile_.devices.size()));
        for (std::size_t row = 0; row < designerProfile_.devices.size(); ++row) {
            const auto& device = designerProfile_.devices[row];
            const std::array<QString, 4> values{
                QString::fromStdString(device.instanceId),
                QString::fromStdString(device.typeId),
                "$" + hexValue(device.baseAddress, 4),
                QString::number(device.size)
            };
            for (int col = 0; col < 4; ++col)
                profileDevices_->setItem(static_cast<int>(row), col,
                    new QTableWidgetItem(values[static_cast<std::size_t>(col)]));
        }
    }

    void refreshTopology() {
        topology_->clear();
        auto* cpu = new QTreeWidgetItem(topology_, {"W65C02", "16-bit address / 8-bit data"});
        new QTreeWidgetItem(cpu, {"System bus", "Instruction-timed"});
        new QTreeWidgetItem(cpu, {"Internal RAM", "$0000–$7FFF"});
        if (p65::isV11Revision(machine_->boardRevision())) {
            new QTreeWidgetItem(cpu, {"MMU windows", "$8000–$BFFF (unmodeled)"});
            new QTreeWidgetItem(cpu, {"ACIA", "$C000"});
            new QTreeWidgetItem(cpu, {"VIA", "$C010"});
            new QTreeWidgetItem(cpu, {"IRQ latch", "$C020"});
            new QTreeWidgetItem(cpu, {"ROM", "$C100–$FFFF"});
            if (machine_->picoVgaBase())
                new QTreeWidgetItem(cpu, {"PicoVGA", "$C0F0 (CS15)"});
        } else {
            new QTreeWidgetItem(cpu, {"ACIA", "$C800"});
            new QTreeWidgetItem(cpu, {"VIA 1", "$CC00"});
            new QTreeWidgetItem(cpu, {"VIA 2", "$CC80"});
            new QTreeWidgetItem(cpu, {"ISA video window", "$C000–$C3FF (not emulated)"});
            new QTreeWidgetItem(cpu, {"ROM", "$E000–$FFFF"});
        }
        for (const auto& device : designerProfile_.devices) {
            new QTreeWidgetItem(cpu, {
                QString::fromStdString(device.instanceId),
                QString("$%1–$%2")
                    .arg(hexValue(device.baseAddress, 4))
                    .arg(hexValue(device.baseAddress + device.size - 1, 4))
            });
        }
        topology_->expandAll();
    }

    void scanPackages() {
        packageList_->clear();
        selectedPackage_ = {};
        std::error_code error;
        const auto root = std::filesystem::canonical(
            resourceRoot() / "runtime" / "lua", error);
        if (error) {
            reportError("Lua package directory is unavailable.");
            return;
        }
        std::filesystem::directory_iterator it(root, error);
        const std::filesystem::directory_iterator end;
        if (error) {
            reportError("Cannot scan installed Lua packages.");
            return;
        }
        std::unordered_set<std::string> packageIds;
        for (; it != end; it.increment(error)) {
            if (error) {
                reportError("Error while scanning installed Lua packages.");
                return;
            }
            const auto directory = it->is_directory(error);
            if (error) {
                reportError("Could not inspect a Lua package directory.");
                return;
            }
            if (!directory)
                continue;
            const auto packagePath = std::filesystem::canonical(it->path(), error);
            if (error || packagePath.parent_path() != root) {
                reportError("Lua package directory resolves outside the package root.");
                return;
            }
            studio2::DevicePackageInfo package;
            std::string message;
            if (!studio2::DevicePackageLoader::load(packagePath, package, message)) {
                auto* item = new QTreeWidgetItem(packageList_, {
                    QString::fromStdString(packagePath.filename().string()),
                    QString("Invalid: %1").arg(QString::fromStdString(message))
                });
                item->setDisabled(true);
                continue;
            }
            if (package.runtime != "lua")
                continue;
            if (!packageIds.insert(package.id).second) {
                auto* item = new QTreeWidgetItem(packageList_, {
                    QString::fromStdString(package.name),
                    "Invalid: duplicate package ID"
                });
                item->setDisabled(true);
                continue;
            }
            auto* item = new QTreeWidgetItem(packageList_, {
                QString::fromStdString(package.name),
                QString::fromStdString(package.runtime)
            });
            item->setData(0, Qt::UserRole, QString::fromStdString(packagePath.string()));
            item->setData(1, Qt::UserRole, QString::fromStdString(package.id));
        }
        packageList_->expandAll();
        refreshLuaAddresses();
    }

    bool luaAddressFree(std::uint16_t base, std::uint16_t windowSize) const {
        const auto end = std::uint32_t(base) + windowSize;
        for (const auto& device : designerProfile_.devices) {
            const auto deviceEnd = std::uint64_t(device.baseAddress) + device.size;
            if (std::uint64_t(base) < deviceEnd &&
                std::uint64_t(device.baseAddress) < end)
                return false;
        }
        return true;
    }

    void refreshLuaAddresses() {
        if (!deviceAddress_)
            return;
        const QSignalBlocker blocker(deviceAddress_);
        deviceAddress_->clear();
        deviceAddress_->setEnabled(false);
        if (p65::isV11Revision(machine_->boardRevision())) {
            const auto ioBase = machine_->ioBase();
            if (!ioBase)
                return;
            for (std::uint8_t slot = 3; slot <= 14; ++slot) {
                const auto base = static_cast<std::uint16_t>(*ioBase + slot * 16);
                if (luaAddressFree(base, 16))
                    deviceAddress_->addItem(
                        QString("CS%1  $%2")
                            .arg(static_cast<unsigned>(slot))
                            .arg(hexValue(base, 4)),
                        base);
            }
        } else {
            for (const auto base : {std::uint16_t{0xcd00}, std::uint16_t{0xce00}}) {
                if (luaAddressFree(base, 0x100))
                    deviceAddress_->addItem(
                        QString("Expansion  $%1").arg(hexValue(base, 4)), base);
            }
        }
        deviceAddress_->setEnabled(deviceAddress_->count() != 0);
    }

    void updatePackageStatus(const std::string& packageId) {
        QString status = "Lua";
        for (const auto& [instance, mapping] : luaMappings_) {
            if (mapping.packageId == packageId) {
                status = QString("Mapped at $%1")
                             .arg(hexValue(mapping.baseAddress, 4));
                break;
            }
        }
        for (int index = 0; index < packageList_->topLevelItemCount(); ++index) {
            auto* item = packageList_->topLevelItem(index);
            if (item->data(1, Qt::UserRole).toString().toStdString() == packageId)
                item->setText(1, status);
        }
    }

    bool loadPackageScript(const std::string& packageId,
                           studio2::DevicePackageInfo& package,
                           std::string& script,
                           std::string& error) const {
        std::error_code fileError;
        const auto root = std::filesystem::canonical(
            resourceRoot() / "runtime" / "lua", fileError);
        if (fileError) {
            error = "Lua package directory is unavailable.";
            return false;
        }
        std::filesystem::directory_iterator it(root, fileError);
        const std::filesystem::directory_iterator end;
        if (fileError) {
            error = "Cannot scan installed Lua packages.";
            return false;
        }
        std::optional<std::filesystem::path> packageDirectory;
        std::optional<studio2::DevicePackageInfo> matchedPackage;
        for (; it != end; it.increment(fileError)) {
            if (fileError) {
                error = "Error while scanning installed Lua packages.";
                return false;
            }
            const auto isDirectory = it->is_directory(fileError);
            if (fileError) {
                error = "Could not inspect an installed Lua package directory.";
                return false;
            }
            if (!isDirectory)
                continue;
            studio2::DevicePackageInfo candidate;
            std::string packageError;
            if (!studio2::DevicePackageLoader::load(
                    it->path(), candidate, packageError) ||
                candidate.id != packageId)
                continue;
            if (packageDirectory) {
                error = "The Lua package ID is ambiguous in the installed package store.";
                return false;
            }
            packageDirectory = std::filesystem::canonical(it->path(), fileError);
            if (fileError || packageDirectory->parent_path() != root) {
                error = "Lua package directory resolves outside the package root.";
                return false;
            }
            matchedPackage = std::move(candidate);
        }
        if (!matchedPackage || !packageDirectory) {
            error = "The Lua package referenced by this profile is not installed.";
            return false;
        }
        if (matchedPackage->runtime != "lua") {
            error = "The selected profile package is not a Lua device.";
            return false;
        }
        const std::filesystem::path entry(matchedPackage->entry);
        if (entry.empty() || entry.is_absolute() || entry.filename() != entry) {
            error = "Lua package entry must be a file in its package directory.";
            return false;
        }
        const auto entryPath =
            std::filesystem::canonical(*packageDirectory / entry, fileError);
        if (fileError || entryPath.parent_path() != *packageDirectory ||
            !std::filesystem::is_regular_file(entryPath, fileError) || fileError) {
            error = "Lua package entry must resolve to a file in its package directory.";
            return false;
        }
        if (!readBoundedFile(entryPath, 1024 * 1024, script, error)) {
            error = "Cannot read Lua package entry: " + error;
            return false;
        }
        package = std::move(*matchedPackage);
        return true;
    }

    bool prepareLuaMapping(const std::string& instanceId,
                           const std::string& packageId,
                           std::uint32_t baseAddress,
                           std::uint32_t size,
                           p65::BoardRevision revision,
                           PreparedLuaMapping& prepared,
                           std::string& error) const {
        if (instanceId.empty() || baseAddress > 0xffff || size == 0 ||
            size > 0xffff) {
            error = "Lua device mapping has an invalid instance, address, or size.";
            return false;
        }
        studio2::DevicePackageInfo package;
        std::string script;
        if (!loadPackageScript(packageId, package, script, error))
            return false;
        const auto maximumSize =
            p65::isV11Revision(revision) ? 16u : 256u;
        if (package.registerCount == 0 || size > package.registerCount ||
            size > maximumSize) {
            error = "Lua device register count must fit its mapped I/O region.";
            return false;
        }
        studio2::LuaRuntime validator;
        const auto loadResult = validator.load(script);
        if (!loadResult.ok) {
            error = "Lua package failed to initialize: " + loadResult.error;
            return false;
        }
        prepared = {
            instanceId, std::move(package), std::move(script),
            static_cast<std::uint16_t>(baseAddress),
            static_cast<std::uint16_t>(size)
        };
        return true;
    }

    bool installLuaMapping(const PreparedLuaMapping& prepared,
                           bool addProfileEntry,
                           std::string& error) {
        try {
            if (!deviceManager_.addLuaInstance(
                    prepared.instanceId, prepared.package, prepared.script, error))
                return false;
        } catch (const std::exception& exception) {
            error = exception.what();
            return false;
        }
        auto* runtime = deviceManager_.findLuaRuntime(prepared.instanceId);
        const auto reset = runtime ? runtime->callReset()
                                   : studio2::LuaResult{false, "Lua runtime was not created"};
        if (!reset.ok) {
            deviceManager_.removeInstance(prepared.instanceId);
            error = "Lua device reset failed: " + reset.error;
            return false;
        }
        p65::MappedIoDevice device;
        device.instanceId = prepared.instanceId;
        device.baseAddress = prepared.baseAddress;
        device.size = prepared.size;
        device.read = [this, instance = prepared.instanceId](
                          std::uint16_t offset, std::uint8_t& value,
                          std::string& callbackError) {
            auto* runtime = deviceManager_.findLuaRuntime(instance);
            if (!runtime) {
                callbackError = "Lua runtime is no longer available.";
                return false;
            }
            const auto result = runtime->callRead(offset, value);
            callbackError = result.error;
            return result.ok;
        };
        device.write = [this, instance = prepared.instanceId](
                           std::uint16_t offset, std::uint8_t value,
                           std::string& callbackError) {
            auto* runtime = deviceManager_.findLuaRuntime(instance);
            if (!runtime) {
                callbackError = "Lua runtime is no longer available.";
                return false;
            }
            const auto result = runtime->callWrite(offset, value);
            callbackError = result.error;
            return result.ok;
        };
        device.peek = [this, instance = prepared.instanceId](
                          std::uint16_t offset,
                          std::optional<std::uint8_t>& value,
                          std::string& callbackError) {
            auto* runtime = deviceManager_.findLuaRuntime(instance);
            if (!runtime) {
                callbackError = "Lua runtime is no longer available.";
                return false;
            }
            const auto result = runtime->callPeek(offset, value);
            callbackError = result.error;
            return result.ok;
        };
        device.reset = [this, instance = prepared.instanceId](
                           std::string& callbackError) {
            auto* runtime = deviceManager_.findLuaRuntime(instance);
            if (!runtime) {
                callbackError = "Lua runtime is no longer available.";
                return false;
            }
            const auto result = runtime->callReset();
            callbackError = result.error;
            return result.ok;
        };
        if (!machine_->mapIoDevice(device)) {
            deviceManager_.removeInstance(prepared.instanceId);
            error = "The selected I/O address is reserved or already mapped.";
            return false;
        }
        if (addProfileEntry &&
            !designer_.addDevice({
                prepared.instanceId, "p65.lua_device",
                prepared.baseAddress, prepared.size, prepared.package.id})) {
            machine_->unmapIoDevice(prepared.instanceId);
            deviceManager_.removeInstance(prepared.instanceId);
            error = "The profile already contains this device instance.";
            return false;
        }
        luaMappings_.emplace(prepared.instanceId, LuaMapping{
            prepared.package.id, prepared.baseAddress, prepared.size
        });
        updatePackageStatus(prepared.package.id);
        designerProfile_ = designer_.profile();
        refreshProfile();
        refreshTopology();
        refreshLuaAddresses();
        return true;
    }

    bool removeLuaMapping(const std::string& instanceId,
                          bool removeProfileEntry,
                          std::string& error) {
        if (!machine_->unmapIoDevice(instanceId)) {
            error = "Lua device is not mapped on the machine bus.";
            return false;
        }
        const auto mapping = luaMappings_.find(instanceId);
        const auto packageId =
            mapping == luaMappings_.end() ? std::string{} : mapping->second.packageId;
        const auto runtimeRemoved = deviceManager_.removeInstance(instanceId);
        luaMappings_.erase(instanceId);
        if (!packageId.empty())
            updatePackageStatus(packageId);
        if (removeProfileEntry)
            designer_.removeDevice(instanceId);
        designerProfile_ = designer_.profile();
        refreshProfile();
        refreshTopology();
        refreshLuaAddresses();
        if (!runtimeRemoved) {
            error = "Lua device mapping was removed, but its runtime was not found.";
            return false;
        }
        return true;
    }

    std::optional<std::filesystem::path> selectedPackagePath() const {
        const auto* item = packageList_->currentItem();
        if (!item)
            return std::nullopt;
        return std::filesystem::path(item->data(0, Qt::UserRole).toString().toStdString());
    }

    std::optional<std::filesystem::path> selectedPackageEntry() const {
        const auto directory = selectedPackagePath();
        if (!directory)
            return std::nullopt;
        const std::filesystem::path entry(selectedPackage_.entry);
        if (entry.empty() || entry.is_absolute() || entry.filename() != entry)
            return std::nullopt;
        std::error_code error;
        const auto packageStore = std::filesystem::canonical(
            resourceRoot() / "runtime" / "lua", error);
        if (error)
            return std::nullopt;
        const auto root = std::filesystem::canonical(*directory, error);
        if (error || root.parent_path() != packageStore)
            return std::nullopt;
        const auto target = std::filesystem::canonical(*directory / entry, error);
        if (error || target.parent_path() != root ||
            !std::filesystem::is_regular_file(target, error) || error)
            return std::nullopt;
        return target;
    }

    void selectPackage(QTreeWidgetItem* item) {
        if (!item)
            return;
        const auto directory = std::filesystem::path(
            item->data(0, Qt::UserRole).toString().toStdString());
        std::string packageError;
        if (!studio2::DevicePackageLoader::load(directory, selectedPackage_, packageError)) {
            luaEditor_->setPlainText(QString::fromStdString(packageError));
            return;
        }
        const auto source = selectedPackageEntry();
        if (!source) {
            luaEditor_->setPlainText(
                "Package entry must resolve to a file in its package directory.");
            return;
        }
        std::string sourceText;
        std::string readError;
        if (!readBoundedFile(*source, 1024 * 1024, sourceText, readError)) {
            luaEditor_->setPlainText(QString::fromStdString(readError));
            return;
        }
        luaEditor_->setPlainText(QString::fromUtf8(
            sourceText.data(), static_cast<qsizetype>(sourceText.size())));
    }

    void activatePackage() {
        const auto entry = selectedPackageEntry();
        if (!entry) {
            reportError("Select a Lua package first.");
            return;
        }
        std::string script;
        std::string readError;
        if (!readBoundedFile(*entry, 1024 * 1024, script, readError)) {
            reportError(QString::fromStdString(readError));
            return;
        }
        const auto instance = selectedPackage_.id + ".1";
        bool addressOk = false;
        const auto addressValue = deviceAddress_->currentData().toUInt(&addressOk);
        const auto maximumSize =
            p65::isV11Revision(machine_->boardRevision()) ? 16u : 256u;
        if (!addressOk || selectedPackage_.registerCount == 0 ||
            selectedPackage_.registerCount > maximumSize) {
            reportError("Select an available I/O address and a package with valid registers.");
            return;
        }
        PreparedLuaMapping prepared{
            instance, selectedPackage_, script,
            static_cast<std::uint16_t>(addressValue),
            static_cast<std::uint16_t>(selectedPackage_.registerCount)
        };
        std::string error;
        if (!installLuaMapping(prepared, true, error)) {
            reportError(QString::fromStdString(error));
            return;
        }
        if (auto* item = packageList_->currentItem())
            item->setText(1, QString("Mapped at $%1")
                                  .arg(hexValue(addressValue, 4)));
        const auto* runtime = deviceManager_.findLuaRuntime(instance);
        statusBar()->showMessage(QString("Created Lua instance %1; memory %2 / %3 bytes")
            .arg(QString::fromStdString(instance))
            .arg(runtime ? runtime->memoryUsed() : 0)
            .arg(runtime ? runtime->memoryLimit() : 0));
    }

    void reloadPackage() {
        if (!selectedPackageEntry()) {
            reportError("Select a Lua package first.");
            return;
        }
        const auto script = luaEditor_->toPlainText().toUtf8();
        if (script.size() > 1024 * 1024) {
            reportError("Lua source exceeds the 1 MiB script limit.");
            return;
        }
        const auto instance = selectedPackage_.id + ".1";
        std::string error;
        if (!deviceManager_.reloadLuaInstance(
                instance, script.toStdString(), error)) {
            reportError(QString("Reload failed; previous instance retained: %1")
                            .arg(QString::fromStdString(error)));
            return;
        }
        const auto* runtime = deviceManager_.findLuaRuntime(instance);
        statusBar()->showMessage(QString("Reloaded Lua instance %1; memory %2 / %3 bytes")
            .arg(QString::fromStdString(instance))
            .arg(runtime ? runtime->memoryUsed() : 0)
            .arg(runtime ? runtime->memoryLimit() : 0));
    }

    void removePackageInstance() {
        if (selectedPackage_.id.empty()) {
            reportError("Select a Lua package first.");
            return;
        }
        const auto instance = selectedPackage_.id + ".1";
        std::string error;
        if (!removeLuaMapping(instance, true, error)) {
            reportError(QString::fromStdString(error));
            return;
        }
        if (auto* item = packageList_->currentItem())
            item->setText(1, "Lua");
        statusBar()->showMessage(QString("Removed Lua instance %1")
                                     .arg(QString::fromStdString(instance)));
    }

    void toggleRun() {
        if (!machine_->romImage().empty()) {
            running_ = !running_;
            runButton_->setText(running_ ? "Pause" : "Run");
            statusBar()->showMessage(running_ ? "Emulation running" : "Emulation paused");
        } else {
            statusBar()->showMessage("Load a ROM before starting the machine.");
        }
    }

    void executeBatch(std::uint32_t count) {
        if (!machine_ || machine_->romImage().empty()) {
            running_ = false;
            return;
        }
        for (std::uint32_t i = 0; i < count; ++i) {
            const auto stopped = machine_->runStep();
            if (checkIoDeviceError())
                break;
            if (stopped) {
                running_ = false;
                runButton_->setText("Run");
                statusBar()->showMessage("Execution stopped at breakpoint or watchpoint.");
                break;
            }
            if (machine_->registers().halted) {
                running_ = false;
                runButton_->setText("Run");
                statusBar()->showMessage("CPU stopped.");
                break;
            }
        }
    }

    bool checkIoDeviceError() {
        const auto error = machine_->takeIoDeviceError();
        if (!error)
            return false;
        running_ = false;
        runButton_->setText("Run");
        reportError(QString("Mapped Lua device failed: %1")
                        .arg(QString::fromStdString(*error)));
        return true;
    }

    void stepInstruction() {
        running_ = false;
        runButton_->setText("Run");
        if (machine_->romImage().empty()) {
            statusBar()->showMessage("Load a ROM before stepping.");
            return;
        }
        machine_->step();
        if (checkIoDeviceError())
            return;
        refreshViews();
    }

    bool eventFilter(QObject* watched, QEvent* event) override {
        if (watched != terminalOutput_ && watched != terminalScreen_)
            return QObject::eventFilter(watched, event);
        if (event->type() == QEvent::ShortcutOverride && ansiTerminal_.active()) {
            const auto* key = static_cast<QKeyEvent*>(event);
            if (key->modifiers() == Qt::NoModifier && key->key() >= Qt::Key_F1 && key->key() <= Qt::Key_F12) {
                event->accept();
                return true;
            }
        }
        if (event->type() != QEvent::KeyPress)
            return QObject::eventFilter(watched, event);

        const auto* keyEvent = static_cast<const QKeyEvent*>(event);
        const auto modifiers = keyEvent->modifiers();
        std::vector<std::uint8_t> data;

        if (modifiers & Qt::ControlModifier) {
            if (keyEvent->key() == Qt::Key_V) {
                const auto bytes = QApplication::clipboard()->text().toUtf8();
                data.reserve(static_cast<std::size_t>(bytes.size()));
                for (const auto value : bytes)
                    data.push_back(static_cast<std::uint8_t>(value));
            } else if (keyEvent->key() >= Qt::Key_A && keyEvent->key() <= Qt::Key_Z) {
                data.push_back(static_cast<std::uint8_t>(
                    keyEvent->key() - Qt::Key_A + 1));
            }
        } else {
            switch (keyEvent->key()) {
            case Qt::Key_Return:
            case Qt::Key_Enter:
                data.push_back('\r');
                break;
            case Qt::Key_Backspace:
                data.push_back('\b');
                break;
            case Qt::Key_Tab:
            case Qt::Key_Backtab:
                data.push_back('\t');
                break;
            case Qt::Key_Escape:
                data.push_back('\x1b');
                break;
            case Qt::Key_Delete:
                if (ansiTerminal_.active()) data = {'\x1b', '[', '3', '~'};
                else data.push_back(0x7f);
                break;
            case Qt::Key_Insert: data = {'\x1b', '[', '2', '~'}; break;
            case Qt::Key_PageUp: data = {'\x1b', '[', '5', '~'}; break;
            case Qt::Key_PageDown: data = {'\x1b', '[', '6', '~'}; break;
            case Qt::Key_F1: case Qt::Key_F2: case Qt::Key_F3: case Qt::Key_F4:
                data = {'\x1b', 'O', static_cast<std::uint8_t>('P' + keyEvent->key() - Qt::Key_F1)};
                break;
            case Qt::Key_F5: case Qt::Key_F6: case Qt::Key_F7: case Qt::Key_F8:
            case Qt::Key_F9: case Qt::Key_F10: case Qt::Key_F11: case Qt::Key_F12: {
                static constexpr std::array<int, 8> codes{15,17,18,19,20,21,23,24};
                const int code = codes[keyEvent->key() - Qt::Key_F5];
                data = {'\x1b', '[', static_cast<std::uint8_t>('0' + code / 10),
                        static_cast<std::uint8_t>('0' + code % 10), '~'};
                break;
            }
            case Qt::Key_Left:
                data = {'\x1b', '[', 'D'};
                break;
            case Qt::Key_Right:
                data = {'\x1b', '[', 'C'};
                break;
            case Qt::Key_Up:
                data = {'\x1b', '[', 'A'};
                break;
            case Qt::Key_Down:
                data = {'\x1b', '[', 'B'};
                break;
            case Qt::Key_Home:
                data = {'\x1b', '[', 'H'};
                break;
            case Qt::Key_End:
                data = {'\x1b', '[', 'F'};
                break;
            default: {
                const auto bytes = keyEvent->text().toUtf8();
                data.reserve(static_cast<std::size_t>(bytes.size()));
                for (const auto value : bytes)
                    data.push_back(static_cast<std::uint8_t>(value));
                break;
            }
            }
        }

        if (!data.empty())
            uploader_->sendTerminal(QByteArray(
                reinterpret_cast<const char*>(data.data()), static_cast<qsizetype>(data.size())));
        return true;
    }

    void resetMachine() {
        running_ = false;
        runButton_->setText("Run");
        try {
            machine_->reset();
        } catch (const std::exception& error) {
            reportError(QString("Machine reset failed: %1")
                            .arg(QString::fromUtf8(error.what())));
            return;
        }
        refreshViews();
        statusBar()->showMessage("Machine reset.");
    }

    void addBreakpoint() {
        bool accepted = false;
        const auto address = QInputDialog::getText(
            this, "Execution breakpoint", "Address (hex)", QLineEdit::Normal,
            "C100", &accepted);
        if (!accepted)
            return;
        try {
            const auto parsed = std::stoul(address.toStdString(), nullptr, 16);
            if (parsed > 0xffff)
                throw std::out_of_range("Breakpoint address exceeds 16 bits.");
            const auto value = static_cast<std::uint16_t>(parsed);
            machine_->setBreakpoint(value, true);
            statusBar()->showMessage(QString("Breakpoint set at $%1")
                                         .arg(hexValue(value, 4)));
        } catch (const std::exception&) {
            reportError("Enter a hexadecimal address such as C100.");
        }
    }

    void refreshViews() {
        if (refreshing_)
            return;
        refreshing_ = true;
        refreshRegisters();
        refreshMemory();
        refreshDisassembly();
        refreshTrace();
        refreshVia();
        refreshVideo();
        refreshSerial();
        refreshing_ = false;
        checkIoDeviceError();
    }

    void setTableText(QTableWidget* table, int row, int column, const QString& text) {
        auto* item = table->item(row, column);
        if (!item) {
            table->setItem(row, column, new QTableWidgetItem(text));
        } else if (item->text() != text) {
            item->setText(text);
        }
    }

    void refreshRegisters() {
        const auto r = machine_->registers();
        const std::array<std::pair<QString, QString>, 10> values{{
            {"PC", "$" + hexValue(r.pc, 4)},
            {"A", "$" + hexValue(r.a)},
            {"X", "$" + hexValue(r.x)},
            {"Y", "$" + hexValue(r.y)},
            {"SP", "$" + hexValue(r.sp)},
            {"P", "$" + hexValue(r.p)},
            {"Cycles", QString::number(r.cycles)},
            {"Instructions", QString::number(r.instructions)},
            {"Waiting", r.waiting ? "yes" : "no"},
            {"Halted", r.halted ? "yes" : "no"}
        }};
        const QSignalBlocker blocker(registers_);
        registers_->setRowCount(static_cast<int>(values.size()));
        for (std::size_t row = 0; row < values.size(); ++row) {
            setTableText(registers_, static_cast<int>(row), 0, values[row].first);
            setTableText(registers_, static_cast<int>(row), 1, values[row].second);
        }
        const auto machineState = machine_->romImage().empty()
            ? QString("No ROM loaded")
            : (running_ ? QString("Running") : QString("Paused"));
        statusBar()->showMessage(QString("%1   %2")
            .arg(machineState)
            .arg(statusText(r)));
    }

    void refreshMemory() {
        if (!memory_)
            return;
        bool ok = false;
        auto base = memoryAddress_->text().toUInt(&ok, 16);
        if (!ok)
            base = 0;
        base &= 0xfff0;
        const QSignalBlocker blocker(memory_);
        for (int row = 0; row < memory_->rowCount(); ++row) {
            const auto address = static_cast<std::uint16_t>(base + row * 16);
            setTableText(memory_, row, 0, "$" + hexValue(address, 4));
            for (int col = 0; col < 16; ++col) {
                const auto value = machine_->peek(
                    static_cast<std::uint16_t>(address + col));
                setTableText(memory_, row, col + 1,
                    value ? hexValue(*value) : "--");
            }
        }
    }

    void writeMemoryCell(int row, int column) {
        if (refreshing_ || column < 1 || row < 0)
            return;
        bool ok = false;
        const auto base = memoryAddress_->text().toUInt(&ok, 16);
        if (!ok)
            return;
        const auto address = static_cast<std::uint16_t>(
            (base & 0xfff0) + row * 16 + column - 1);
        const auto text = memory_->item(row, column)->text();
        bool valueOk = false;
        const auto value = text.toUInt(&valueOk, 16);
        if (!valueOk || value > 0xff ||
            !machine_->writeRam(address, static_cast<std::uint8_t>(value))) {
            statusBar()->showMessage(
                QString("Cannot write RAM at $%1").arg(hexValue(address, 4)));
            refreshMemory();
            return;
        }
        refreshDisassembly();
    }

    void refreshDisassembly() {
        if (!disassembly_)
            return;
        QString text;
        auto address = machine_->registers().pc;
        for (int row = 0; row < 24; ++row) {
            const auto instruction = p65::disassemble(*machine_, address);
            text += QString("$%1  ").arg(hexValue(address, 4));
            for (unsigned i = 0; i < instruction.length; ++i) {
                text += instruction.bytes[i]
                    ? hexValue(*instruction.bytes[i]) + " "
                    : "?? ";
            }
            text += QString(" %1 %2\n")
                .arg(QString::fromStdString(instruction.mnemonic).leftJustified(4))
                .arg(QString::fromStdString(instruction.operand));
            address = static_cast<std::uint16_t>(address + instruction.length);
        }
        if (disassembly_->toPlainText() != text)
            disassembly_->setPlainText(text);
    }

    void refreshTrace() {
        const auto entries = machine_->trace(128);
        QString text = "Instruction-level trace; dummy bus cycles are not modeled.\n";
        for (const auto& entry : entries) {
            text += QString("%1  %2  A:%3 X:%4 Y:%5 SP:%6 P:%7  cycles:%8\n")
                .arg(hexValue(entry.pc, 4))
                .arg(hexValue(entry.opcode))
                .arg(hexValue(entry.a))
                .arg(hexValue(entry.x))
                .arg(hexValue(entry.y))
                .arg(hexValue(entry.sp))
                .arg(hexValue(entry.p))
                .arg(entry.cycles);
        }
        if (trace_->toPlainText() != text)
            trace_->setPlainText(text);
    }

    void refreshVia() {
        const QSignalBlocker blocker(viaRegisters_);
        for (int row = 0; row < 16; ++row) {
            setTableText(viaRegisters_, row, 0,
                "$" + hexValue(static_cast<unsigned>(row)));
            setTableText(viaRegisters_, row, 1,
                "$" + hexValue(machine_->via(p65::ViaId::Via1).peek(row)));
            setTableText(viaRegisters_, row, 2,
                "$" + hexValue(machine_->via(p65::ViaId::Via2).peek(row)));
        }
    }

    void refreshVideo() {
        std::vector<std::uint32_t> pixels(320 * 240);
        machine_->renderVideo(pixels);
        const QImage frame(reinterpret_cast<const uchar*>(pixels.data()), 320, 240,
                           320 * static_cast<int>(sizeof(std::uint32_t)),
                           QImage::Format_RGB32);
        video_->setPixmap(QPixmap::fromImage(frame.copy()).scaled(
            video_->size(), Qt::KeepAspectRatio, Qt::FastTransformation));
    }

    void refreshSerial() {
        std::array<std::uint8_t, 1024> bytes{};
        const auto count = machine_->receiveSerial(bytes);
        if (count == 0)
            return;
        QByteArray output;
        output.reserve(static_cast<qsizetype>(count));
        for (std::size_t i = 0; i < count; ++i)
            output.append(static_cast<char>(bytes[i]));
        uploader_->receiveEmulator(output);
    }

    void reportError(const QString& message) {
        QMessageBox::warning(this, "Studio2", message);
        statusBar()->showMessage(message);
    }

    std::filesystem::path resourceRoot() const {
        const auto installed = std::filesystem::path(
            QCoreApplication::applicationDirPath().toStdString()) /
            ".." / "share" / "project65studio2";
        std::error_code error;
        if (std::filesystem::exists(installed / "boards", error) && !error) {
            const auto canonical = std::filesystem::weakly_canonical(installed, error);
            if (!error)
                return canonical;
        }
        return std::filesystem::path(STUDIO2_SOURCE_DIR);
    }
};

}

int main(int argc, char** argv) {
    QGuiApplication::setAttribute(Qt::AA_UseSoftwareOpenGL);
    QApplication app(argc, argv);
    QApplication::setApplicationName("Project65 Studio2");
    Studio2Window window;
    if (app.arguments().contains("--smoke"))
        QTimer::singleShot(500, &app, &QCoreApplication::quit);
    else
        window.show();
    return app.exec();
}

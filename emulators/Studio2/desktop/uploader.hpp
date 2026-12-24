#pragma once

#include <QByteArray>
#include <QWidget>
#include <vector>

class QComboBox;
class QCheckBox;
class QLabel;
class QLineEdit;
class QProgressBar;
class QPushButton;
class QSerialPort;
class QTcpSocket;
class QTimer;

class Uploader : public QWidget {
    Q_OBJECT
public:
    explicit Uploader(QWidget* parent = nullptr);
    bool startUpload(const QString& path);
    void receiveEmulator(const QByteArray& data);
    void emulatorInputFailed(const QString& error);
    void sendTerminal(const QByteArray& data);
    bool isEmulator() const;
    bool isUploading() const;

signals:
    void emulatorInput(const QByteArray& data);
    void output(const QByteArray& data);
    void message(const QString& text);
    void uploadFinished(bool success, const QString& text);

private:
    enum class Stage { Idle, BinDelay, BinWrite, ShellEcho, RunSent, HexPrompt, HexResult,
                       HexShell, HexDirectory, HexSave, HexVerify, BasicRecord, BasicRecordAck,
                       BasicPrompt, BasicCharacter, BasicLine };
    void refreshPorts();
    void changeMode();
    void toggleConnection();
    void receive(const QByteArray& data);
    void process();
    bool sendShellCommand(const QByteArray& command, Stage next);
    bool send(const QByteArray& data);
    void finish(bool success, const QString& text);
    void progress();
    bool connected() const;

    QComboBox* mode_;
    QComboBox* basicMode_;
    QComboBox* ports_;
    QLineEdit* host_;
    QLineEdit* port_;
    QPushButton* connect_;
    QPushButton* upload_;
    QPushButton* cancel_;
    QCheckBox* autoRun_;
    QLabel* status_;
    QProgressBar* progress_;
    QSerialPort* serial_;
    QTcpSocket* tcp_;
    QTimer* timer_;
    QTimer* pump_;
    Stage stage_ = Stage::Idle;
    QByteArray pending_;
    QByteArray payload_;
    QByteArray shellCommand_;
    qsizetype shellOffset_ = 0;
    Stage shellNext_ = Stage::Idle;
    std::vector<QByteArray> basicLines_;
    qsizetype offset_ = 0;
    qsizetype basicLine_ = 0;
    qsizetype basicColumn_ = 0;
    bool basicUpload_ = false;
    int programAddress_ = -1;
    int programSize_ = 0;
    QString programName_;
    QString fileStem_;
};

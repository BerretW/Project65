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
    bool startFileUpload(const QString& path, const QString& target, bool overwrite = false);
    bool startFileDownload(const QString& source, const QString& path);
    void receiveEmulator(const QByteArray& data);
    void emulatorInputFailed(const QString& error);
    void sendTerminal(const QByteArray& data);
    bool isEmulator() const;

signals:
    void emulatorInput(const QByteArray& data);
    void output(const QByteArray& data);
    void message(const QString& text);
    void uploadFinished(bool success, const QString& text);

private:
    enum class Stage { Idle, BinDelay, BinWrite, HexPrompt, HexWrite, HexResult,
                       HexShell, HexDirectory, HexSave, RamStart, Record, RecordAck,
                       BasicPrompt, BasicCharacter, BasicLine,
                       P65Prompt, P65Reply, P65Result, FilePrompt, FileRead, FileResult };
    void processP65();
    void processFileDownload();
    void lockTransfer();
    void abortFile(const QString& text);
    void sendP65Block();
    void refreshPorts();
    void changeMode();
    void toggleConnection();
    void receive(const QByteArray& data);
    void process();
    bool send(const QByteArray& data);
    void finish(bool success, const QString& text);
    void progress();
    bool connected() const;

    QComboBox* mode_;
    QComboBox* basicMode_;
    QComboBox* ports_;
    QComboBox* baud_;
    QLineEdit* host_;
    QLineEdit* port_;
    QPushButton* connect_;
    QPushButton* upload_;
    QPushButton* cancel_;
    QPushButton* fileUpload_;
    QPushButton* fileDownload_;
    QCheckBox* autoRun_;
    QCheckBox* overwriteFile_;
    QLabel* status_;
    QProgressBar* progress_;
    QSerialPort* serial_;
    QTcpSocket* tcp_;
    QTimer* timer_;
    QTimer* pump_;
    Stage stage_ = Stage::Idle;
    QByteArray pending_;
    QByteArray payload_;
    std::vector<QByteArray> basicLines_;
    qsizetype offset_ = 0;
    qsizetype basicLine_ = 0;
    qsizetype basicColumn_ = 0;
    bool basicUpload_ = false;
    unsigned p65Retries_ = 0;
    bool p65Eot_ = false;
    bool fileUploadMode_ = false;
    unsigned fileSequence_ = 1;
    bool fileSeen_ = false;
    QString downloadPath_;
    QString p65Loaded_;
    int programAddress_ = -1;
    int programSize_ = 0;
    QString programName_;
    QString fileStem_;
};

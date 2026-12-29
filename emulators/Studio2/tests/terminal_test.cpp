#define main studio2_desktop_main
#include "../desktop/main.cpp"
#undef main

#include <QElapsedTimer>
#include <QHostAddress>
#include <QTcpServer>
#include <QTcpSocket>
#include <QThread>
#include <functional>
#include <iostream>

namespace {
bool waitFor(const std::function<bool()>& condition) {
    QElapsedTimer timer;
    timer.start();
    while (!condition() && timer.elapsed() < 5000) {
        QCoreApplication::processEvents();
        QThread::msleep(1);
    }
    return condition();
}
}

int main(int argc, char** argv) {
    QApplication app(argc, argv);
    Studio2Window window;
    auto* uploader = window.findChild<Uploader*>("uploader");
    auto* terminal = window.findChild<QPlainTextEdit*>("serialTerminalOutput");
    auto* mode = window.findChild<QComboBox*>("uploadTarget");
    auto* host = window.findChild<QLineEdit*>("uploadHost");
    auto* port = window.findChild<QLineEdit*>("uploadTcpPort");
    auto* connectButton = window.findChild<QPushButton*>("uploadConnect");
    QTcpServer server;
    if (!uploader || !terminal || !mode || !host || !port || !connectButton ||
        !server.listen(QHostAddress::LocalHost, 0)) {
        std::cerr << "Terminal controls or TCP listener unavailable\n";
        return 1;
    }
    mode->setCurrentIndex(2);
    host->setText("127.0.0.1");
    port->setText(QString::number(server.serverPort()));
    connectButton->click();
    if (!waitFor([&] { return server.hasPendingConnections(); })) {
        std::cerr << "TCP connection failed\n";
        return 1;
    }
    auto* peer = server.nextPendingConnection();
    QKeyEvent letter(QEvent::KeyPress, Qt::Key_A, Qt::NoModifier, "a");
    QKeyEvent enter(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier);
    QCoreApplication::sendEvent(terminal, &letter);
    QCoreApplication::sendEvent(terminal, &enter);
    if (!waitFor([&] { return peer->bytesAvailable() >= 2; }) ||
        peer->readAll() != "a\r") {
        std::cerr << "Terminal keyboard input did not reach TCP peer\n";
        return 1;
    }
    peer->write("remote response");
    if (!waitFor([&] { return terminal->toPlainText().contains("remote response"); })) {
        std::cerr << "TCP response did not reach terminal\n";
        return 1;
    }
    auto* screen = window.findChild<QPlainTextEdit*>("serialTerminalScreen");
    if (!screen) return 1;
    peer->write("\x1b[?1049h\x1b[2J\x1b[5;10H\x1b[37;44mHello");
    if (!waitFor([&] { return screen->toPlainText().contains("Hello"); }) ||
        !terminal->toPlainText().contains("remote response")) {
        std::cerr << "ANSI alternate screen not rendered or transcript lost\n";
        return 1;
    }
    QKeyEvent f5(QEvent::KeyPress, Qt::Key_F5, Qt::NoModifier);
    QKeyEvent pageUp(QEvent::KeyPress, Qt::Key_PageUp, Qt::NoModifier);
    QCoreApplication::sendEvent(screen, &f5);
    QCoreApplication::sendEvent(screen, &pageUp);
    if (!waitFor([&] { return peer->bytesAvailable() >= 9; }) ||
        peer->readAll() != "\x1b[15~\x1b[5~") {
        std::cerr << "ANSI function keys not transmitted\n";
        return 1;
    }
    peer->write("\x1b[?1049lback to transcript");
    if (!waitFor([&] { return terminal->toPlainText().contains("back to transcript"); }))
        return 1;
    return 0;
}

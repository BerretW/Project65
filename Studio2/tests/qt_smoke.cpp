#include <QApplication>
#include <QMainWindow>
#include <QTimer>

int main(int argc, char** argv) {
    QApplication app(argc, argv);
    QMainWindow window;
    window.setWindowTitle("Studio2 Qt Smoke");
    window.resize(320, 240);
    window.show();
    QTimer::singleShot(250, &app, &QCoreApplication::quit);
    return app.exec();
}

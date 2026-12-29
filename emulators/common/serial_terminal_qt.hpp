#pragma once
#include "serial_terminal.hpp"
#include <QPlainTextEdit>
#include <QTextCursor>
#include <QTextCharFormat>
#include <QColor>
#include <QFont>

namespace studio2 {
inline void renderSerialTerminal(QPlainTextEdit* view, const SerialTerminal& terminal) {
        using Terminal = SerialTerminal;
        static const std::array<QColor, 8> colors = {
            QColor("#000000"), QColor("#aa0000"), QColor("#00aa00"), QColor("#aa5500"),
            QColor("#0000aa"), QColor("#aa00aa"), QColor("#00aaaa"), QColor("#dddddd")};
        view->setUpdatesEnabled(false);
        view->clear();
        QTextCursor cursor(view->document());
        const auto& cells = terminal.cells();
        for (int y = 0; y < Terminal::rows; ++y) {
            for (int x = 0; x < Terminal::columns;) {
                const auto& first = cells[y * Terminal::columns + x];
                const auto visible = [&](int col) {
                    return terminal.cursorVisible() && y == terminal.y() &&
                        col == terminal.x();
                };
                const bool reverse = first.reverse != visible(x);
                const auto fg = reverse ? first.bg : first.fg;
                const auto bg = reverse ? first.fg : first.bg;
                QTextCharFormat format;
                format.setForeground(colors[fg]);
                format.setBackground(colors[bg]);
                format.setFontWeight(first.bold ? QFont::Bold : QFont::Normal);
                QString run;
                do {
                    run += QLatin1Char(cells[y * Terminal::columns + x].ch);
                    ++x;
                    if (x == Terminal::columns) break;
                    const auto& next = cells[y * Terminal::columns + x];
                    if (next.fg != first.fg || next.bg != first.bg || next.bold != first.bold ||
                        (next.reverse != visible(x)) != reverse) break;
                } while (true);
                cursor.insertText(run, format);
            }
            if (y + 1 < Terminal::rows) cursor.insertBlock();
        }
        cursor.movePosition(QTextCursor::Start);
        view->setTextCursor(cursor);
        view->setUpdatesEnabled(true);
    }

}

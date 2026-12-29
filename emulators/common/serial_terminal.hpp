#pragma once

// A finite, 80x24 ANSI screen for the P65 terminal service. Normal serial
// traffic stays in the existing transcript. Only DEC alternate screen mode
// (?1049h) switches to the fixed grid; exit (?1049l) restores the transcript.
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdlib>
#include <string>
#include <string_view>
#include <vector>

namespace studio2 {
class SerialTerminal {
public:
    static constexpr int columns = 80, rows = 24;
    struct Cell {
        char ch = ' ';
        unsigned char fg = 7, bg = 0;
        bool bold = false, reverse = false;
        bool operator==(const Cell&) const = default;
    };
    bool active() const { return active_; }
    int x() const { return x_; }
    int y() const { return y_; }
    bool cursorVisible() const { return cursor_; }
    const auto& cells() const { return cells_; }
    void leave() { active_ = false; state_ = State::Normal; prefix_.clear(); params_.clear(); }

    std::string consume(std::string_view bytes) {
        std::string transcript;
        for (char c : bytes) {
            if (!active_) {
                // Be tolerant of arbitrary split serial chunks; unrecognized
                // escape prefixes are passed back to the original transcript.
                if (prefix_.empty() && c != '\x1b') {
                    transcript += c;
                    continue;
                }
                prefix_ += c;
                constexpr std::string_view start = "\x1b[?1049h";
                if (prefix_ == start) {
                    prefix_.clear();
                    enter();
                } else if (!start.starts_with(prefix_)) {
                    const bool nextEscape = c == '\x1b' && prefix_.size() > 1;
                    if (nextEscape) prefix_.pop_back();
                    transcript += prefix_;
                    prefix_ = nextEscape ? "\x1b" : "";
                }
                continue;
            }
            if (state_ == State::Escape) {
                state_ = c == '[' ? State::Csi : State::Normal;
                params_.clear();
                continue;
            }
            if (state_ == State::Csi || state_ == State::Discard) {
                if (c == '\x1b') {
                    state_ = State::Escape;
                } else if (c >= '@' && c <= '~') {
                    if (state_ == State::Csi) execute(c);
                    state_ = State::Normal;
                } else if (state_ == State::Csi) {
                    if (params_.size() < 24) params_ += c;
                    else state_ = State::Discard;
                }
                continue;
            }
            switch (c) {
            case '\x1b': state_ = State::Escape; break;
            case '\r': x_ = 0; wrap_ = false; break;
            case '\n': wrap_ = false; newline(); break;
            case '\b': wrap_ = false; x_ = std::max(0, x_ - 1); break;
            case '\t': wrap_ = false; x_ = std::min(columns - 1, (x_ + 8) & ~7); break;
            default:
                if (static_cast<unsigned char>(c) >= 32 && c != 127) {
                    if (wrap_) { x_ = 0; newline(); wrap_ = false; }
                    auto cell = attr_;
                    cell.ch = c;
                    cells_[y_ * columns + x_] = cell;
                    if (x_ == columns - 1) wrap_ = true;
                    else ++x_;
                }
            }
        }
        return transcript;
    }

private:
    enum class State { Normal, Escape, Csi, Discard };
    State state_ = State::Normal;
    bool active_ = false, cursor_ = true, wrap_ = false;
    int x_ = 0, y_ = 0;
    Cell attr_{};
    std::array<Cell, columns * rows> cells_{};
    std::string prefix_, params_;

    void enter() {
        active_ = true;
        cursor_ = true;
        wrap_ = false;
        x_ = y_ = 0;
        attr_ = {};
        cells_.fill(attr_);
        state_ = State::Normal;
    }
    void scroll(int count) {
        count = std::clamp(count, -rows, rows);
        auto n = static_cast<std::size_t>(std::abs(count)) * columns;
        if (count > 0) {
            std::move(cells_.begin() + n, cells_.end(), cells_.begin());
            std::fill(cells_.end() - n, cells_.end(), attr_);
        } else if (count < 0) {
            std::move_backward(cells_.begin(), cells_.end() - n, cells_.end());
            std::fill(cells_.begin(), cells_.begin() + n, attr_);
        }
    }
    void newline() {
        if (y_ == rows - 1) scroll(1);
        else ++y_;
    }
    void execute(char final) {
        if (params_ == "?1049" && final == 'l') { leave(); return; }
        if (params_ == "?25" && (final == 'h' || final == 'l')) {
            cursor_ = final == 'h';
            return;
        }
        std::vector<int> args{0};
        for (char c : params_) {
            if (c >= '0' && c <= '9')
                args.back() = std::min(999, args.back() * 10 + c - '0');
            else if (c == ';') args.push_back(0);
            else return;  // unsupported private/intermediate sequence
        }
        int n = args.front(), count = std::max(1, n);
        switch (final) {
        case 'H': case 'f':
            wrap_ = false;
            y_ = std::clamp(n - 1, 0, rows - 1);
            x_ = std::clamp((args.size() > 1 ? args[1] : 0) - 1, 0, columns - 1);
            break;
        case 'J': if (n == 2) cells_.fill(attr_); break;
        case 'K':
            if (n == 2) std::fill_n(cells_.begin() + y_ * columns, columns, attr_);
            break;
        case 'S': scroll(count); break;
        case 'T': scroll(-count); break;
        case 'm':
            for (int a : args) {
                if (a == 0) attr_ = {};
                else if (a == 1) attr_.bold = true;
                else if (a == 22) attr_.bold = false;
                else if (a == 7) attr_.reverse = true;
                else if (a == 27) attr_.reverse = false;
                else if (a >= 30 && a <= 37) attr_.fg = static_cast<unsigned char>(a - 30);
                else if (a >= 40 && a <= 47) attr_.bg = static_cast<unsigned char>(a - 40);
            }
            break;
        default: break;
        }
    }
};
}

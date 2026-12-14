#include "p65/gal.hpp"

#include "gal_default.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <functional>
#include <stdexcept>
#include <string>
#include <utility>

namespace p65 {
namespace {

std::string upper(std::string_view value) {
    std::string result(value);
    std::transform(result.begin(), result.end(), result.begin(),
        [](unsigned char ch) { return static_cast<char>(std::toupper(ch)); });
    return result;
}

std::string_view trim(std::string_view value) {
    while (!value.empty() && std::isspace(static_cast<unsigned char>(value.front()))) value.remove_prefix(1);
    while (!value.empty() && std::isspace(static_cast<unsigned char>(value.back()))) value.remove_suffix(1);
    return value;
}

bool identifierStart(char ch) {
    const auto value = static_cast<unsigned char>(ch);
    return std::isalpha(value) || ch == '_';
}

bool identifierPart(char ch) {
    const auto value = static_cast<unsigned char>(ch);
    return std::isalnum(value) || ch == '_';
}

std::string readIdentifier(std::string_view input, std::size_t& position) {
    if (position >= input.size() || !identifierStart(input[position]))
        throw std::invalid_argument("Expected a GAL signal name.");
    const auto start = position++;
    while (position < input.size() && identifierPart(input[position])) ++position;
    return upper(input.substr(start, position - start));
}

std::string stripComments(std::string_view source) {
    std::string result;
    result.reserve(source.size());
    for (std::size_t i = 0; i < source.size();) {
        if (i + 1 < source.size() && source[i] == '/' && source[i + 1] == '*') {
            const auto end = source.find("*/", i + 2);
            if (end == std::string_view::npos)
                throw std::invalid_argument("Unterminated block comment in GAL source.");
            for (std::size_t j = i; j < end + 2; ++j)
                if (source[j] == '\n') result.push_back('\n');
            i = end + 2;
        } else if (i + 1 < source.size() && source[i] == '/' && source[i + 1] == '/') {
            i += 2;
            while (i < source.size() && source[i] != '\n') ++i;
        } else {
            result.push_back(source[i++]);
        }
    }
    return result;
}

bool keyword(std::string_view statement, std::string_view word) {
    if (statement.size() < word.size()) return false;
    if (upper(statement.substr(0, word.size())) != word) return false;
    return statement.size() == word.size()
        || std::isspace(static_cast<unsigned char>(statement[word.size()]));
}

}

std::string_view GalConfiguration::defaultSource() noexcept {
    return detail::defaultGalPld;
}

GalConfiguration GalConfiguration::parse(std::string_view source) {
    if (source.size() > 64 * 1024)
        throw std::invalid_argument("GAL source exceeds 64 KiB.");
    if (source.size() >= 3
        && static_cast<unsigned char>(source[0]) == 0xef
        && static_cast<unsigned char>(source[1]) == 0xbb
        && static_cast<unsigned char>(source[2]) == 0xbf)
        source.remove_prefix(3);

    GalConfiguration config;
    config.source_ = std::string(source);
    const auto uncommented = stripComments(source);
    std::size_t statementStart = 0;
    while (statementStart < uncommented.size()) {
        const auto terminator = uncommented.find(';', statementStart);
        const auto end = terminator == std::string::npos ? uncommented.size() : terminator;
        const auto statement = trim(std::string_view(uncommented).substr(statementStart, end - statementStart));
        statementStart = terminator == std::string::npos ? uncommented.size() : terminator + 1;
        if (statement.empty()) continue;

        if (keyword(statement, "PIN")) {
            std::size_t position = 3;
            while (position < statement.size() && std::isspace(static_cast<unsigned char>(statement[position]))) ++position;
            const auto numberStart = position;
            while (position < statement.size() && std::isdigit(static_cast<unsigned char>(statement[position]))) ++position;
            if (numberStart == position)
                throw std::invalid_argument("Expected a physical pin number in GAL PIN declaration.");
            unsigned number = 0;
            for (std::size_t i = numberStart; i < position; ++i) {
                const auto digit = static_cast<unsigned>(statement[i] - '0');
                if (number > (255 - digit) / 10)
                    throw std::invalid_argument("GAL pin number is out of range.");
                number = number * 10 + digit;
            }
            while (position < statement.size() && std::isspace(static_cast<unsigned char>(statement[position]))) ++position;
            if (position >= statement.size() || statement[position++] != '=')
                throw std::invalid_argument("Expected '=' in GAL PIN declaration.");
            while (position < statement.size() && std::isspace(static_cast<unsigned char>(statement[position]))) ++position;
            bool inverted = false;
            if (position < statement.size() && statement[position] == '!') {
                inverted = true;
                ++position;
            }
            while (position < statement.size() && std::isspace(static_cast<unsigned char>(statement[position]))) ++position;
            auto signal = readIdentifier(statement, position);
            while (position < statement.size() && std::isspace(static_cast<unsigned char>(statement[position]))) ++position;
            if (position != statement.size())
                throw std::invalid_argument("Unexpected text in GAL PIN declaration.");
            if (std::any_of(config.pins_.begin(), config.pins_.end(),
                    [number, &signal](const Pin& pin) { return pin.number == number || pin.signal == signal; }))
                throw std::invalid_argument("Duplicate GAL pin number or signal: " + signal + ".");
            config.pins_.push_back({number, std::move(signal), inverted});
            continue;
        }

        const auto equals = statement.find('=');
        if (equals == std::string_view::npos) {
            if (keyword(statement, "NAME")) {
                config.name_ = std::string(trim(statement.substr(4)));
            } else if (keyword(statement, "DEVICE")) {
                config.device_ = upper(trim(statement.substr(6)));
            }
            continue;
        }
        std::size_t lhsPosition = 0;
        const auto lhs = readIdentifier(statement.substr(0, equals), lhsPosition);
        if (!trim(statement.substr(lhsPosition, equals - lhsPosition)).empty())
            throw std::invalid_argument("Unexpected text before GAL equation '='.");
        if (config.equations_.contains(lhs))
            throw std::invalid_argument("Duplicate GAL equation: " + lhs + ".");

        std::vector<std::string> tokens;
        const auto expression = trim(statement.substr(equals + 1));
        for (std::size_t i = 0; i < expression.size();) {
            const char ch = expression[i];
            if (std::isspace(static_cast<unsigned char>(ch))) {
                ++i;
            } else if (ch == '!' || ch == '&' || ch == '#' || ch == '(' || ch == ')') {
                tokens.emplace_back(1, ch);
                ++i;
            } else if (ch == '0' || ch == '1') {
                tokens.emplace_back(1, ch);
                ++i;
            } else if (identifierStart(ch)) {
                const auto start = i++;
                while (i < expression.size() && identifierPart(expression[i])) ++i;
                tokens.push_back(upper(expression.substr(start, i - start)));
            } else {
                throw std::invalid_argument("Unsupported token in GAL equation for " + lhs + ".");
            }
        }
        if (tokens.empty()) throw std::invalid_argument("Empty GAL equation for " + lhs + ".");

        std::size_t token = 0;
        unsigned expressionDepth = 0;
        const auto addNode = [&config](Node node) {
            if (node.operation == Operation::Not)
                node.depth = static_cast<std::uint8_t>(config.nodes_.at(node.left).depth + 1);
            else if (node.operation == Operation::And || node.operation == Operation::Or)
                node.depth = static_cast<std::uint8_t>(
                    std::max(config.nodes_.at(node.left).depth, config.nodes_.at(node.right).depth) + 1);
            if (node.depth > 64)
                throw std::invalid_argument("GAL equation nesting exceeds 64 operations.");
            config.nodes_.push_back(std::move(node));
            return config.nodes_.size() - 1;
        };
        std::function<std::size_t()> parseOr;
        std::function<std::size_t()> parseAnd;
        std::function<std::size_t()> parseUnary;
        std::function<std::size_t()> parsePrimary;
        parsePrimary = [&]() -> std::size_t {
            if (token >= tokens.size()) throw std::invalid_argument("Incomplete GAL expression for " + lhs + ".");
            const auto current = tokens[token++];
            if (current == "(") {
                if (++expressionDepth > 64)
                    throw std::invalid_argument("GAL expression nesting exceeds 64 levels.");
                const auto nested = parseOr();
                if (token >= tokens.size() || tokens[token++] != ")")
                    throw std::invalid_argument("Unclosed parenthesis in GAL equation for " + lhs + ".");
                --expressionDepth;
                return nested;
            }
            if (current == "0" || current == "1")
                return addNode({Operation::Constant, {}, current == "1", 0, 0});
            if (current == "!" || current == "&" || current == "#" || current == ")")
                throw std::invalid_argument("Expected a signal in GAL equation for " + lhs + ".");
            return addNode({Operation::Signal, current, false, 0, 0});
        };
        parseUnary = [&]() -> std::size_t {
            if (token < tokens.size() && tokens[token] == "!") {
                if (++expressionDepth > 64)
                    throw std::invalid_argument("GAL expression nesting exceeds 64 levels.");
                ++token;
                const auto child = parseUnary();
                --expressionDepth;
                return addNode({Operation::Not, {}, false, child, 0});
            }
            return parsePrimary();
        };
        parseAnd = [&]() -> std::size_t {
            auto left = parseUnary();
            while (token < tokens.size() && tokens[token] == "&") {
                ++token;
                left = addNode({Operation::And, {}, false, left, parseUnary()});
            }
            return left;
        };
        parseOr = [&]() -> std::size_t {
            auto left = parseAnd();
            while (token < tokens.size() && tokens[token] == "#") {
                ++token;
                left = addNode({Operation::Or, {}, false, left, parseAnd()});
            }
            return left;
        };
        const auto root = parseOr();
        if (token != tokens.size())
            throw std::invalid_argument("Unexpected operator in GAL equation for " + lhs + ".");
        config.equations_.emplace(lhs, root);
    }

    if (config.equations_.empty() || config.pins_.empty())
        throw std::invalid_argument("GAL source contains no pin declarations or equations.");
    return config;
}

std::array<bool, 24> GalConfiguration::simulate(std::span<const bool> pinLevels) const {
    if (pinLevels.size() < 24)
        throw std::invalid_argument("GAL simulation requires all 24 physical pin levels.");
    std::array<bool, 24> outputLevels{};
    std::copy_n(pinLevels.begin(), outputLevels.size(), outputLevels.begin());
    std::array<std::string_view, 64> active{};
    std::size_t activeCount = 0;
    std::function<bool(const std::string&)> evaluateSignal;
    std::function<bool(std::size_t)> evaluateNode;
    evaluateNode = [&](std::size_t index) -> bool {
        const Node& node = nodes_.at(index);
        switch (node.operation) {
        case Operation::Constant: return node.value;
        case Operation::Signal: return evaluateSignal(node.signal);
        case Operation::Not: return !evaluateNode(node.left);
        case Operation::And: {
            const bool left = evaluateNode(node.left);
            const bool right = evaluateNode(node.right);
            return left && right;
        }
        case Operation::Or: {
            const bool left = evaluateNode(node.left);
            const bool right = evaluateNode(node.right);
            return left || right;
        }
        }
        throw std::invalid_argument("Invalid GAL expression node.");
    };
    evaluateSignal = [&](const std::string& name) -> bool {
        const auto inputPin = std::find_if(pins_.begin(), pins_.end(), [&name](const Pin& item) {
            return item.signal == name;
        });
        if (inputPin != pins_.end() && !equations_.contains(name)) {
            if (inputPin->number >= pinLevels.size())
                throw std::invalid_argument("GAL input pin is outside the supplied pin state.");
            return pinLevels[inputPin->number];
        }
        const auto equation = equations_.find(name);
        if (equation == equations_.end())
            throw std::invalid_argument("GAL signal has no input or equation: " + name + ".");
        if (std::find(active.begin(), active.begin() + static_cast<std::ptrdiff_t>(activeCount), name)
            != active.begin() + static_cast<std::ptrdiff_t>(activeCount))
            throw std::invalid_argument("Circular GAL equation involving " + name + ".");
        if (activeCount == active.size())
            throw std::invalid_argument("GAL equation nesting exceeds 64 signals.");
        active[activeCount++] = name;
        const bool value = evaluateNode(equation->second);
        --activeCount;
        return value;
    };
    for (const auto& pin : pins_) {
        if (!equations_.contains(pin.signal)) continue;
        const bool internalLevel = evaluateSignal(pin.signal);
        outputLevels[pin.number] = pin.inverted ? !internalLevel : internalLevel;
    }
    return outputLevels;
}

void GalConfiguration::validateV11() const {
    struct ExpectedPin { unsigned number; const char* signal; bool inverted; bool output; };
    static constexpr std::array expected{
        ExpectedPin{1, "PHI2", false, false},
        ExpectedPin{2, "A8", false, false}, ExpectedPin{3, "A9", false, false},
        ExpectedPin{4, "A10", false, false}, ExpectedPin{5, "A11", false, false},
        ExpectedPin{6, "A12", false, false}, ExpectedPin{7, "A13", false, false},
        ExpectedPin{8, "A14", false, false}, ExpectedPin{9, "A15", false, false},
        ExpectedPin{10, "RW", false, false}, ExpectedPin{11, "WRITE_LOCK", false, false},
        ExpectedPin{13, "RESET_N", false, false},
        ExpectedPin{23, "RAM_CS", true, true}, ExpectedPin{22, "MMU_A", true, true},
        ExpectedPin{21, "MMU_B", true, true}, ExpectedPin{20, "ROM_CS", true, true},
        ExpectedPin{19, "IO_CS", true, true}, ExpectedPin{18, "MEMR", true, true},
        ExpectedPin{17, "MEMW", true, true}, ExpectedPin{16, "EEPROM_WE", true, true},
    };
    if (device_ != "G22V10")
        throw std::invalid_argument("GAL source must target a GAL22V10 device.");
    if (pins_.size() != expected.size())
        throw std::invalid_argument("GAL source pinout contains unsupported pins.");
    for (const auto& wanted : expected) {
        const auto pin = std::find_if(pins_.begin(), pins_.end(), [&wanted](const Pin& item) {
            return item.number == wanted.number;
        });
        if (pin == pins_.end() || pin->signal != wanted.signal || pin->inverted != wanted.inverted)
            throw std::invalid_argument("GAL pinout does not match the BigBoard 11-1-1 wiring.");
        if (wanted.output && !equations_.contains(wanted.signal))
            throw std::invalid_argument("GAL output equation is missing: " + std::string(wanted.signal) + ".");
        if (!wanted.output && equations_.contains(wanted.signal))
            throw std::invalid_argument("GAL input is redefined as an equation: " + std::string(wanted.signal) + ".");
    }

    for (const auto& pin : pins_) {
        if (equations_.contains(pin.signal)) continue;
        const bool knownInput = std::any_of(expected.begin(), expected.end(),
            [&pin](const ExpectedPin& item) { return !item.output && pin.signal == item.signal; });
        if (!knownInput)
            throw std::invalid_argument("BigBoard 11-1-1 does not provide GAL input " + pin.signal + ".");
    }

    const std::array<bool, 24> pinLevels{};
    (void)simulate(pinLevels);
}

}

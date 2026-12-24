#pragma once

#include "p65/machine.hpp"
#include <iosfwd>

int runCliSession(p65::Machine& machine, std::istream& input, std::ostream& output);

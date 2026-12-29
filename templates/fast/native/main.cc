// The program: reads series of readings, one on each line, and prints the largest rise of each. What is computed is in
// largest_rise.cc; nothing here is compared with Lean by `mil native`, so keep it thin. The workload tests it.
#include <charconv>
#include <cstdio>
#include <iostream>
#include <string>
#include <vector>
#include "mil_native.h"

// The readings on a line: whole numbers below 2^32 with one space between them. False if it holds anything else.
static bool parse(const std::string &line, std::vector<uint32_t> &readings) {
  readings.clear();
  const char *at = line.data(), *end = at + line.size();
  while (at != end) {
    uint32_t r;
    auto [next, error] = std::from_chars(at, end, r);
    if (error != std::errc()) return false;
    readings.push_back(r);
    at = next;
    if (at != end && (*at++ != ' ' || at == end)) return false;
  }
  return true;
}

int main() {
  std::string line;
  std::vector<uint32_t> readings;
  for (size_t number = 1; std::getline(std::cin, line); number++) {
    if (!parse(line, readings)) {
      std::cout.flush();
      std::cerr << "line " << number << ": expected whole numbers below 2^32 with one space between them\n";
      return 1;
    }
    std::cout << largest_rise(readings.data(), readings.size()) << '\n';
  }
  std::cout.flush();
  if (std::cin.bad() || std::ferror(stdin)) { std::cerr << "the input could not be read to its end\n"; return 1; }
  if (!std::cout) { std::cerr << "the answers could not be written\n"; return 1; }
  return 0;
}

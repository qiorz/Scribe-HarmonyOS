#pragma once
#include "asr/engine.h"
#include "x90cpu/parakeet.h"

namespace scribe::x90 {
// Owned by a single session. Exceptions propagate before any cue is committed.
class Hybrid {
  public:
    explicit Hybrid(const std::string &models);
    ~Hybrid();
    std::vector<std::vector<Cue>> decode(const std::vector<x90cpu::Segment> &spans);

  private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
} // namespace scribe::x90

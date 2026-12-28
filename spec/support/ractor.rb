# frozen_string_literal: true

# Ruby 3.x returns a Ractor::Port that answers #take; Ruby 4 renames it #value.
def ractor_result(port)
  port.respond_to?(:value) ? port.value : port.take
end

# Windows Ruby 4.0: an in-process Ractor whose result the main Ractor waits
# on deadlocks intermittently — whichever worker example runs first hangs
# the suite (eikogram/eikogram-svg-conform#196: windows-latest jobs
# 161075720604 and 161075267540, each stuck in a different worker example;
# eikogram-postsvg found the same on three consecutive runs and skips its
# worker group too). The worker examples still run on Linux and macOS.
RACTOR_WORKER_SKIP =
  Gem.win_platform? && "in-process Ractor deadlock on Windows Ruby 4.0"

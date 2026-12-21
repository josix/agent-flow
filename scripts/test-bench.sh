#!/bin/bash
# test-bench.sh - The cases of evals/bench hold what they promise, and bench.py scores and checks as documented.
# Calls no model.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v python3 >/dev/null || { echo "⚠ skipped: python3 is not installed"; exit 0; }
python3 evals/bench/bench.py check
python3 -B evals/bench/test_bench.py

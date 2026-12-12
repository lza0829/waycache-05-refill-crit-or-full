#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 第一道门禁：六套黄金主存仿真 + 逻辑综合零锁存 + 配置方案完整性
sh "$ROOT/scripts/run_batch_traces.sh"
sh "$ROOT/scripts/run_synth.sh"
sh "$ROOT/scripts/check_profiles.sh"

# 第二道门禁：回填返回策略联检（两档策略 × 四档样本，独立 Python 核验，不替代上一门禁）
sh "$ROOT/scripts/run_policy_gate.sh"

echo "VERIFY_ALL_PASS"

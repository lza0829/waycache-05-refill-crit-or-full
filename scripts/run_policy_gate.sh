#!/bin/sh
# 第二道门禁：回填返回策略联检门。
# 先现场重跑两档策略四档样本仿真，再调用独立的 Python 策略门做一致性核验。
# 本门只负责策略对齐与半行成品互换判定，不替代六套仿真与综合零锁存检查。
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

sh "$ROOT/scripts/run_refill_policy.sh"

PY="$(command -v python3 || true)"
if [ -z "$PY" ]; then
  echo "POLICY_GATE_FAIL python3_missing"
  exit 1
fi

PYTHONPATH="$ROOT" "$PY" - "$ROOT" <<'PYEOF'
import sys
from harness.policy_gate import evaluate_policy_gate

result = evaluate_policy_gate()
for item in result["checks"]:
    mark = "OK  " if item["ok"] else "BAD "
    print(f"POLICY_GATE {mark}{item['name']} :: {item['detail']}")

if result["passed"]:
    print(f"POLICY_GATE_PASS active={result['active_policy']}")
    sys.exit(0)
print(f"POLICY_GATE_FAIL active={result['active_policy']}")
sys.exit(1)
PYEOF

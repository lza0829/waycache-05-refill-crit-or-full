#!/bin/sh
# 切换慢存回填返回策略并重新生成 RTL 编译宏头文件。
# 用法: sh scripts/set_refill_policy.sh [crit_first|line_done]
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
POLICY="${1:-}"

if [ "$POLICY" != "crit_first" ] && [ "$POLICY" != "line_done" ]; then
  echo "POLICY_FAIL unknown_policy got=$POLICY expected=crit_first|line_done"
  exit 1
fi

ACTIVE="$ROOT/policies/active_policy.cfg"
HEADER="$ROOT/rtl/wc_refill_policy.vh"

# 重写唯一真源（保留注释头）
cat > "$ACTIVE" <<EOF
# 当前生效的慢存回填返回策略（唯一真源，由 scripts/set_refill_policy.sh 维护）
# crit_first = 关键字抢返：目标关键字那一拍返回即当场交数，半行阶段有成品
# line_done  = 整行落定：四字全部装满落定前不吐出任何成品，半行阶段无成品
active=$POLICY
EOF

if [ "$POLICY" = "crit_first" ]; then
  MACRO="WC_REFILL_CRIT_FIRST"
  CN="关键字抢返"
else
  MACRO="WC_REFILL_LINE_DONE"
  CN="整行落定"
fi

cat > "$HEADER" <<EOF
// 自动生成，请勿手改：由 scripts/set_refill_policy.sh 依据 policies/active_policy.cfg 生成
// 当前策略：$CN（$POLICY）
\`ifndef WC_REFILL_POLICY_VH
\`define WC_REFILL_POLICY_VH
\`define $MACRO 1
\`endif
EOF

echo "POLICY_SWITCHED active=$POLICY macro=$MACRO header=$HEADER"

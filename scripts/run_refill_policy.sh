#!/bin/sh
# 回填返回策略专项联检：同一套四档样本激励分别以 crit_first / line_done 编译运行，
# 产出两份机读日志，供 harness 策略门与观测工作台对齐核验。
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"
RTL="rtl/addr_decoder.v rtl/tag_array.v rtl/data_array.v rtl/repl_lru.v rtl/hit_arbiter.v rtl/wb_buffer.v rtl/refill_fsm.v rtl/maint_engine.v rtl/perf_counters.v rtl/bus_watchdog.v rtl/line_checksum.v rtl/waycache_top.v"

# 开跑前快照用户当前选定策略：批处理内部切换会覆写唯一真源，结尾必须还原到快照值
RESTORE_MODE="$(sed -n 's/^active=//p' "$ROOT/policies/active_policy.cfg" | tr -d '[:space:]')"

run_mode() {
  MODE="$1"
  sh "$ROOT/scripts/set_refill_policy.sh" "$MODE" >/dev/null
  iverilog -g2005 -I rtl -o "$OUT/refill_policy_${MODE}.vvp" $RTL tb/tb_refill_policy.v
  vvp "$OUT/refill_policy_${MODE}.vvp" 2>&1 | tee "$OUT/refill_policy_${MODE}.log"
  grep -q "SIM_PASS refill_policy" "$OUT/refill_policy_${MODE}.log"
}

run_mode crit_first
run_mode line_done

# 还原开跑前生效的策略（冷启动重跑后联检终评仍紧贴同一套策略）
sh "$ROOT/scripts/set_refill_policy.sh" "$RESTORE_MODE" >/dev/null
echo "REFILL_POLICY_BATCH_PASS modes=crit_first,line_done restored=$RESTORE_MODE"

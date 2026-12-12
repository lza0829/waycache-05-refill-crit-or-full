# 慢存回填返回策略

本目录是慢存四字突发回填「返回时机」两档策略的唯一管理入口。

## 两档策略

| 目录 | 策略代号 | 半行阶段（行未装满）行为 |
| --- | --- | --- |
| `refill_crit/` | `crit_first` 关键字抢返 | 关键字旁路钩核查到目标关键字拍已返回，双路命中页立即交出该关键字读数；黄金主存在该拍同步对读 |
| `refill_full/` | `line_done` 整行落定 | 四字全部装满落定前，双路命中页不吐任何成品；黄金主存不声称半行可交付 |

两档策略都**不改动未缺失、原本直接命中的常规请求**：该路径不经过回填状态机，在查表状态当拍交数。

## 文件与切换

- `active_policy.cfg`：当前生效策略的**唯一真源**（`active=crit_first|line_done`）。
- `set_refill_policy.sh <mode>`（位于 `scripts/`）：重写真源并据此生成 RTL 编译宏
  `rtl/wc_refill_policy.vh`（`WC_REFILL_CRIT_FIRST` 或 `WC_REFILL_LINE_DONE`）。
- `refill_crit/policy.txt`、`refill_full/policy.txt`：两档策略的文字规格与半行成品语义。

切换策略后，对同一份缺失回填样本，行首字与行末字样本在半行阶段「有无成品」的结论整表互换；
无缺失直接命中对照在两档下均维持绿灯。

## 两个独立核验钩子

1. **回填关键字旁路钩**：`refill_fsm.crit_capture_pulse`（目标字拍组合脉冲）+ `captured_target_word`，
   顶层仅在 `crit_first` 编译下据此提前应答；`line_done` 下该钩不触发对外成品。
2. **邻核回填拍私有读钩**：`refill_fsm.refill_beat_count` 经 `waycache_top.dbg_refill_beats`、
   `dual_bank_guard` 甲乙各自独立引出，双线程并行取数互不串扰。
3. **黄金主存关键字对读钩**：`tb_refill_policy.v` 对每个慢存返回字拍逐拍与黄金主存核对（`REFILL_BEAT match=`）。

若旁路钩残缺、邻核私拍直通或对读钩未接入，慢存回填页的返回拍序就会与双路命中的半行读出状态脱节，
由第二道门禁（`scripts/run_policy_gate.sh` → `harness/policy_gate.py`）拦截。

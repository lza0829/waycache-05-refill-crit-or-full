"""回填返回策略联检门：独立于硬件仿真与综合净查的第二道门禁。

职责（只核验策略一致性，不替代任何仿真/综合判定）：
1. 读取 policies/active_policy.cfg 当前生效策略，并核对生成头文件宏与之一致；
2. 解析两档策略日志（refill_policy_crit_first.log / refill_policy_line_done.log）：
   - 四档样本（行首/行中/行末缺失 + 无缺失命中对照）的半行成品结论；
   - 慢存逐拍 REFILL_BEAT 与黄金主存对读必须全 match=1；
3. 断言调换策略后，行首与行末两份缺失样本的半行成品结论整表互换；
4. 断言无缺失命中对照在两档策略下恒为命中绿灯、永不走旁路。

任何一项不成立即判定失败，返回结构化结果供联检终评与观测页使用。
"""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
POLICIES_DIR = ROOT / "policies"
ACTIVE_CFG = POLICIES_DIR / "active_policy.cfg"
HEADER = ROOT / "rtl" / "wc_refill_policy.vh"
RUNS_DIR = ROOT / "data" / "runs"

MODES = ("crit_first", "line_done")
MISS_LABELS = ("line_head_off0", "line_mid_off2", "line_tail_off3")
HIT_LABEL = "no_miss_hit"

_KV_RE = re.compile(r"([a-zA-Z0-9_]+)=([^\s]+)")


def _parse_kv(line: str, token: str) -> dict[str, str]:
    marker = token + " "
    if marker not in line:
        return {}
    return dict(_KV_RE.findall(line.split(marker, 1)[1]))


def read_active_policy() -> str:
    for raw in ACTIVE_CFG.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line.startswith("active="):
            value = line.split("=", 1)[1].strip()
            if value in MODES:
                return value
    return ""


def header_macro_matches(policy: str) -> bool:
    if not HEADER.exists():
        return False
    text = HEADER.read_text(encoding="utf-8")
    expect_macro = "WC_REFILL_CRIT_FIRST" if policy == "crit_first" else "WC_REFILL_LINE_DONE"
    other = "WC_REFILL_LINE_DONE" if policy == "crit_first" else "WC_REFILL_CRIT_FIRST"
    return f"`define {expect_macro} 1" in text and f"`define {other} 1" not in text


def parse_policy_log(path: Path) -> dict:
    if not path.exists():
        return {"present": False, "samples": [], "beats_total": 0, "beats_match": 0, "sim_pass": False, "tag_mode": ""}

    text = path.read_text(encoding="utf-8", errors="replace")
    samples: list[dict[str, str]] = []
    beats_total = 0
    beats_match = 0
    tag_mode = ""

    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("SAMPLE "):
            kv = _parse_kv(line, "SAMPLE")
            if kv:
                samples.append(kv)
        elif line.startswith("REFILL_BEAT "):
            kv = _parse_kv(line, "REFILL_BEAT")
            if kv:
                beats_total += 1
                if kv.get("match") == "1":
                    beats_match += 1
        elif line.startswith("POLICY_TAG "):
            kv = _parse_kv(line, "POLICY_TAG")
            tag_mode = kv.get("mode", "")

    return {
        "present": True,
        "samples": samples,
        "beats_total": beats_total,
        "beats_match": beats_match,
        "sim_pass": "SIM_PASS refill_policy" in text,
        "tag_mode": tag_mode,
    }


def _sample_map(parsed: dict) -> dict[str, dict[str, str]]:
    return {s.get("label", ""): s for s in parsed.get("samples", [])}


def evaluate_policy_gate() -> dict:
    """返回结构化核验结果。passed 为总判定，checks 列出每条独立断言。"""
    checks: list[dict[str, object]] = []

    def add(name: str, ok: bool, detail: str) -> None:
        checks.append({"name": name, "ok": bool(ok), "detail": detail})

    active = read_active_policy()
    add("生效策略可读且合法", active in MODES, f"active={active or '缺失'}")
    add(
        "RTL 策略头与唯一真源一致",
        bool(active) and header_macro_matches(active),
        f"active={active}，头文件={HEADER.name}",
    )

    logs: dict[str, dict] = {}
    for mode in MODES:
        parsed = parse_policy_log(RUNS_DIR / f"refill_policy_{mode}.log")
        logs[mode] = parsed
        add(
            f"{mode} 策略日志存在且仿真通过",
            parsed["present"] and parsed["sim_pass"],
            "存在" if parsed["present"] else "缺失",
        )
        add(
            f"{mode} 策略标签与编译模式一致",
            parsed.get("tag_mode") == mode,
            f"tag={parsed.get('tag_mode') or '无'}",
        )
        add(
            f"{mode} 慢存逐拍黄金主存对读全部一致",
            parsed["beats_total"] > 0 and parsed["beats_total"] == parsed["beats_match"],
            f"对读 {parsed['beats_match']}/{parsed['beats_total']} 拍一致",
        )

    crit_map = _sample_map(logs["crit_first"])
    line_map = _sample_map(logs["line_done"])

    # 四档样本齐全性
    expected = set(MISS_LABELS) | {HIT_LABEL}
    add(
        "两档策略均备齐四档样本（行首/行中/行末缺失+命中对照）",
        expected.issubset(crit_map.keys()) and expected.issubset(line_map.keys()),
        f"crit={sorted(crit_map.keys())} line={sorted(line_map.keys())}",
    )

    # 单档内部：抢返三档缺失必须半行有成品；整行三档必须无成品
    crit_miss_ok = all(crit_map.get(lbl, {}).get("half_product") == "1" for lbl in MISS_LABELS)
    line_miss_ok = all(line_map.get(lbl, {}).get("half_product") == "0" for lbl in MISS_LABELS)
    add("抢返策略三份缺失样本半行阶段均有成品", crit_miss_ok, "行首/行中/行末 half_product 应全为 1")
    add("整行策略三份缺失样本半行阶段均无成品", line_miss_ok, "行首/行中/行末 half_product 应全为 0")

    # 调换策略后行首与行末结论整表互换（这里对全部三档缺失做互换断言，覆盖更严）
    swap_ok = True
    swap_detail = []
    for lbl in MISS_LABELS:
        c = crit_map.get(lbl, {}).get("half_product")
        d = line_map.get(lbl, {}).get("half_product")
        ok = c == "1" and d == "0"
        swap_ok = swap_ok and ok
        swap_detail.append(f"{lbl}: crit={c} line={d}")
    add("调换策略后缺失样本半行成品结论整表互换", swap_ok, "；".join(swap_detail))

    # 无缺失命中对照：两策略恒命中、无旁路、绿灯
    hit_ok = True
    hit_detail = []
    for mode in MODES:
        s = _sample_map(logs[mode]).get(HIT_LABEL, {})
        ok = s.get("rsp_hit") == "1" and s.get("bypass") == "0" and s.get("half_product") == "0"
        hit_ok = hit_ok and ok
        hit_detail.append(f"{mode}: hit={s.get('rsp_hit')} bypass={s.get('bypass')}")
    add("无缺失命中对照两策略均直接命中且不走旁路", hit_ok, "；".join(hit_detail))

    # 返回数据与黄金主存一致（四档 × 两策略）
    data_ok = True
    for mode in MODES:
        for s in logs[mode]["samples"]:
            if s.get("rdata") != s.get("golden"):
                data_ok = False
    add("四档样本两策略返回数据均等于黄金主存", data_ok, "逐样本 rdata==golden")

    passed = all(item["ok"] for item in checks)
    return {
        "passed": passed,
        "active_policy": active,
        "checks": checks,
        "logs": logs,
        "crit_samples": crit_map,
        "line_samples": line_map,
    }

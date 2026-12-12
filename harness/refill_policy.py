"""回填返回策略的读取与视图组装助手：集中管理策略中文元数据，供各观测页复用。"""

from __future__ import annotations

from harness import policy_gate

POLICY_META = {
    "crit_first": {
        "name": "关键字抢返",
        "half_line": "半行阶段有成品",
        "desc": "目标关键字那一拍返回即当场交数，其余字后台补齐",
        "profile_code": "refill_crit_first",
    },
    "line_done": {
        "name": "整行落定",
        "half_line": "半行阶段无成品",
        "desc": "四字全部装满落定后才统一放行读数",
        "profile_code": "refill_line_done",
    },
}


def active_policy() -> str:
    return policy_gate.read_active_policy()


def active_meta() -> dict[str, str]:
    return POLICY_META.get(active_policy(), POLICY_META["line_done"])


def policy_gate_view() -> dict:
    """轻量读取策略门最近一次结果（不触发重跑），供联检终评页展示。"""
    return policy_gate.evaluate_policy_gate()

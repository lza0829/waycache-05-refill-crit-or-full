"""路存观测服务接口：只输出结构化展示字段，确保页面无原始文本甩屏。"""

from __future__ import annotations

from typing import Any

from fastapi import FastAPI, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware

from harness import refill_policy, views
from harness.policy_gate import MODES as POLICY_MODES

app = FastAPI(title="路存 · 二路组相联片上缓存观测服务", version="1.0.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


def _sanitize(payload: dict[str, Any]) -> dict[str, Any]:
    clean_highlights = []
    for item in payload.get("highlights") or []:
        if isinstance(item, str):
            text = item.strip()
            if text and not text.startswith("{") and not text.startswith("["):
                clean_highlights.append(text)
    out: dict[str, Any] = {
        "title": str(payload.get("title") or ""),
        "subtitle": str(payload.get("subtitle") or ""),
        "status": str(payload.get("status") or "ready"),
        "metrics": list(payload.get("metrics") or []),
        "highlights": clean_highlights,
    }
    if payload.get("query_addr"):
        out["query_addr"] = str(payload["query_addr"])
    if payload.get("table") is not None:
        out["table"] = payload["table"]
    if payload.get("secondary_table") is not None:
        out["secondary_table"] = payload["secondary_table"]
    if payload.get("wave_table") is not None:
        out["wave_table"] = payload["wave_table"]
    if payload.get("wave_tracks") is not None:
        out["wave_tracks"] = payload["wave_tracks"]
    return out


@app.get("/api/health")
def health():
    return {"status": "pass", "service": "waycache", "ready": True}


@app.get("/api/overview")
def api_overview():
    return _sanitize(views.overview_view())


@app.get("/api/decode")
def api_decode(addr: str = Query(default="0x000D")):
    return _sanitize(views.decode_view(addr))


@app.get("/api/lookup")
def api_lookup_get():
    return _sanitize(views.lookup_view(force_run=False))


@app.post("/api/lookup")
def api_lookup_run():
    return _sanitize(views.lookup_view(force_run=True))


@app.get("/api/evict")
def api_evict_get():
    return _sanitize(views.evict_view(force_run=False))


@app.post("/api/evict")
def api_evict_run():
    return _sanitize(views.evict_view(force_run=True))


@app.get("/api/refill")
def api_refill_get():
    return _sanitize(views.refill_view(force_run=False))


@app.post("/api/refill")
def api_refill_run():
    return _sanitize(views.refill_view(force_run=True))


@app.get("/api/maint")
def api_maint_get():
    return _sanitize(views.maint_view(force_run=False))


@app.post("/api/maint")
def api_maint_run():
    return _sanitize(views.maint_view(force_run=True))


@app.get("/api/watchdog")
def api_watchdog_get():
    return _sanitize(views.watchdog_view(force_run=False))


@app.post("/api/watchdog")
def api_watchdog_run():
    return _sanitize(views.watchdog_view(force_run=True))


@app.get("/api/dual")
def api_dual_get():
    return _sanitize(views.dual_view(force_run=False))


@app.post("/api/dual")
def api_dual_run():
    return _sanitize(views.dual_view(force_run=True))


@app.get("/api/batch")
def api_batch_get():
    return _sanitize(views.batch_view(force_run=False))


@app.post("/api/batch")
def api_batch_run():
    return _sanitize(views.batch_view(force_run=True))


@app.get("/api/waves")
def api_waves_get():
    return _sanitize(views.waves_view(force_run=False))


@app.post("/api/waves")
def api_waves_run():
    return _sanitize(views.waves_view(force_run=True))


@app.get("/api/synth")
def api_synth_get():
    return _sanitize(views.synth_view(force_run=False))


@app.post("/api/synth")
def api_synth_run():
    return _sanitize(views.synth_view(force_run=True))


@app.get("/api/verdict")
def api_verdict_get():
    return _sanitize(views.verdict_view(force_run=False))


@app.post("/api/verdict")
def api_verdict_run():
    return _sanitize(views.verdict_view(force_run=True))


@app.get("/api/refill-policy")
def api_refill_policy_get():
    active = refill_policy.active_policy()
    meta = refill_policy.POLICY_META.get(active, {})
    gate = refill_policy.policy_gate_view()
    return {
        "active": active,
        "name": meta.get("name", ""),
        "half_line": meta.get("half_line", ""),
        "desc": meta.get("desc", ""),
        "available_modes": list(POLICY_MODES),
        "gate_passed": bool(gate.get("passed")),
    }


@app.post("/api/refill-policy/{mode}")
def api_refill_policy_switch(mode: str):
    if mode not in POLICY_MODES:
        raise HTTPException(status_code=400, detail=f"未知策略 {mode}，仅支持 {list(POLICY_MODES)}")
    # 直接调用脚本封装，保持与命令行同一切换入口（唯一真源 + 头文件原子更新）
    import subprocess

    proc = subprocess.run(
        ["sh", str(views.runner.SCRIPTS_DIR / "set_refill_policy.sh"), mode],
        cwd=str(views.runner.ROOT),
        capture_output=True,
        text=True,
        timeout=30,
    )
    if proc.returncode != 0:
        raise HTTPException(status_code=500, detail=(proc.stderr or proc.stdout or "策略切换失败"))
    meta = refill_policy.POLICY_META[mode]
    return {
        "active": mode,
        "name": meta["name"],
        "half_line": meta["half_line"],
        "switched": True,
        "notice": "已切换 RTL 编译策略；点击“运行双策略样本验证”重新编译并刷新四档样本与时序。",
    }

"""종합 순위 계산과 주간/월간 집계.

점수 체계
- 출처별 점수: 그날 그 출처 순위를 0~100으로 환산 (1위=100).
- 일간 종합 점수: Σ(출처 가중치 × 출처별 점수) / Σ(종합에 쓰는 전체 출처 가중치).
  모든 출처에서 1위면 100, 한 출처에서만 1위면 100/출처 수. 여러 출처에서 함께
  뜬 키워드가 위로 올라간다.
- 주간/월간 점수: 출처별로 '그 출처 데이터가 있던 날'의 일평균 점수를 낸 뒤 가중 합산.
  하루 반짝한 키워드보다 꾸준히 관심을 받은 키워드가 위로 올라가고, 위키백과처럼 하루 늦게
  확정되는 출처 때문에 진행 중인 기간의 점수가 깎이지 않는다.
"""

from __future__ import annotations

from . import SCHEMA_VERSION
from .sources import ALL as SOURCE_MODULES
from .sources import DISPLAY_PRIORITY

# 기간 집계 시 지표 합산 방식 (기본은 합계)
PERIOD_METRIC_MODE = {"youtube": "max"}


def _priority(source_id: str) -> int:
    return DISPLAY_PRIORITY.index(source_id) if source_id in DISPLAY_PRIORITY else len(DISPLAY_PRIORITY)


def build_combined(blocks: list[dict], weights: dict[str, float], total_weight: float, top_n: int) -> list[dict]:
    acc: dict[str, dict] = {}
    if total_weight <= 0:
        return []
    for block in blocks:
        w = weights.get(block["id"], 0.0)
        if w <= 0 or block.get("status") != "ok":
            continue
        best: dict[str, dict] = {}
        for it in block.get("items", []):
            m = it.get("match")
            if m and (m not in best or it["score"] > best[m]["score"]):
                best[m] = it
        for m, it in best.items():
            e = acc.setdefault(m, {"key": m, "names": {}, "image": None, "hits": []})
            e["names"][block["id"]] = it["keyword"]
            if it.get("image") and not e["image"]:
                e["image"] = it["image"]
            e["hits"].append(
                {"id": block["id"], "rank": it["rank"], "score": it["score"],
                 "contribution": round(w * it["score"] / total_weight, 2)}
            )
    out = []
    for e in acc.values():
        name_src = min(e["names"], key=_priority)
        hits = sorted(e["hits"], key=lambda h: -h["contribution"])
        out.append(
            {
                "key": e["key"],
                "keyword": e["names"][name_src],
                "score": round(sum(h["contribution"] for h in hits), 2),
                "days": 1,
                "image": e["image"],
                "sources": hits,
            }
        )
    out.sort(key=lambda x: (-x["score"], -len(x["sources"]), x["key"]))
    out = out[:top_n]
    for i, c in enumerate(out, start=1):
        c["rank"] = i
    return out


def apply_previous(doc: dict, prev_doc: dict | None) -> None:
    prev = {c["key"]: c["rank"] for c in (prev_doc or {}).get("combined", [])}
    doc["hasPrevious"] = prev_doc is not None and bool(prev)
    for c in doc["combined"]:
        c["prevRank"] = prev.get(c["key"])


def finalize_daily(doc: dict, prev_doc: dict | None, weights: dict, total_weight: float,
                   combined_top_n: int, today_iso: str, now_iso: str) -> dict:
    doc["schemaVersion"] = SCHEMA_VERSION
    doc["start"] = doc["end"] = doc["key"]
    doc["days"] = [doc["key"]]
    doc["combined"] = build_combined(doc["sources"], weights, total_weight, combined_top_n)
    apply_previous(doc, prev_doc)
    doc["isPartial"] = doc["key"] >= today_iso or any(b.get("status") == "pending" for b in doc["sources"])
    doc["generatedAt"] = now_iso
    return doc


def _ok_days(source_id: str, dailies: list[dict]) -> int:
    return sum(1 for d in dailies for b in d["sources"] if b["id"] == source_id and b.get("status") == "ok")


def _aggregate_source(source_id: str, dailies: list[dict], top_n: int) -> dict:
    n = len(dailies)
    n_ok = _ok_days(source_id, dailies)
    acc: dict[str, dict] = {}
    statuses, updated = [], []
    for doc in dailies:
        block = next((b for b in doc["sources"] if b["id"] == source_id), None)
        if block is None:
            continue
        statuses.append(block.get("status"))
        if block.get("updatedAt"):
            updated.append(block["updatedAt"])
        if block.get("status") != "ok":
            continue
        for it in block.get("items", []):
            e = acc.setdefault(it["key"], {"sum": 0.0, "days": 0, "best": it["rank"], "msum": 0, "mmax": 0})
            e["sum"] += it["score"]
            e["days"] += 1
            e["best"] = min(e["best"], it["rank"])
            e["msum"] += it.get("metric") or 0
            e["mmax"] = max(e["mmax"], it.get("metric") or 0)
            # 표시용 필드는 가장 최근 날짜 값으로 덮어쓴다
            for f in ("key", "match", "keyword", "subtitle", "url", "image", "news"):
                if it.get(f) is not None:
                    e[f] = it[f]
    mod = SOURCE_MODULES.get(source_id)
    mode = PERIOD_METRIC_MODE.get(source_id, "sum")
    items = []
    for e in acc.values():
        metric = e["mmax"] if mode == "max" else e["msum"]
        item = {f: e[f] for f in ("key", "match", "keyword", "subtitle", "url", "image", "news") if f in e}
        item.update(
            {
                "score": round(e["sum"] / n_ok, 2) if n_ok else 0.0,
                "bestRank": e["best"],
                "days": e["days"],
                "metric": metric or None,
                "metricText": mod.format_metric(metric, aggregated=(mode == "sum")) if mod else None,
            }
        )
        items.append(item)
    items.sort(key=lambda x: (-x["score"], x["bestRank"], x["key"]))
    items = items[:top_n]
    for i, it in enumerate(items, start=1):
        it["rank"] = i
    ok_days = statuses.count("ok")
    status = "ok" if ok_days else (statuses[-1] if statuses else "missing")
    return {
        "id": source_id,
        "status": status,
        "message": f"{n}일 중 {ok_days}일 수집" if n and ok_days < n else None,
        "updatedAt": max(updated) if updated else None,
        "items": items,
    }


def aggregate_period(region: str, period: str, key: str, start: str, end: str, dailies: list[dict],
                     source_ids: list[str], prev_doc: dict | None, top_n: int, combined_top_n: int,
                     today_iso: str, now_iso: str, weights: dict[str, float] | None = None,
                     total_weight: float | None = None) -> dict | None:
    # 어떤 출처도 데이터가 없는 날(예: 수집 시작 전, 집계 대기)은 평균 계산에서 뺀다
    dailies = sorted((d for d in dailies if any(b.get("status") == "ok" for b in d["sources"])),
                     key=lambda d: d["key"])
    if not dailies:
        return None
    n = len(dailies)
    blocks = [_aggregate_source(sid, dailies, top_n) for sid in source_ids]
    weights = weights if weights is not None else {sid: 1.0 for sid in source_ids}
    if total_weight is None:
        total_weight = sum(w for w in weights.values() if w > 0)
    ok_days = {sid: _ok_days(sid, dailies) for sid in source_ids}

    rank_by_match: dict[str, dict[str, int]] = {}
    for b in blocks:
        m = rank_by_match.setdefault(b["id"], {})
        for it in b["items"]:
            if it.get("match") and it["match"] not in m:
                m[it["match"]] = it["rank"]

    acc: dict[str, dict] = {}
    for i, doc in enumerate(dailies):
        for c in doc.get("combined", []):
            e = acc.setdefault(c["key"], {"series": [0.0] * n, "sum": 0.0, "days": 0, "best": c["rank"],
                                          "hits": {}, "keyword": c["keyword"], "image": None})
            e["series"][i] = c["score"]
            e["sum"] += c["score"]
            e["days"] += 1
            e["best"] = min(e["best"], c["rank"])
            e["keyword"] = c["keyword"]
            e["image"] = c.get("image") or e["image"]
            for h in c["sources"]:
                e["hits"][h["id"]] = e["hits"].get(h["id"], 0.0) + h["score"]
    combined = []
    for k, e in acc.items():
        hits = []
        for sid, total in e["hits"].items():
            avg = total / max(ok_days.get(sid, 0), 1)
            contribution = weights.get(sid, 0.0) * avg / total_weight if total_weight else 0.0
            hits.append({"id": sid, "rank": rank_by_match.get(sid, {}).get(k),
                         "score": round(avg, 2), "contribution": round(contribution, 2)})
        hits.sort(key=lambda h: -h["contribution"])
        combined.append(
            {"key": k, "keyword": e["keyword"], "score": round(sum(h["contribution"] for h in hits), 2),
             "days": e["days"],
             "bestRank": e["best"], "image": e["image"], "sources": hits,
             "series": [round(s, 2) for s in e["series"]]}
        )
    combined.sort(key=lambda x: (-x["score"], -x["days"], x["bestRank"], x["key"]))
    combined = combined[:combined_top_n]
    for i, c in enumerate(combined, start=1):
        c["rank"] = i

    doc = {
        "schemaVersion": SCHEMA_VERSION,
        "region": region,
        "period": period,
        "key": key,
        "start": start,
        "end": end,
        "isPartial": end >= today_iso or any(d.get("isPartial") for d in dailies),
        "generatedAt": now_iso,
        "days": [d["key"] for d in dailies],
        # 아직 확정되지 않은 날(오늘, 위키백과 집계 대기 등) — 앱은 추이 차트에서 이 날을 뺀다
        "partialDays": [d["key"] for d in dailies if d.get("isPartial")],
        "sources": blocks,
        "combined": combined,
    }
    apply_previous(doc, prev_doc)
    return doc

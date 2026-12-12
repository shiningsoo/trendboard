"""수집 실행 진입점.

  python -m trendcollector --out ../data                 # 정기 수집
  python -m trendcollector --out ../data --backfill-days 35   # 최초 1회: 위키백과 과거 데이터 채우기
  python -m trendcollector --out ../data --no-fetch       # 수집 없이 집계/색인만 다시 계산
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
import xml.etree.ElementTree as ET
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from . import SCHEMA_VERSION
from .aggregate import aggregate_period, finalize_daily
from .sources import ALL as SOURCE_MODULES
from .sources import empty_block, google_trends, wikipedia, youtube
from .store import Store
from .util import (FetchError, iso_z, month_key, month_range, parse_iso_z, prev_key, utc_now,
                   week_key, week_range)

DEFAULT_CONFIG = Path(__file__).resolve().parent.parent / "config.json"
WIKIPEDIA_LOOKBACK_DAYS = 7  # 매 실행마다 최근 7일 중 비어 있는(실패·대기) 날을 다시 채운다
WIKIPEDIA_REQUEST_GAP = 1.0  # 위키미디어 API 요청 간격(초) — 429 방지
WIKIPEDIA_PENDING_DAYS = 2   # 이보다 오래된 날짜의 404는 '집계 대기'가 아니라 일시 오류로 본다
WIKIPEDIA_REPAIR_PER_RUN = 6  # 7일보다 오래된 빈 날짜를 실행마다 몇 개까지 다시 채울지


def warn(msg: str) -> None:
    prefix = "::warning::" if os.environ.get("GITHUB_ACTIONS") else "[경고] "
    print(prefix + msg, file=sys.stderr)


def log(msg: str) -> None:
    print(msg, file=sys.stderr)


class Context:
    def __init__(self, cfg: dict, store: Store, now: datetime, args: argparse.Namespace):
        self.cfg = cfg
        self.store = store
        self.now = now
        self.now_iso = iso_z(now)
        self.args = args
        self.top_n = int(cfg.get("topN", 50))
        self.combined_top_n = int(cfg.get("combinedTopN", 100))
        self.sources = self._enabled_sources()
        self.source_ids = [sid for sid, _ in self.sources]
        self.weights = {sid: float(sc.get("weight", 0)) for sid, sc in self.sources}
        self.total_weight = sum(w for w in self.weights.values() if w > 0)

    def _enabled_sources(self) -> list[tuple[str, dict]]:
        out = []
        only = set(self.args.sources.split(",")) if self.args.sources else None
        for sid, sc in self.cfg["sources"].items():
            if sid not in SOURCE_MODULES or not sc.get("enabled", True):
                continue
            env = sc.get("requiresEnv")
            if env and not os.environ.get(env):
                log(f"- {sid}: {env} 미설정 → 건너뜀")
                continue
            out.append((sid, sc))
        if only:
            # --sources 는 '이번 실행에서 조회할 출처'만 제한한다(집계 대상은 그대로).
            self.fetch_only = only
        else:
            self.fetch_only = None
        return out

    def should_fetch(self, sid: str) -> bool:
        return not self.args.no_fetch and sid in self.source_ids and (self.fetch_only is None or sid in self.fetch_only)


def new_daily(region: str, key: str) -> dict:
    return {"schemaVersion": SCHEMA_VERSION, "region": region, "period": "daily", "key": key, "sources": []}


def ensure_blocks(doc: dict, source_ids: list[str]) -> dict:
    """활성 출처 블록을 설정 순서대로 맞춘다. 비활성화된 출처의 과거 블록은 뒤에 보존."""
    existing = {b["id"]: b for b in doc.get("sources", [])}
    ordered = [existing.pop(sid, None) or empty_block(sid) for sid in source_ids]
    doc["sources"] = ordered + list(existing.values())
    return doc


def block_of(doc: dict, sid: str) -> dict:
    return next(b for b in doc["sources"] if b["id"] == sid)


def _mark_failure(block: dict, sid: str, region: str, err: Exception) -> None:
    msg = f"수집 실패: {err}"
    block["message"] = msg
    if not block.get("items"):
        block["status"] = "error"
    warn(f"{region}/{sid}: {msg}")


def collect_region(ctx: Context, region: dict) -> date:
    code = region["code"]
    tz = ZoneInfo(region["timezone"])
    today = ctx.now.astimezone(tz).date()
    store = ctx.store

    # 1) 실시간성 출처: 오늘(지역 시간대) 파일에 누적
    if ctx.should_fetch("google_trends") or ctx.should_fetch("youtube"):
        doc = ensure_blocks(store.load(code, "daily", today.isoformat()) or new_daily(code, today.isoformat()),
                            ctx.source_ids)
        if ctx.should_fetch("google_trends"):
            block = block_of(doc, "google_trends")
            try:
                entries = google_trends.fetch(region["googleTrendsGeo"])
                google_trends.merge_poll(block, entries, ctx.now_iso, region["googleTrendsGeo"])
                log(f"- {code}/google_trends: {len(entries)}건 조회, 오늘 누적 {len(block['items'])}건")
            except (FetchError, ET.ParseError) as e:
                _mark_failure(block, "google_trends", code, e)
        if "wikipedia" in ctx.source_ids:
            wb = block_of(doc, "wikipedia")
            if wb.get("status") == "missing":
                wb.update({"status": "pending", "message": "UTC 기준 하루가 끝난 뒤 집계돼요"})
        if ctx.should_fetch("youtube"):
            block = block_of(doc, "youtube")
            try:
                entries = youtube.fetch(region["youtubeRegion"], os.environ["YOUTUBE_API_KEY"])
                youtube.merge_poll(block, entries, ctx.now_iso)
                log(f"- {code}/youtube: {len(entries)}건 조회, 오늘 누적 {len(block['items'])}건")
            except (FetchError, KeyError, ValueError) as e:
                _mark_failure(block, "youtube", code, e)
        store.put(doc)

    # 2) 위키백과: UTC 기준 확정된 과거 날짜를 채운다
    if ctx.should_fetch("wikipedia"):
        utc_today = ctx.now.date()
        span = max(WIKIPEDIA_LOOKBACK_DAYS, ctx.args.backfill_days)
        dates = [utc_today - timedelta(days=i) for i in range(span, 0, -1)]
        dates = wikipedia_repair_dates(ctx, code, utc_today, set(dates)) + dates
        for d in dates:
            key = d.isoformat()
            doc = ensure_blocks(store.load(code, "daily", key) or new_daily(code, key), ctx.source_ids)
            block = block_of(doc, "wikipedia")
            if block.get("status") == "ok" and not ctx.args.refresh_wikipedia:
                continue
            try:
                new_block = wikipedia.build_block(region["wikipediaProject"], d, ctx.now_iso)
                if new_block["status"] == "pending" and (utc_today - d).days > WIKIPEDIA_PENDING_DAYS:
                    # 오래된 날짜인데 404 → 위키미디어 일시 오류. 오류로 표시하고 다음 실행 때 다시 채운다.
                    raise FetchError("위키미디어 응답 없음(404) — 다음 실행 때 다시 시도")
                doc["sources"][doc["sources"].index(block)] = new_block
                log(f"- {code}/wikipedia {key}: {new_block['status']} 후보 {len(new_block.get('candidates', []))}건")
            except (FetchError, ValueError) as e:
                _mark_failure(block, "wikipedia", code, e)
            store.put(doc)
            time.sleep(WIKIPEDIA_REQUEST_GAP)
    return today


def wikipedia_repair_dates(ctx: Context, code: str, utc_today: date, skip: set[date]) -> list[date]:
    """최근 7일 범위 밖에서 위키백과가 비어 있는(오류·대기) 날짜를 오래된 순으로 몇 개 고른다."""
    oldest = (utc_today - timedelta(days=int(ctx.cfg.get("recomputeDays", 45)))).isoformat()
    out = []
    for key in sorted(ctx.store.keys(code, "daily")):
        d = date.fromisoformat(key)
        if key < oldest or d in skip or d >= utc_today:
            continue
        doc = ctx.store.load(code, "daily", key)
        wb = next((b for b in doc["sources"] if b["id"] == "wikipedia"), None)
        if wb is not None and wb.get("status") in ("error", "pending"):
            out.append(d)
        if len(out) >= WIKIPEDIA_REPAIR_PER_RUN:
            break
    return out


def wikipedia_history(store: Store, code: str, key: str) -> list[dict]:
    """상시 인기 문서 판정용 이력: 직전 EVERGREEN_WINDOW일. 이력이 부족한 초기 구간(백필 시작부)은 이후 날짜로 보충."""

    def block_at(d: date) -> dict | None:
        doc = store.load(code, "daily", d.isoformat())
        b = next((b for b in doc["sources"] if b["id"] == "wikipedia"), None) if doc else None
        return b if b and b.get("status") == "ok" and "candidates" in b else None

    day = date.fromisoformat(key)
    window = wikipedia.EVERGREEN_WINDOW
    history = [b for i in range(1, window + 1) if (b := block_at(day - timedelta(days=i)))]
    if len(history) < wikipedia.EVERGREEN_MIN_HISTORY:
        history += [b for i in range(1, window + 1) if (b := block_at(day + timedelta(days=i)))]
    return history[:window]


def recompute_region(ctx: Context, region: dict, today: date) -> None:
    code = region["code"]
    store = ctx.store
    today_iso = today.isoformat()
    start = date.min if ctx.args.full_recompute else today - timedelta(days=int(ctx.cfg.get("recomputeDays", 45)))
    daily_keys = sorted(k for k in store.keys(code, "daily") if k >= start.isoformat())

    for k in daily_keys:
        doc = ensure_blocks(store.load(code, "daily", k), ctx.source_ids)
        prev = store.load(code, "daily", prev_key("daily", k))
        if "wikipedia" in ctx.source_ids:
            wikipedia.apply_evergreen(block_of(doc, "wikipedia"), wikipedia_history(store, code, k), ctx.top_n)
        finalize_daily(doc, prev, ctx.weights, ctx.total_weight, ctx.combined_top_n, today_iso, ctx.now_iso)
        store.save(doc)

    def dailies_between(s: date, e: date) -> list[dict]:
        out, d = [], s
        while d <= e:
            doc = store.load(code, "daily", d.isoformat())
            if doc is not None:
                out.append(doc)
            d += timedelta(days=1)
        return out

    for period, key_fn, range_fn in (("weekly", week_key, week_range), ("monthly", month_key, month_range)):
        for pk in sorted({key_fn(date.fromisoformat(k)) for k in daily_keys}):
            s, e = range_fn(pk)
            dailies = dailies_between(s, e)
            if not dailies:
                continue
            prev = store.load(code, period, prev_key(period, pk))
            doc = aggregate_period(code, period, pk, s.isoformat(), e.isoformat(), dailies, ctx.source_ids,
                                   prev, ctx.top_n, ctx.combined_top_n, today_iso, ctx.now_iso,
                                   ctx.weights, ctx.total_weight)
            if doc is not None:
                store.save(doc)


def build_index(ctx: Context) -> dict:
    regions = []
    for r in ctx.cfg["regions"]:
        entry = {"code": r["code"], "name": r["name"], "timezone": r["timezone"]}
        for period in ("daily", "weekly", "monthly"):
            entry[period] = ctx.store.keys(r["code"], period)
        regions.append(entry)
    sources = []
    for sid, sc in ctx.sources:
        meta = dict(SOURCE_MODULES[sid].META)
        w = float(sc.get("weight", 0))
        meta.update({"weight": w, "inCombined": w > 0})
        sources.append(meta)
    return {"schemaVersion": SCHEMA_VERSION, "generatedAt": ctx.now_iso, "regions": regions, "sources": sources}


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    p = argparse.ArgumentParser(prog="trendcollector", description="TrendBoard 키워드 트렌드 수집기")
    p.add_argument("--out", required=True, help="데이터 디렉터리 (trend-data 브랜치 체크아웃 경로)")
    p.add_argument("--config", default=str(DEFAULT_CONFIG))
    p.add_argument("--backfill-days", type=int, default=0, help="위키백과 과거 N일 채우기")
    p.add_argument("--refresh-wikipedia", action="store_true", help="이미 받은 위키백과 데이터도 다시 받기")
    p.add_argument("--sources", default="", help="이번 실행에서 조회할 출처 (쉼표 구분, 기본: 전체)")
    p.add_argument("--no-fetch", action="store_true", help="조회 없이 집계·색인만 다시 계산")
    p.add_argument("--full-recompute", action="store_true", help="전체 기간 다시 집계")
    p.add_argument("--now", default="", help="테스트용 현재 시각 (YYYY-MM-DDTHH:MM:SSZ)")
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    cfg = json.loads(Path(args.config).read_text("utf-8"))
    now = parse_iso_z(args.now) if args.now else utc_now()
    ctx = Context(cfg, Store(args.out), now, args)
    log(f"TrendBoard 수집 시작 {ctx.now_iso} → {args.out} (출처: {', '.join(ctx.source_ids)})")
    for region in cfg["regions"]:
        today = collect_region(ctx, region)
        recompute_region(ctx, region, today)
    ctx.store.write_index(build_index(ctx))
    log(f"완료: {len(ctx.store.written)}개 파일 갱신")
    return 0

"""위키백과 — 위키미디어 재단 공식 Pageviews REST API의 일간 최다 조회 문서.

UTC 하루치 집계가 다음 날 새벽(UTC)에 확정되므로, 어제·그제 데이터를 채운다.
과거 데이터도 조회 가능해서 최초 실행 시 백필에 쓴다.
"""

from __future__ import annotations

import json
from datetime import date
from urllib.parse import quote

from ..util import FetchError, http_get, normalize_keyword, split_disambiguation

API = "https://wikimedia.org/api/rest_v1/metrics/pageviews/top/{project}/{access}/{y}/{m:02d}/{d:02d}"

# 문서가 아닌 이름공간 (각 언어 + 영어 정식 이름)
EXCLUDED_PREFIXES = (
    "special:", "wikipedia:", "file:", "portal:", "help:", "template:", "category:", "user:",
    "talk:", "draft:", "module:", "mediawiki:", "user talk:", "wikipedia talk:",
    "특수:", "위키백과:", "파일:", "포털:", "도움말:", "틀:", "분류:", "사용자:", "토론:",
    "초안:", "모듈:", "미디어위키:", "사용자토론:", "위키백과토론:", "행사:", "위키프로젝트:",
)
EXCLUDED_TITLES = {"main page", "-", "undefined", "null", "index.html"}

# 봇 트래픽 의심 기준: 데스크톱 비율이 너무 높거나(크롤러) 너무 낮은(앱 봇) 문서
BOT_DESKTOP_SHARE_MAX = 0.9
BOT_DESKTOP_SHARE_MIN = 0.04

# 상시 인기 문서(evergreen) 제외 기준
# 창이 짧으면 1~2주 이어진 화제(예: 9일 연속 상위권)까지 상시 문서로 잘리므로 4주 창에 70%로 둔다.
CANDIDATES = 100
EVERGREEN_WINDOW = 28
EVERGREEN_MIN_HISTORY = 14
EVERGREEN_RATIO = 0.7

META = {
    "id": "wikipedia",
    "name": "위키백과 많이 본 문서",
    "shortName": "위키백과",
    "symbol": "book.closed",
    "homepage": "https://wikimedia.org/api/rest_v1/#/Pageviews%20data",
    "description": "위키미디어 재단이 공식 제공하는 Pageviews API의 일간 최다 조회 문서입니다. "
    "사람들이 실제로 찾아 읽은 주제를 보여줍니다.",
    "method": "UTC 기준 하루가 끝난 뒤 확정된 집계를 사용합니다. 대문·특수 문서를 빼고, "
    "데스크톱 접속 비율이 비정상적인(봇 의심) 문서는 걸러냅니다. 또 최근 28일 중 70% 이상 "
    "상위권에 있던 상시 인기 문서(방송사·포털성 문서 등)는 '화제'가 아니므로 제외합니다.",
    "metricName": "페이지뷰",
}


def _fetch_top(project: str, access: str, d: date) -> list[dict] | None:
    url = API.format(project=project, access=access, y=d.year, m=d.month, d=d.day)
    try:
        payload = json.loads(http_get(url, headers={"Accept": "application/json"}))
    except FetchError as e:
        if e.status == 404:  # 아직 집계 전
            return None
        raise
    items = payload.get("items") or []
    return items[0].get("articles", []) if items else []


def _is_excluded(title: str) -> bool:
    t = title.replace("_", " ").strip().lower()
    return t in EXCLUDED_TITLES or t.startswith(EXCLUDED_PREFIXES)


def article_url(project: str, title: str) -> str:
    host = project + ".org"  # ko.wikipedia → ko.wikipedia.org
    return f"https://{host}/wiki/{quote(title, safe='_()-,.!:')}"


def format_metric(value: int | None, aggregated: bool = False) -> str | None:
    if not value:
        return None
    return f"조회 {'누적 ' if aggregated else ''}{value:,}회"


def filter_articles(articles: list[dict], desktop: list[dict] | None) -> list[dict]:
    desk = {a["article"]: a["views"] for a in (desktop or [])}
    desk_min = min(desk.values()) if desk else None
    kept = []
    for a in articles:
        title, views = a["article"], a["views"]
        if _is_excluded(title):
            continue
        if desk and views > 0:
            dv = desk.get(title)
            if dv is not None:
                share = dv / views
                if share >= BOT_DESKTOP_SHARE_MAX or share < BOT_DESKTOP_SHARE_MIN:
                    continue
            elif desk_min is not None and desk_min < views * BOT_DESKTOP_SHARE_MIN:
                # 데스크톱 순위권 밖 = 데스크톱 비율이 기준 미만으로 확정
                continue
        kept.append(a)
    return kept


def build_block(project: str, d: date, now_iso: str) -> dict:
    """하루치 후보 목록(candidates)을 만든다. 최종 순위(items)는 apply_evergreen에서 정한다."""
    articles = _fetch_top(project, "all-access", d)
    if articles is None:
        return {"id": META["id"], "status": "pending", "message": "UTC 기준 하루가 끝난 뒤 집계돼요",
                "updatedAt": now_iso, "items": []}
    try:
        desktop = _fetch_top(project, "desktop", d)
    except FetchError:
        desktop = None  # 봇 필터만 건너뛴다

    candidates = []
    for a in filter_articles(articles, desktop)[:CANDIDATES]:
        display = a["article"].replace("_", " ")
        base, sub = split_disambiguation(display)
        candidates.append(
            {
                "key": normalize_keyword(display) + (f"~{normalize_keyword(sub)}" if sub else ""),
                "match": normalize_keyword(base),
                "keyword": base,
                "subtitle": sub,
                "metric": a["views"],
                "url": article_url(project, a["article"]),
            }
        )
    return {"id": META["id"], "status": "ok", "message": None, "updatedAt": now_iso,
            "candidates": candidates, "items": []}


def apply_evergreen(block: dict, history: list[dict], top_n: int) -> dict:
    """상시 인기 문서를 빼고 상위 top_n을 순위화한다.

    최근 EVERGREEN_WINDOW일 중 EVERGREEN_RATIO 이상 후보 목록에 있던 문서(방송사·포털성 문서 등)는
    '오늘 화제'가 아니므로 제외한다. 이력이 EVERGREEN_MIN_HISTORY일 미만이면 제외하지 않는다.
    """
    from . import rerank

    if block.get("status") != "ok" or "candidates" not in block:
        return block
    past = [h for h in history if h.get("status") == "ok" and "candidates" in h][:EVERGREEN_WINDOW]
    evergreen: set[str] = set()
    if len(past) >= EVERGREEN_MIN_HISTORY:
        counts: dict[str, int] = {}
        for h in past:
            for c in h["candidates"]:
                counts[c["key"]] = counts.get(c["key"], 0) + 1
        evergreen = {k for k, n in counts.items() if n / len(past) >= EVERGREEN_RATIO}

    items, excluded = [], []
    for c in block["candidates"]:
        if _is_excluded(c["keyword"]):  # 제외 규칙이 나중에 늘어난 경우에도 반영
            continue
        if c["key"] in evergreen:
            excluded.append(c["keyword"])
            continue
        items.append(dict(c, metricText=format_metric(c["metric"])))
    block["items"] = rerank(items, sort_key=lambda x: (-x["metric"], x["key"]), top_n=top_n)
    block["excluded"] = excluded
    block["note"] = (f"최근 {len(past)}일 중 {int(EVERGREEN_RATIO * 100)}% 이상 상위권이던 상시 인기 문서 "
                     f"{len(excluded)}건 제외") if excluded else None
    return block

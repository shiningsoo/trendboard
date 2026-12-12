"""Google 트렌드 — 일간 인기 급상승 검색어 공식 RSS.

피드 1회 조회 시 최근 급상승 검색어 약 10개가 나온다. 1시간마다 조회해서
같은 날(지역 시간대 기준)에 본 검색어를 누적한다.
"""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from email.utils import parsedate_to_datetime
from urllib.parse import quote

from ..util import http_get, iso_z, normalize_keyword

FEED_URL = "https://trends.google.com/trending/rss?geo={geo}"
MAX_NEWS = 4

META = {
    "id": "google_trends",
    "name": "Google 트렌드",
    "shortName": "Google",
    "symbol": "magnifyingglass",
    "homepage": "https://trends.google.com/trending",
    "description": "Google 검색에서 평소보다 검색량이 크게 늘어난 '급상승 검색어'입니다. "
    "Google이 공식 제공하는 지역별 RSS 피드를 사용합니다.",
    "method": "1시간마다 RSS를 조회해 하루(지역 시간대 기준) 동안 등장한 검색어를 누적하고, "
    "검색량 근사치 → 등장 횟수 순으로 순위를 매깁니다.",
    "metricName": "검색량(근사치)",
}


def _local(tag: str) -> str:
    return tag.rsplit("}", 1)[-1]


def _child_text(el: ET.Element, name: str) -> str | None:
    for c in el:
        if _local(c.tag) == name:
            return (c.text or "").strip() or None
    return None


def parse_traffic(text: str | None) -> int:
    """'2,000+' / '20K+' / '1M+' / '2만+' → 정수."""
    if not text:
        return 0
    t = text.strip().replace(",", "").replace("+", "").upper()
    m = re.match(r"^([\d.]+)\s*([KM만]?)", t)
    if not m:
        return 0
    num = float(m.group(1))
    mult = {"K": 1_000, "M": 1_000_000, "만": 10_000}.get(m.group(2), 1)
    return int(num * mult)


def parse_feed(xml_bytes: bytes) -> list[dict]:
    root = ET.fromstring(xml_bytes)
    entries = []
    for item in root.iter("item"):
        title = _child_text(item, "title")
        if not title:
            continue
        news = []
        for c in item:
            if _local(c.tag) != "news_item":
                continue
            url = _child_text(c, "news_item_url")
            ntitle = _child_text(c, "news_item_title")
            if url and ntitle:
                news.append(
                    {
                        "title": ntitle,
                        "url": url,
                        "source": _child_text(c, "news_item_source"),
                        "image": _child_text(c, "news_item_picture"),
                    }
                )
        started = None
        pub = _child_text(item, "pubDate")
        if pub:
            try:
                started = iso_z(parsedate_to_datetime(pub))
            except (TypeError, ValueError):
                started = None
        entries.append(
            {
                "keyword": title,
                "traffic": parse_traffic(_child_text(item, "approx_traffic")),
                "image": _child_text(item, "picture"),
                "news": news[:MAX_NEWS],
                "startedAt": started,
            }
        )
    return entries


def fetch(geo: str) -> list[dict]:
    return parse_feed(http_get(FEED_URL.format(geo=geo), headers={"Accept": "application/rss+xml"}))


def explore_url(keyword: str, geo: str) -> str:
    return f"https://trends.google.com/trends/explore?date=now%207-d&geo={geo}&q={quote(keyword)}"


def format_metric(value: int | None, aggregated: bool = False) -> str | None:
    if not value:
        return None
    return f"검색 {'누적 ' if aggregated else ''}{value:,}+"


def merge_poll(block: dict, entries: list[dict], now_iso: str, geo: str) -> dict:
    """RSS 1회 조회 결과를 하루치 누적 블록에 병합한다."""
    from . import rerank

    by_key = {it["key"]: it for it in block.get("items", [])}
    for e in entries:
        key = normalize_keyword(e["keyword"])
        it = by_key.get(key)
        if it is None:
            it = {
                "key": key,
                "match": key,
                "keyword": e["keyword"],
                "metric": 0,
                "url": explore_url(e["keyword"], geo),
                "firstSeen": now_iso,
                "appearances": 0,
                "news": [],
            }
            by_key[key] = it
        it["metric"] = max(it.get("metric") or 0, e["traffic"])
        it["metricText"] = format_metric(it["metric"])
        it["lastSeen"] = now_iso
        it["appearances"] = it.get("appearances", 0) + 1
        if e.get("startedAt"):
            it.setdefault("startedAt", e["startedAt"])
        if e.get("image"):
            it["image"] = e["image"]
        # 최신 뉴스를 앞에, URL 기준 중복 제거
        seen, merged = set(), []
        for n in e["news"] + it.get("news", []):
            if n["url"] not in seen:
                seen.add(n["url"])
                merged.append(n)
        it["news"] = merged[:MAX_NEWS]

    items = rerank(
        list(by_key.values()),
        sort_key=lambda x: (-(x.get("metric") or 0), -x.get("appearances", 0), x.get("firstSeen", ""), x["key"]),
    )
    block.update(
        {
            "status": "ok" if items else block.get("status", "missing"),
            "message": None,
            "updatedAt": now_iso,
            "polls": block.get("polls", 0) + 1,
            "items": items,
        }
    )
    return block

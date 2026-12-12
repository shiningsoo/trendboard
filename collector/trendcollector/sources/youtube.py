"""YouTube — YouTube Data API v3 인기 동영상 차트(chart=mostPopular).

API 키(YOUTUBE_API_KEY)가 있을 때만 수집한다. 동영상 제목은 '키워드'가 아니므로
종합 순위에는 넣지 않고(weight 0) 별도 섹션으로만 보여준다.
"""

from __future__ import annotations

import json
from urllib.parse import urlencode

from ..util import http_get

API = "https://www.googleapis.com/youtube/v3/videos"

META = {
    "id": "youtube",
    "name": "YouTube 인기 동영상",
    "shortName": "YouTube",
    "symbol": "play.rectangle.fill",
    "homepage": "https://developers.google.com/youtube/v3/docs/videos/list",
    "description": "YouTube Data API v3가 제공하는 지역별 인기 동영상 차트입니다.",
    "method": "1시간마다 차트를 조회해 하루 동안 차트에 오른 동영상을 누적합니다. "
    "동영상 제목은 키워드가 아니므로 종합 순위에는 반영하지 않습니다.",
    "metricName": "조회수",
}


def fetch(region: str, api_key: str) -> list[dict]:
    query = urlencode(
        {"part": "snippet,statistics", "chart": "mostPopular", "regionCode": region,
         "maxResults": 50, "key": api_key}
    )
    payload = json.loads(http_get(f"{API}?{query}", headers={"Accept": "application/json"}))
    entries = []
    for pos, v in enumerate(payload.get("items", []), start=1):
        sn, st = v.get("snippet", {}), v.get("statistics", {})
        thumbs = sn.get("thumbnails", {})
        thumb = (thumbs.get("medium") or thumbs.get("high") or thumbs.get("default") or {}).get("url")
        entries.append(
            {
                "id": v["id"],
                "title": sn.get("title", ""),
                "channel": sn.get("channelTitle"),
                "views": int(st.get("viewCount", 0) or 0),
                "image": thumb,
                "position": pos,
            }
        )
    return entries


def format_metric(value: int | None, aggregated: bool = False) -> str | None:
    if not value:
        return None
    return f"조회수 {value:,}회"


def merge_poll(block: dict, entries: list[dict], now_iso: str) -> dict:
    from . import rerank

    by_key = {it["key"]: it for it in block.get("items", [])}
    for e in entries:
        key = f"yt_{e['id']}"
        it = by_key.setdefault(
            key,
            {"key": key, "match": None, "url": f"https://www.youtube.com/watch?v={e['id']}",
             "firstSeen": now_iso, "appearances": 0, "bestPosition": e["position"]},
        )
        it.update(
            {
                "keyword": e["title"],
                "subtitle": e["channel"],
                "image": e["image"],
                "metric": max(it.get("metric") or 0, e["views"]),
                "lastSeen": now_iso,
                "appearances": it.get("appearances", 0) + 1,
                "bestPosition": min(it.get("bestPosition", e["position"]), e["position"]),
            }
        )
        it["metricText"] = format_metric(it["metric"])
    items = rerank(list(by_key.values()), sort_key=lambda x: (x["bestPosition"], -(x.get("metric") or 0)))
    block.update({"status": "ok" if items else block.get("status", "missing"), "message": None,
                  "updatedAt": now_iso, "polls": block.get("polls", 0) + 1, "items": items})
    return block

"""공통 유틸리티: 키워드 정규화, 시간 포맷, HTTP."""

from __future__ import annotations

import gzip
import os
import re
import time
import unicodedata
import urllib.error
import urllib.request
from datetime import date, datetime, timedelta, timezone

_PAREN_SUFFIX = re.compile(r"\s*[(（][^()（）]*[)）]\s*$")


def split_disambiguation(title: str) -> tuple[str, str | None]:
    """'박진영 (1994년)' -> ('박진영', '1994년')."""
    m = _PAREN_SUFFIX.search(title)
    if not m or m.start() == 0:
        return title.strip(), None
    base = title[: m.start()].strip()
    inner = m.group(0).strip()[1:-1].strip()
    return base, inner or None


def normalize_keyword(text: str) -> str:
    """출처 간 키워드 매칭용 정규화 키.

    NFKC 정규화 → 소문자 → 끝의 괄호 설명 제거 → 공백·구두점 제거.
    한글/한자/가나/라틴 문자와 숫자만 남긴다.
    """
    t = unicodedata.normalize("NFKC", text or "").replace("_", " ").strip().lower()
    base, _ = split_disambiguation(t)
    key = "".join(ch for ch in base if ch.isalnum())
    return key or t.strip()


def utc_now() -> datetime:
    return datetime.now(timezone.utc).replace(microsecond=0)


def iso_z(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).replace(microsecond=0).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_iso_z(s: str) -> datetime:
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)


def week_key(d: date) -> str:
    y, w, _ = d.isocalendar()
    return f"{y}-W{w:02d}"


def week_range(key: str) -> tuple[date, date]:
    y, w = key.split("-W")
    start = date.fromisocalendar(int(y), int(w), 1)
    return start, start + timedelta(days=6)


def month_key(d: date) -> str:
    return f"{d.year}-{d.month:02d}"


def month_range(key: str) -> tuple[date, date]:
    y, m = (int(x) for x in key.split("-"))
    start = date(y, m, 1)
    nxt = date(y + (m == 12), m % 12 + 1, 1)
    return start, nxt - timedelta(days=1)


def prev_key(period: str, key: str) -> str:
    if period == "daily":
        return (date.fromisoformat(key) - timedelta(days=1)).isoformat()
    if period == "weekly":
        start, _ = week_range(key)
        return week_key(start - timedelta(days=7))
    start, _ = month_range(key)
    return month_key(start - timedelta(days=1))


def rank_score(rank: int, total: int) -> float:
    """순위 기반 0~100 점수. 1위=100, 꼴찌=100/N."""
    if total <= 0:
        return 0.0
    return round(100.0 * (total - rank + 1) / total, 2)


def user_agent() -> str:
    contact = os.environ.get("COLLECTOR_CONTACT_URL", "").strip()
    suffix = f" (+{contact})" if contact else ""
    return f"TrendBoardCollector/1.0{suffix}"


class FetchError(Exception):
    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


def http_get(url: str, *, headers: dict | None = None, timeout: int = 20, retries: int = 4) -> bytes:
    """GET 요청. 429/5xx/네트워크 오류는 재시도한다(429는 Retry-After 준수).

    오류 메시지에 URL을 넣지 않는다(쿼리스트링의 API 키 노출 방지).
    """
    hdrs = {"User-Agent": user_agent(), "Accept-Encoding": "gzip"}
    hdrs.update(headers or {})
    last: Exception | None = None
    for attempt in range(retries + 1):
        wait = 2 ** attempt * 2
        try:
            req = urllib.request.Request(url, headers=hdrs)
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                body = resp.read()
                if resp.headers.get("Content-Encoding", "").lower() == "gzip":
                    body = gzip.decompress(body)
                return body
        except urllib.error.HTTPError as e:
            last = FetchError(f"HTTP {e.code}", e.code)
            if e.code not in (429, 500, 502, 503, 504):
                raise last from None
            retry_after = e.headers.get("Retry-After", "") if e.headers else ""
            if retry_after.isdigit():
                wait = min(int(retry_after), 60)
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            last = FetchError(f"네트워크 오류: {type(e).__name__}")
        if attempt < retries:
            time.sleep(wait)
    assert last is not None
    raise last

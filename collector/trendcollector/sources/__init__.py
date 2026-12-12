"""데이터 출처 모듈 모음. 각 모듈은 META(출처 설명)와 수집 함수를 제공한다."""

from . import google_trends, wikipedia, youtube

ALL = {
    google_trends.META["id"]: google_trends,
    wikipedia.META["id"]: wikipedia,
    youtube.META["id"]: youtube,
}

# 종합 순위에서 표시용 키워드를 고를 때의 우선순위 (검색어 원형이 가장 자연스럽다)
DISPLAY_PRIORITY = ["google_trends", "wikipedia", "youtube"]


def empty_block(source_id: str, status: str = "missing", message: str | None = None) -> dict:
    return {"id": source_id, "status": status, "message": message, "updatedAt": None, "items": []}


def rerank(items: list[dict], sort_key, top_n: int | None = None) -> list[dict]:
    """정렬 → (선택) 상위 N개 자르기 → rank/score 재부여."""
    from ..util import rank_score

    ordered = sorted(items, key=sort_key)
    if top_n:
        ordered = ordered[:top_n]
    total = len(ordered)
    for i, it in enumerate(ordered, start=1):
        it["rank"] = i
        it["score"] = rank_score(i, total)
    return ordered

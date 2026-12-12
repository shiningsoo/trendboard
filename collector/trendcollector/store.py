"""데이터 디렉터리(= trend-data 브랜치 체크아웃) 읽기/쓰기.

레이아웃
  index.json
  {REGION}/daily/YYYY-MM-DD.json
  {REGION}/weekly/YYYY-Www.json
  {REGION}/monthly/YYYY-MM.json
"""

from __future__ import annotations

import json
from pathlib import Path

PERIODS = ("daily", "weekly", "monthly")
VOLATILE_KEYS = ("generatedAt",)


def _dump(doc: dict) -> str:
    return json.dumps(doc, ensure_ascii=False, indent=1) + "\n"


def _strip(doc: dict) -> dict:
    return {k: v for k, v in doc.items() if k not in VOLATILE_KEYS}


class Store:
    def __init__(self, root: str | Path):
        self.root = Path(root)
        self._cache: dict[Path, dict | None] = {}
        self.written: list[Path] = []

    def path(self, region: str, period: str, key: str) -> Path:
        return self.root / region / period / f"{key}.json"

    def load(self, region: str, period: str, key: str) -> dict | None:
        p = self.path(region, period, key)
        if p not in self._cache:
            self._cache[p] = json.loads(p.read_text("utf-8")) if p.exists() else None
        return self._cache[p]

    def put(self, doc: dict) -> None:
        self._cache[self.path(doc["region"], doc["period"], doc["key"])] = doc

    def save(self, doc: dict) -> bool:
        """내용이 바뀐 경우에만 쓴다(generatedAt만 바뀐 경우는 무시). 쓰면 True."""
        p = self.path(doc["region"], doc["period"], doc["key"])
        self._cache[p] = doc
        if p.exists():
            try:
                if _strip(json.loads(p.read_text("utf-8"))) == _strip(doc):
                    return False
            except json.JSONDecodeError:
                pass
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(_dump(doc), "utf-8")
        self.written.append(p)
        return True

    def keys(self, region: str, period: str) -> list[str]:
        d = self.root / region / period
        on_disk = {p.stem for p in d.glob("*.json")} if d.exists() else set()
        cached = {p.stem for p, doc in self._cache.items()
                  if doc is not None and p.parent == d}
        return sorted(on_disk | cached, reverse=True)

    def write_index(self, index: dict) -> None:
        p = self.root / "index.json"
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(_dump(index), "utf-8")
        self.written.append(p)

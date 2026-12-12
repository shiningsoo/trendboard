import tempfile
import unittest
from pathlib import Path

from trendcollector.aggregate import aggregate_period, build_combined, finalize_daily
from trendcollector.sources import google_trends, wikipedia
from trendcollector.store import Store
from trendcollector.util import (month_range, normalize_keyword, prev_key, rank_score,
                                 split_disambiguation, week_key, week_range)

FIXTURES = Path(__file__).parent / "fixtures"


class UtilTest(unittest.TestCase):
    def test_normalize(self):
        self.assertEqual(normalize_keyword("삼성 전자"), "삼성전자")
        self.assertEqual(normalize_keyword("박진영_(1994년)"), "박진영")
        self.assertEqual(normalize_keyword("Avengers: Doomsday"), "avengersdoomsday")
        self.assertEqual(normalize_keyword("ＡＢＣ"), "abc")
        self.assertEqual(normalize_keyword("(2026)"), "2026")

    def test_split_disambiguation(self):
        self.assertEqual(split_disambiguation("한준호 (정치인)"), ("한준호", "정치인"))
        self.assertEqual(split_disambiguation("Ramayana (2026 film)"), ("Ramayana", "2026 film"))
        self.assertEqual(split_disambiguation("그냥 제목"), ("그냥 제목", None))

    def test_periods(self):
        from datetime import date
        self.assertEqual(week_key(date(2026, 12, 12)), "2026-W50")
        self.assertEqual(week_range("2026-W50"), (date(2026, 12, 7), date(2026, 12, 13)))
        self.assertEqual(month_range("2026-12"), (date(2026, 12, 1), date(2026, 12, 31)))
        self.assertEqual(month_range("2026-02"), (date(2026, 2, 1), date(2026, 2, 28)))
        self.assertEqual(prev_key("daily", "2026-01-01"), "2025-12-31")
        self.assertEqual(prev_key("weekly", "2026-W01"), "2025-W52")
        self.assertEqual(prev_key("monthly", "2026-01"), "2025-12")

    def test_rank_score(self):
        self.assertEqual(rank_score(1, 10), 100.0)
        self.assertEqual(rank_score(10, 10), 10.0)


class GoogleTrendsTest(unittest.TestCase):
    def test_parse_and_merge(self):
        entries = google_trends.parse_feed((FIXTURES / "google_trends_sample.xml").read_bytes())
        self.assertEqual([e["traffic"] for e in entries], [2000, 20000, 100])
        self.assertEqual(len(entries[0]["news"]), 2)
        self.assertEqual(entries[0]["startedAt"], "2026-12-12T00:00:00Z")

        block = {"id": "google_trends", "status": "missing", "items": []}
        google_trends.merge_poll(block, entries, "2026-12-12T01:00:00Z", "KR")
        google_trends.merge_poll(block, entries[:1], "2026-12-12T02:00:00Z", "KR")
        self.assertEqual(block["status"], "ok")
        self.assertEqual(block["polls"], 2)
        top = block["items"][0]
        self.assertEqual(top["keyword"], "Second Topic")
        self.assertEqual(top["score"], 100.0)
        kw = next(i for i in block["items"] if i["keyword"] == "테스트 키워드")
        self.assertEqual(kw["appearances"], 2)
        self.assertEqual(kw["firstSeen"], "2026-12-12T01:00:00Z")
        self.assertEqual(kw["lastSeen"], "2026-12-12T02:00:00Z")
        self.assertEqual(len(kw["news"]), 2)  # 중복 제거


class WikipediaTest(unittest.TestCase):
    def test_filter(self):
        arts = [
            {"article": "위키백과:대문", "views": 50000},
            {"article": "특수:검색", "views": 9000},
            {"article": "Main_Page", "views": 9000},
            {"article": "정상_문서", "views": 8000},
            {"article": "크롤러_문서", "views": 7000},
            {"article": "앱봇_문서", "views": 6000},
            {"article": "데스크톱_순위밖", "views": 5000},
        ]
        desktop = [
            {"article": "정상_문서", "views": 2000},
            {"article": "크롤러_문서", "views": 6900},
            {"article": "앱봇_문서", "views": 10},
            {"article": "꼴찌", "views": 100},
        ]
        kept = [a["article"] for a in wikipedia.filter_articles(arts, desktop)]
        self.assertEqual(kept, ["정상_문서"])

    def test_evergreen(self):
        def cand(*names):
            return {"status": "ok", "candidates": [
                {"key": n, "match": n, "keyword": n, "subtitle": None, "metric": 1000 - i, "url": ""}
                for i, n in enumerate(names)]}
        window = wikipedia.EVERGREEN_WINDOW
        today = cand("방송사", "화제", "포털")
        history = [cand("방송사", "포털", f"어제{i}") for i in range(window)]
        history[0]["candidates"] = history[0]["candidates"][:1]  # 포털: 27/28 → 제외
        wikipedia.apply_evergreen(today, history, 50)
        self.assertEqual([i["keyword"] for i in today["items"]], ["화제"])
        self.assertEqual(today["items"][0]["rank"], 1)
        self.assertEqual(sorted(today["excluded"]), ["방송사", "포털"])

        # 열흘째 이어진 화제는 상시 문서가 아니다 (14일·60% 기준에서는 잘리던 경우)
        burst = cand("방송사", "장기 화제")
        history = [cand("방송사", *(["장기 화제"] if i < 10 else [])) for i in range(window)]
        wikipedia.apply_evergreen(burst, history, 50)
        self.assertEqual([i["keyword"] for i in burst["items"]], ["장기 화제"])

        early = cand("방송사", "화제")
        wikipedia.apply_evergreen(early, history[:wikipedia.EVERGREEN_MIN_HISTORY - 1], 50)  # 이력 부족 → 제외 안 함
        self.assertEqual(len(early["items"]), 2)

    def test_article_url(self):
        self.assertEqual(wikipedia.article_url("ko.wikipedia", "한준호_(정치인)"),
                         "https://ko.wikipedia.org/wiki/%ED%95%9C%EC%A4%80%ED%98%B8_(%EC%A0%95%EC%B9%98%EC%9D%B8)")


def _block(sid, names):
    n = len(names)
    return {"id": sid, "status": "ok", "items": [
        {"key": normalize_keyword(x), "match": normalize_keyword(x), "keyword": x, "rank": i,
         "score": rank_score(i, n), "metric": 100 * (n - i + 1)}
        for i, x in enumerate(names, start=1)]}


class AggregateTest(unittest.TestCase):
    weights = {"google_trends": 1.0, "wikipedia": 1.0}

    def test_combined_rewards_multi_source(self):
        blocks = [_block("google_trends", ["A", "B", "C", "D"]), _block("wikipedia", ["X", "B", "Y", "Z"])]
        combined = build_combined(blocks, self.weights, 2.0, 10)
        self.assertEqual(combined[0]["keyword"], "B")
        self.assertEqual(combined[0]["score"], 75.0)  # (75 + 75) / 2
        self.assertEqual(len(combined[0]["sources"]), 2)
        self.assertEqual(combined[1]["score"], 50.0)  # A 또는 X: 100 / 2

    def test_period_and_previous(self):
        d1 = {"region": "KR", "period": "daily", "key": "2026-12-07",
              "sources": [_block("google_trends", ["A", "B"]), _block("wikipedia", ["A"])]}
        d2 = {"region": "KR", "period": "daily", "key": "2026-12-08",
              "sources": [_block("google_trends", ["B", "A"]), _block("wikipedia", ["B"])]}
        finalize_daily(d1, None, self.weights, 2.0, 100, "2026-12-12", "now")
        finalize_daily(d2, d1, self.weights, 2.0, 100, "2026-12-12", "now")
        self.assertFalse(d1["hasPrevious"])
        self.assertTrue(d2["hasPrevious"])
        b = next(c for c in d2["combined"] if c["keyword"] == "B")
        self.assertEqual((b["rank"], b["prevRank"]), (1, 2))

        empty = {"region": "KR", "period": "daily", "key": "2026-12-09",
                 "sources": [{"id": "google_trends", "status": "missing", "items": []}], "combined": []}
        week = aggregate_period("KR", "weekly", "2026-W50", "2026-12-07", "2026-12-13", [d2, empty, d1],
                                ["google_trends", "wikipedia"], None, 50, 100, "2026-12-12", "now")
        self.assertTrue(week["isPartial"])
        self.assertEqual(week["days"], ["2026-12-07", "2026-12-08"])
        a = next(c for c in week["combined"] if c["keyword"] == "A")
        self.assertEqual(a["series"], [100.0, 25.0])
        self.assertEqual(a["score"], 62.5)
        self.assertAlmostEqual(sum(h["contribution"] for h in a["sources"]), a["score"], places=1)
        gt = next(s for s in week["sources"] if s["id"] == "google_trends")
        self.assertEqual(gt["items"][0]["score"], 75.0)
        self.assertEqual(gt["items"][0]["metricText"], "검색 누적 300+")

        # 오늘: Google만 수집, 위키백과는 집계 대기 → 위키백과 평균은 수집된 2일로 나눈다
        d3 = {"region": "KR", "period": "daily", "key": "2026-12-12",
              "sources": [_block("google_trends", ["C"]), {"id": "wikipedia", "status": "pending", "items": []}]}
        finalize_daily(d3, d2, self.weights, 2.0, 100, "2026-12-12", "now")
        week = aggregate_period("KR", "weekly", "2026-W50", "2026-12-07", "2026-12-13", [d1, d2, d3],
                                ["google_trends", "wikipedia"], None, 50, 100, "2026-12-12", "now",
                                self.weights, 2.0)
        self.assertEqual(week["partialDays"], ["2026-12-12"])
        b = next(c for c in week["combined"] if c["keyword"] == "B")
        wiki = next(h for h in b["sources"] if h["id"] == "wikipedia")
        self.assertEqual(wiki["score"], 50.0)  # (0 + 100) / 2일, 3일이 아님
        self.assertEqual(b["series"], [25.0, 100.0, 0.0])


class StoreTest(unittest.TestCase):
    def test_save_ignores_generated_at(self):
        with tempfile.TemporaryDirectory() as tmp:
            s = Store(tmp)
            doc = {"region": "KR", "period": "daily", "key": "2026-12-12", "generatedAt": "a", "x": 1}
            self.assertTrue(s.save(doc))
            s2 = Store(tmp)
            self.assertFalse(s2.save(dict(doc, generatedAt="b")))
            self.assertTrue(s2.save(dict(doc, x=2)))
            self.assertEqual(s2.keys("KR", "daily"), ["2026-12-12"])


if __name__ == "__main__":
    unittest.main()

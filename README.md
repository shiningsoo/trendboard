# 트렌드보드 (TrendBoard)

공개 데이터 출처의 인기 키워드를 **일간 / 주간 / 월간**으로 모아 보여주는 아이폰 대시보드 앱.
별도 서버 없이 **GitHub Actions가 1시간마다 수집 → 저장소의 `trend-data` 브랜치에 JSON으로 누적 → 앱이 raw 주소로 읽는** 구조다.

```
┌──────────────────────┐  매시 17분   ┌────────────────────────────┐  HTTPS(raw)  ┌───────────┐
│ GitHub Actions       │ ───────────▶ │ trend-data 브랜치 (JSON)     │ ───────────▶ │ iPhone 앱 │
│ collector/ (Python)  │   commit     │ index.json, KR/daily/...   │              │ SwiftUI   │
└──────────────────────┘              └────────────────────────────┘              └───────────┘
        ▲ Google 트렌드 RSS · 위키미디어 Pageviews API · (선택) YouTube Data API
```

## 데이터 출처

| 출처 | 내용 | 키 필요 | 종합 순위 반영 |
|---|---|---|---|
| **Google 트렌드** | 지역별 급상승 검색어 공식 RSS. 1회 약 10개 → 1시간마다 조회해 하루치 누적 | 없음 | O (가중치 1.0) |
| **위키백과** | 위키미디어 재단 공식 Pageviews API의 일간 최다 조회 문서 (UTC 하루 뒤 확정) | 없음 | O (가중치 1.0) |
| **YouTube** | YouTube Data API v3 지역별 인기 동영상 차트 | `YOUTUBE_API_KEY` | X (참고용 섹션) |

신뢰도를 위한 처리:
- 위키백과: 대문·특수 문서 제외, **데스크톱 접속 비율이 비정상적인 문서(봇 의심) 제외**, 최근 28일 중 70% 이상 상위권이던 **상시 인기 문서(방송사·포털성 문서 등) 제외**. 앱에 "N건 제외"로 표시한다.
- 앱의 설정 → 데이터 출처 화면에서 출처별 수집 방식을 그대로 공개한다.

지역: 기본 **대한민국(KR)**, **미국(US)**. `collector/config.json`에서 추가·변경한다(예: JP → `ja.wikipedia`, geo `JP`).

## 점수 계산

- **출처별 점수**: 그날 그 출처 순위를 0~100으로 환산 (1위 = 100).
- **일간 종합 점수**: Σ(가중치 × 출처별 점수) / Σ(전체 가중치). 모든 출처에서 1위면 100, 한 출처에서만 1위면 50 → 여러 출처에 함께 오른 키워드가 위로 온다.
- **주간·월간 점수**: 출처별로 *그 출처 데이터가 있던 날*의 일평균을 낸 뒤 가중 합산. 꾸준히 관심받은 키워드가 위로 온다.
- **키워드 묶기**: NFKC 정규화, 대소문자·공백·구두점·끝 괄호 설명(`(가수)`) 무시.
- 순위 변동(▲▼NEW)은 전일/전주/전월 대비.

> 수집 초기에는 Google 트렌드 이력이 짧아서 주간·월간 순위에서 Google 키워드 비중이 일시적으로 커 보일 수 있다(며칠 쌓이면 자연히 해소).

## 저장소 구조

```
collector/                 Python 3.12 표준 라이브러리만 사용
  config.json              지역·출처·가중치 설정
  trendcollector/          수집기 (python -m trendcollector)
  tests/                   단위 테스트 (python -m unittest)
.github/workflows/collect-trends.yml   매시 수집 + trend-data 브랜치에 커밋
ios/
  TrendBoard.xcodeproj     Xcode 16+ (폴더 동기화 방식 — 파일 추가 시 프로젝트 수정 불필요)
  TrendBoard/              SwiftUI 앱 (iOS 17+, Swift Charts)
  scripts/make_app_icon.py 앱 아이콘 생성 스크립트
```

`trend-data` 브랜치 레이아웃:

```
index.json                       지역·출처 메타 + 사용 가능한 기간 키 목록
KR/daily/2026-12-12.json         일간 (지역 시간대 기준 날짜)
KR/weekly/2026-W50.json          주간 (ISO 주, 월~일)
KR/monthly/2026-12.json          월간
```

## 설정 방법

### 1) GitHub 저장소 만들고 올리기
공개(public) 저장소여야 앱이 인증 없이 읽을 수 있다. 앱 기본 주소는
`https://raw.githubusercontent.com/shiningsoo/trendboard/trend-data` 이므로 저장소 이름을 `trendboard`로 만들면 설정 변경이 필요 없다.

### 2) 첫 수집 (과거 데이터 백필)
Actions 탭 → **트렌드 수집** → Run workflow → `backfill_days`에 **35** 입력.
위키백과는 과거 데이터를 받을 수 있어서 주간·월간 화면이 처음부터 채워진다(약 5~10분). Google 트렌드는 과거 데이터가 없어 이후 1시간마다 쌓인다.

### 3) (선택) YouTube 인기 동영상
Settings → Secrets and variables → Actions → `YOUTUBE_API_KEY` 등록. 키가 없으면 자동으로 건너뛴다.

### 4) 앱 실행
1. Xcode 16 이상에서 `ios/TrendBoard.xcodeproj` 열기
2. TrendBoard 타깃 → Signing & Capabilities → Team 선택 (시뮬레이터만 쓸 땐 생략 가능)
3. Run. 저장소 이름이 다르면 앱의 **설정 → 데이터 저장소**에서 주소를 바꾸고 "연결 테스트"

## 로컬에서 수집기 돌려 보기

```bash
cd collector
python3 -m unittest discover -s tests -t .
python3 -m trendcollector --out ../data-local --backfill-days 35
```

시뮬레이터에서 로컬 데이터로 앱 확인:

```bash
python3 -m http.server 8000 --directory data-local
```

앱 설정 → 데이터 저장소에 `http://localhost:8000` 입력 (로컬 HTTP는 `NSAllowsLocalNetworking`으로만 허용).

수집기 옵션: `--no-fetch`(조회 없이 재집계), `--full-recompute`(전체 기간 재집계 — 점수 방식·설정 변경 후), `--sources google_trends`(일부 출처만 조회), `--refresh-wikipedia`.

## 운영 메모

- **raw.githubusercontent.com 캐시**: CDN이 약 5분 캐시한다. 앱은 오프라인일 때 기기에 저장한 마지막 데이터를 보여준다.
- **저장 용량**: 지역당 하루 약 50KB → 2개 지역 1년 약 40MB. 데이터 브랜치는 얕은 클론(`--depth 1`)으로 받으므로 수집 시간에 영향이 적다.
- **스케줄 비활성화**: GitHub은 공개 저장소에서 60일간 활동이 없으면 예약 워크플로를 끌 수 있다. 꺼지면 Actions 탭에서 다시 켠다.
- **Wikimedia 요청 제한**: 429를 받으면 `Retry-After`를 지켜 재시도하고, 실패한 날짜는 다음 실행 때 최근 7일 범위에서 다시 채운다.

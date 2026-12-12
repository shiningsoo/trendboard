"""TrendBoard 키워드 트렌드 수집기.

GitHub Actions에서 주기적으로 실행되어 공개 데이터 출처(Google 트렌드, 위키백과 등)의
인기 키워드를 수집하고, 일간/주간/월간 JSON 파일로 누적한다.
"""

SCHEMA_VERSION = 1

import Charts
import SwiftUI

// MARK: - 요약 타일

struct SummaryTiles: View {
    @Environment(DashboardModel.self) private var model
    let report: PeriodReport

    private var crossCount: Int { report.combined.filter { $0.sources.count > 1 }.count }
    private var okSources: Int { report.sources.filter { $0.state == .ok }.count }
    private var pendingSources: Int { report.sources.filter { $0.state == .pending }.count }
    private var lastUpdated: Date {
        report.sources.compactMap(\.updatedAt).max() ?? report.generatedAt
    }

    var body: some View {
        HStack(spacing: 10) {
            tile("키워드", value: "\(report.combined.count)",
                 caption: crossCount > 0 ? "\(crossCount)개 교차 등장" : "종합 순위", symbol: "number")
            tile("데이터 출처", value: "\(okSources)/\(report.sources.count)",
                 caption: pendingSources > 0 ? "\(pendingSources)곳 집계 대기"
                     : report.period == .daily ? "정상 수집" : "\(report.days.count)일 집계",
                 symbol: "checkmark.seal")
            tile("업데이트", value: PeriodFormatter.relative(lastUpdated),
                 caption: report.isPartial ? "집계 중" : "확정", symbol: "clock")
        }
    }

    private func tile(_ title: String, value: String, caption: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - 종합 TOP 10 (출처별 기여도 누적 막대)

struct TopKeywordsChartCard: View {
    @Environment(DashboardModel.self) private var model
    let report: PeriodReport

    private struct Segment: Identifiable {
        let id: String
        let itemKey: String
        let source: String
        let value: Double
        /// 막대 위에 붙일 키워드 라벨 (첫 조각에만)
        let label: String
        /// 막대 끝에 붙일 점수 (마지막 조각에만)
        let scoreText: String
    }

    private var top: [CombinedItem] { Array(report.combined.prefix(10)) }

    private var segments: [Segment] {
        top.flatMap { item in
            item.sources.enumerated().map { i, hit in
                Segment(id: "\(item.key)|\(hit.id)", itemKey: item.key, source: model.sourceName(hit.id),
                        value: hit.contribution,
                        label: i == 0 ? label(item) : "",
                        scoreText: i == item.sources.count - 1 ? String(format: "%.0f", item.score) : "")
            }
        }
    }

    private var domain: [String] { model.sourcesInCombined.map(\.shortName) }
    private var colors: [Color] { model.sourcesInCombined.map { SourceStyle.color($0.id) } }

    private func label(_ item: CombinedItem) -> String {
        let name = item.keyword.count > 24 ? String(item.keyword.prefix(23)) + "…" : item.keyword
        return "\(item.rank). \(name)"
    }

    var body: some View {
        DashboardCard(title: "종합 TOP 10", symbol: "chart.bar.xaxis") {
            // 좁은 화면에서 축 라벨이 막대와 겹치지 않도록 키워드는 막대 위 주석으로 붙인다.
            Chart(segments) { seg in
                BarMark(x: .value("점수", seg.value), y: .value("키워드", seg.itemKey), height: .fixed(10))
                    .foregroundStyle(by: .value("출처", seg.source))
                    .annotation(position: .top, alignment: .leading, spacing: 3) {
                        Text(seg.label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .annotation(position: .trailing, alignment: .center, spacing: 4) {
                        Text(seg.scoreText)
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
            }
            .chartForegroundStyleScale(domain: domain, range: colors)
            .chartYScale(domain: top.map(\.key))
            .chartYAxis(.hidden)
            .chartXScale(domain: 0...max(10, (top.first?.score ?? 0) * 1.12))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
            .frame(height: CGFloat(top.count) * 36 + 50)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("종합 상위 10개: " + top.map { "\($0.rank)위 \($0.keyword)" }.joined(separator: ", "))

            Text("점수 100 = 종합에 쓰는 모든 출처에서 1위. 여러 출처에 함께 오른 키워드일수록 높아요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 상위 키워드 일별 추이 (주간/월간)

struct TrendLinesCard: View {
    let report: PeriodReport

    private struct Point: Identifiable {
        let id: String
        let keyword: String
        let date: Date
        let score: Double
    }

    /// 확정된 날에 한 번이라도 등장한 상위 5개 (오늘만 뜬 키워드는 0선만 그리게 되므로 제외)
    private var top: [CombinedItem] {
        let settled = report.settledDayIndices.map(\.index)
        return Array(report.combined.filter { item in
            guard let series = item.series else { return false }
            return settled.contains { $0 < series.count && series[$0] > 0 }
        }.prefix(5))
    }

    private static let palette: [Color] = [.blue, .green, .orange, .red, .purple]

    /// 범례·색 구분용 이름. 같은 키워드명이 둘이면 순위를 붙여 선이 합쳐지지 않게 한다.
    private var labels: [String] {
        let items = top
        return items.map { item in
            items.filter { $0.keyword == item.keyword }.count > 1 ? "\(item.keyword) (\(item.rank)위)" : item.keyword
        }
    }

    private var points: [Point] {
        let settled = report.settledDayIndices
        return zip(top, labels).flatMap { item, label in
            settled.compactMap { day, i in
                guard let series = item.series, i < series.count,
                      let date = PeriodFormatter.date(fromDay: day) else { return nil }
                return Point(id: "\(item.key)|\(i)", keyword: label, date: date, score: series[i])
            }
        }
    }

    var body: some View {
        let labels = labels
        let colors = Array(Self.palette.prefix(labels.count))
        DashboardCard(title: "상위 키워드 일별 추이", symbol: "chart.xyaxis.line") {
            Chart(points) { p in
                LineMark(x: .value("날짜", p.date, unit: .day), y: .value("점수", p.score))
                    .foregroundStyle(by: .value("키워드", p.keyword))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("날짜", p.date, unit: .day), y: .value("점수", p.score))
                    .foregroundStyle(by: .value("키워드", p.keyword))
                    .symbolSize(18)
            }
            .chartForegroundStyleScale(domain: labels, range: colors)
            // 기본 범례는 긴 키워드가 카드 밖으로 넘치므로 2열 범례를 직접 그린다
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: false)
                }
            }
            .chartYScale(domain: 0...100)
            .frame(height: 200)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .leading),
                                GridItem(.flexible(), spacing: 12, alignment: .leading)],
                      alignment: .leading, spacing: 6) {
                ForEach(Array(zip(labels, colors).enumerated()), id: \.offset) { _, pair in
                    HStack(spacing: 6) {
                        Circle().fill(pair.1).frame(width: 8, height: 8)
                        Text(pair.0)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            if !(report.partialDays ?? []).isEmpty {
                Text("집계가 끝나지 않은 날은 추이에서 제외했어요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 종합 순위 목록 (상위 10)

struct CombinedRankingCard: View {
    let report: PeriodReport

    var body: some View {
        DashboardCard(title: "종합 순위", symbol: "list.number") {
            NavigationLink(value: Route.combinedList) {
                Text("전체 \(report.combined.count)개")
                    .font(.subheadline)
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(report.combined.prefix(10))) { item in
                    NavigationLink(value: Route.keyword(item.key)) {
                        CombinedRow(item: item, comparable: report.comparesWithPrevious,
                                    showsDays: report.period != .daily)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    if item.rank < min(10, report.combined.count) {
                        Divider().padding(.leading, 40)
                    }
                }
            }
            if report.comparesWithPrevious {
                Text("순위 변동은 \(report.period.previousLabel) 대비예요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 출처별 섹션

struct SourceSectionCard: View {
    @Environment(DashboardModel.self) private var model
    let report: PeriodReport
    let source: SourceReport

    private var info: SourceInfo? { model.sourceInfo(source.id) }
    private var limit: Int { source.id == "youtube" ? 3 : 5 }

    var body: some View {
        DashboardCard(title: info?.name ?? source.id,
                      symbol: SourceStyle.symbol(source.id, fallback: info?.symbol),
                      tint: SourceStyle.color(source.id)) {
            trailing
        } content: {
            switch source.state {
            case .ok where !source.items.isEmpty:
                VStack(spacing: 0) {
                    ForEach(Array(source.items.prefix(limit))) { item in
                        NavigationLink(value: Route.sourceItem(sourceID: source.id, key: item.key)) {
                            SourceItemRow(sourceID: source.id, item: item, showsDays: report.period != .daily)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        if item.rank < min(limit, source.items.count) {
                            Divider().padding(.leading, 40)
                        }
                    }
                }
                if let note = source.note ?? source.message {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            default:
                emptyState
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch source.state {
        case .ok where !source.items.isEmpty:
            NavigationLink(value: Route.source(source.id)) {
                Text("전체 \(source.items.count)개").font(.subheadline)
            }
        case .pending:
            StatusChip(text: "집계 대기")
        case .error:
            StatusChip(text: "수집 오류", color: .red)
        default:
            EmptyView()
        }
    }

    private var emptyState: some View {
        let text: String = switch source.state {
        case .pending: source.message ?? "아직 집계 전이에요."
        case .error: source.message ?? "수집 중 오류가 발생했어요."
        default: source.message ?? "이 기간에는 수집된 데이터가 없어요."
        }
        return Label(text, systemImage: source.state == .error ? "exclamationmark.triangle" : "hourglass")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
    }
}

// MARK: - 하단 출처 표기

struct DataFooter: View {
    @Environment(DashboardModel.self) private var model
    let report: PeriodReport

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("데이터 출처: " + (model.index?.sources.map(\.name).joined(separator: ", ") ?? ""))
            if let index = model.index {
                Text("마지막 수집 \(PeriodFormatter.timestamp(index.generatedAt)) · 기간 \(report.start) ~ \(report.end)")
            }
            Text("각 출처의 공개 데이터를 그대로 모아 보여주며, 순위는 출처별 집계 기준을 따릅니다.")
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}

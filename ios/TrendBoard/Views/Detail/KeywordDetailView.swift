import Charts
import SwiftUI

/// 키워드 상세: 종합 점수, 출처별 순위, 기간 추이, 관련 뉴스, 외부 검색 링크
struct KeywordDetailView: View {
    @Environment(DashboardModel.self) private var model
    let report: PeriodReport
    let combined: CombinedItem?
    let entries: [(source: SourceReport, item: SourceItem)]

    init(report: PeriodReport, combinedKey: String) {
        self.report = report
        self.combined = report.combinedItem(combinedKey)
        self.entries = report.sourceItems(matching: combinedKey)
    }

    init(report: PeriodReport, sourceID: String, itemKey: String) {
        self.report = report
        let source = report.source(sourceID)
        let item = source?.items.first { $0.key == itemKey }
        if let item, let match = item.match {
            self.combined = report.combinedItem(match)
            // 같은 출처에 같은 키워드 문서가 여럿이면 누른 항목을 우선한다.
            self.entries = report.sourceItems(matching: match).map { entry in
                entry.source.id == sourceID ? (entry.source, item) : entry
            }
        } else if let source, let item {
            self.combined = nil
            self.entries = [(source, item)]
        } else {
            self.combined = nil
            self.entries = []
        }
    }

    private var title: String { combined?.keyword ?? entries.first?.item.keyword ?? "키워드" }
    private var heroImage: URL? { combined?.imageURL ?? entries.lazy.compactMap(\.item.imageURL).first }
    private var news: [NewsLink] { entries.flatMap { $0.item.news ?? [] } }
    private var isVideo: Bool { combined == nil && entries.first?.source.id == "youtube" }

    var body: some View {
        List {
            headerSection
            if !entries.isEmpty {
                Section("출처별 순위") {
                    ForEach(entries, id: \.source.id) { entry in
                        sourceRow(entry.source, entry.item)
                    }
                }
            }
            if let combined, let series = combined.series, report.settledDayIndices.count >= 2 {
                Section("\(report.period.title) 일별 종합 점수") {
                    SeriesChart(settled: report.settledDayIndices, series: series)
                        .frame(height: 180)
                        .padding(.vertical, 8)
                }
            }
            if !news.isEmpty {
                Section("관련 뉴스") {
                    ForEach(news) { item in
                        if let url = item.link {
                            Link(destination: url) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(3)
                                    if let source = item.source {
                                        Text(source).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section("더 알아보기") {
                if isVideo, let url = entries.first?.item.link {
                    Link(destination: url) { Label("YouTube에서 보기", systemImage: "play.rectangle") }
                } else {
                    linkRow("Google에서 검색", systemImage: "magnifyingglass", url: Links.google(title))
                    linkRow("네이버에서 검색", systemImage: "n.square", url: Links.naver(title))
                    linkRow("Google 트렌드에서 추이 보기", systemImage: "chart.line.uptrend.xyaxis",
                            url: Links.googleTrends(title, region: report.region))
                    linkRow("YouTube에서 검색", systemImage: "play.rectangle", url: Links.youtube(title))
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = Links.google(title) {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url, subject: Text(title)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                if heroImage != nil {
                    Thumbnail(url: heroImage, size: isVideo ? 96 : 72)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let combined {
                        HStack(spacing: 8) {
                            Text("종합 \(combined.rank)위")
                                .font(.subheadline.weight(.semibold))
                            RankChangeBadge(change: combined.change(comparable: report.comparesWithPrevious))
                            if report.period != .daily {
                                Text("· \(combined.days)일 등장")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if let first = entries.first {
                        Text("\(model.sourceName(first.source.id)) \(first.item.rank)위")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            .padding(.vertical, 4)

            if let combined {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("종합 점수").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Text(combined.score, format: .number.precision(.fractionLength(1)))
                            .font(.headline)
                            .monospacedDigit()
                        Text("/ 100").font(.caption).foregroundStyle(.secondary)
                    }
                    ContributionBar(hits: combined.sources)
                    HStack(spacing: 10) {
                        ForEach(combined.sources, id: \.id) { hit in
                            HStack(spacing: 4) {
                                Circle().fill(SourceStyle.color(hit.id)).frame(width: 7, height: 7)
                                Text("\(model.sourceName(hit.id)) +\(hit.contribution, specifier: "%.1f")")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func sourceRow(_ source: SourceReport, _ item: SourceItem) -> some View {
        let content = HStack(spacing: 12) {
            Image(systemName: SourceStyle.symbol(source.id))
                .foregroundStyle(SourceStyle.color(source.id))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.sourceInfo(source.id)?.name ?? source.id)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                let details = [item.subtitle, item.metricText,
                               item.days.map { "\($0)일 등장" },
                               item.appearances.map { "피드 \($0)회 등장" }].compactMap { $0 }
                if !details.isEmpty {
                    Text(details.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text("\(item.rank)위")
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        return Group {
            if let url = item.link {
                Link(destination: url) { content }
            } else {
                content
            }
        }
    }

    @ViewBuilder
    private func linkRow(_ title: String, systemImage: String, url: URL?) -> some View {
        if let url {
            Link(destination: url) { Label(title, systemImage: systemImage) }
        }
    }
}

private struct SeriesChart: View {
    let settled: [(day: String, index: Int)]
    let series: [Double]

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let score: Double
    }

    private var points: [Point] {
        settled.compactMap { day, i in
            guard i < series.count, let date = PeriodFormatter.date(fromDay: day) else { return nil }
            return Point(id: i, date: date, score: series[i])
        }
    }

    var body: some View {
        Chart(points) { p in
            AreaMark(x: .value("날짜", p.date, unit: .day), y: .value("점수", p.score))
                .foregroundStyle(Color.accentColor.opacity(0.15).gradient)
                .interpolationMethod(.monotone)
            LineMark(x: .value("날짜", p.date, unit: .day), y: .value("점수", p.score))
                .foregroundStyle(Color.accentColor)
                .interpolationMethod(.monotone)
        }
        .chartYScale(domain: 0...max(50, (series.max() ?? 0) * 1.1))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
            }
        }
    }
}

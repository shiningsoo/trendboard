import SwiftUI

/// 종합 순위 한 줄
struct CombinedRow: View {
    @Environment(DashboardModel.self) private var model
    let item: CombinedItem
    let comparable: Bool
    var showsDays = false

    var body: some View {
        HStack(spacing: 12) {
            RankNumber(rank: item.rank)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.keyword)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    RankChangeBadge(change: item.change(comparable: comparable))
                }
                ContributionBar(hits: item.sources)
                HStack(spacing: 8) {
                    ForEach(item.sources, id: \.id) { hit in
                        SourceChip(id: hit.id, name: model.sourceName(hit.id), rank: hit.rank)
                    }
                    if showsDays {
                        Text("\(item.days)일 등장")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            Text(item.score, format: .number.precision(.fractionLength(0)))
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel("점수 \(Int(item.score.rounded()))")
        }
        .contentShape(Rectangle())
    }
}

/// 출처별 순위 한 줄
struct SourceItemRow: View {
    let sourceID: String
    let item: SourceItem
    var showsDays = false

    private var showsThumbnail: Bool { sourceID == "youtube" }

    var body: some View {
        HStack(spacing: 12) {
            RankNumber(rank: item.rank)
            if showsThumbnail {
                Thumbnail(url: item.imageURL, size: 52, placeholderSymbol: SourceStyle.symbol(sourceID))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.keyword)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(showsThumbnail ? 2 : 1)
                    if let sub = item.subtitle, !showsThumbnail {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 6) {
                    if showsThumbnail, let sub = item.subtitle {
                        Text(sub).lineLimit(1)
                    }
                    if let metric = item.metricText {
                        Text(metric)
                    }
                    if showsDays, let days = item.days {
                        Text("· \(days)일")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

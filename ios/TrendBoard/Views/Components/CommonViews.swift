import SwiftUI

/// 대시보드 카드 컨테이너
struct DashboardCard<Trailing: View, Content: View>: View {
    let title: String
    var symbol: String?
    var tint: Color = .accentColor
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.headline)
                Spacer(minLength: 8)
                trailing()
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension DashboardCard where Trailing == EmptyView {
    init(title: String, symbol: String? = nil, tint: Color = .accentColor,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, symbol: symbol, tint: tint, trailing: { EmptyView() }, content: content)
    }
}

/// 순위 변동 배지 (▲3 / ▼2 / NEW / -)
struct RankChangeBadge: View {
    let change: RankChange

    var body: some View {
        switch change {
        case .new:
            Text("NEW")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.orange, in: Capsule())
                .accessibilityLabel("새로 진입")
        case .up(let n):
            Label("\(n)", systemImage: "arrowtriangle.up.fill")
                .labelStyle(CompactLabelStyle())
                .foregroundStyle(Color.rankUp)
                .accessibilityLabel("\(n)계단 상승")
        case .down(let n):
            Label("\(n)", systemImage: "arrowtriangle.down.fill")
                .labelStyle(CompactLabelStyle())
                .foregroundStyle(Color.rankDown)
                .accessibilityLabel("\(n)계단 하락")
        case .same:
            Text("–")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityLabel("변동 없음")
        case .unknown:
            EmptyView()
        }
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.font(.system(size: 8))
            configuration.title.font(.caption.weight(.semibold)).monospacedDigit()
        }
    }
}

/// 종합 점수를 출처별 기여도로 나눠 보여주는 막대
struct ContributionBar: View {
    let hits: [SourceHit]
    var maxValue: Double = 100

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.subtleFill)
                HStack(spacing: 1) {
                    ForEach(hits, id: \.id) { hit in
                        Rectangle()
                            .fill(SourceStyle.color(hit.id))
                            .frame(width: max(0, proxy.size.width * hit.contribution / maxValue))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// 출처 이름 칩
struct SourceChip: View {
    let id: String
    let name: String
    var rank: Int?

    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(SourceStyle.color(id)).frame(width: 6, height: 6)
            Text(rank.map { "\(name) \($0)위" } ?? name)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// 상태 표시 (집계 중 / 오류 등)
struct StatusChip: View {
    let text: String
    var color: Color = .orange

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// 원격 썸네일 (실패 시 출처 아이콘)
struct Thumbnail: View {
    let url: URL?
    var size: CGFloat = 44
    var placeholderSymbol = "photo"

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                Image(systemName: placeholderSymbol)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.subtleFill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 순위 숫자 (1~3위 강조)
struct RankNumber: View {
    let rank: Int

    var body: some View {
        Text("\(rank)")
            .font(.system(.title3, design: .rounded).weight(.bold))
            .monospacedDigit()
            .foregroundStyle(rank <= 3 ? Color.accentColor : .primary)
            .frame(minWidth: 28)
    }
}

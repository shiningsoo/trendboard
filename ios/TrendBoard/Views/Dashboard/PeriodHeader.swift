import SwiftUI

/// 일간/주간/월간 전환 + 날짜 이동
struct PeriodHeader: View {
    @Environment(DashboardModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            Picker("기간", selection: periodBinding) {
                ForEach(PeriodType.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)

            HStack {
                stepButton("chevron.left", label: "이전 기간", enabled: model.canGoOlder) {
                    await model.goOlder()
                }
                Spacer(minLength: 8)
                keyMenu
                Spacer(minLength: 8)
                stepButton("chevron.right", label: "다음 기간", enabled: model.canGoNewer) {
                    await model.goNewer()
                }
            }
        }
        .padding(.top, 4)
    }

    private var periodBinding: Binding<PeriodType> {
        Binding(get: { model.period }, set: { value in Task { await model.setPeriod(value) } })
    }

    private var keyMenu: some View {
        Menu {
            ForEach(model.availableKeys.prefix(120), id: \.self) { key in
                Button {
                    Task { await model.select(key) }
                } label: {
                    if key == model.selectedKey {
                        Label(PeriodFormatter.title(for: key, period: model.period), systemImage: "checkmark")
                    } else {
                        Text(PeriodFormatter.title(for: key, period: model.period))
                    }
                }
            }
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.selectedKey.map { PeriodFormatter.title(for: $0, period: model.period) } ?? "기간 없음")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    if model.report?.isPartial == true, model.report?.key == model.selectedKey {
                        StatusChip(text: "집계 중")
                    }
                    if model.isLoadingReport {
                        ProgressView().controlSize(.small)
                    }
                }
                if let key = model.selectedKey {
                    Text(PeriodFormatter.subtitle(for: key, period: model.period))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(model.availableKeys.isEmpty)
        .accessibilityLabel("기간 선택")
    }

    private func stepButton(_ symbol: String, label: String, enabled: Bool,
                            action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 36, height: 36)
                .background(Color.cardBackground, in: Circle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

import SwiftUI

struct SettingsView: View {
    @Environment(DashboardModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppConfig.dataURLKey) private var savedURL = AppConfig.defaultDataURL
    @State private var draft = ""
    @State private var test: TestState = .idle

    private enum TestState: Equatable {
        case idle, running, success(String), failure(String)
    }

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://raw.githubusercontent.com/…", text: $draft, axis: .vertical)
                        .font(.callout.monospaced())
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await runTest() }
                    } label: {
                        HStack {
                            Label("연결 테스트", systemImage: "antenna.radiowaves.left.and.right")
                            Spacer()
                            testStatus
                        }
                    }
                    .disabled(trimmedDraft.isEmpty || test == .running)
                    if trimmedDraft != AppConfig.defaultDataURL {
                        Button("기본 주소로 되돌리기") {
                            draft = AppConfig.defaultDataURL
                            test = .idle
                        }
                    }
                } header: {
                    Text("데이터 저장소")
                } footer: {
                    Text("GitHub Actions가 수집 결과를 쌓는 trend-data 브랜치의 raw 주소예요.\n형식: https://raw.githubusercontent.com/<사용자>/<저장소>/trend-data\n저장소는 공개(public)여야 해요.")
                }

                if let index = model.index {
                    Section("데이터 출처") {
                        ForEach(index.sources) { info in
                            NavigationLink {
                                SourceInfoView(info: info)
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(info.name)
                                        Text(info.inCombined ? "종합 순위 반영 (가중치 \(info.weight, specifier: "%.1f"))" : "종합 순위 미반영 · 참고용")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: SourceStyle.symbol(info.id, fallback: info.symbol))
                                        .foregroundStyle(SourceStyle.color(info.id))
                                }
                            }
                        }
                    }
                }

                Section("점수 계산 방식") {
                    explanation("출처별 점수", "각 출처의 그날 순위를 0~100점으로 환산해요. 1위가 100점이에요.")
                    explanation("일간 종합 점수", "출처별 점수를 가중 평균해요. 모든 출처에서 1위면 100점, 한 출처에서만 1위면 그보다 낮아서, 여러 출처에 함께 오른 키워드가 위로 올라와요.")
                    explanation("주간·월간 점수", "출처별로 데이터가 있던 날의 일평균 점수를 낸 뒤 합산해요. 하루 반짝한 키워드보다 꾸준히 관심받은 키워드가 높아요.")
                    explanation("키워드 묶기", "띄어쓰기·대소문자·괄호 설명(예: '(가수)')을 무시하고 같은 키워드로 묶어요.")
                }

                Section("정보") {
                    LabeledContent("버전", value: AppConfig.appVersion)
                    if let index = model.index {
                        LabeledContent("마지막 수집", value: PeriodFormatter.timestamp(index.generatedAt))
                        LabeledContent("지역", value: index.regions.map(\.name).joined(separator: ", "))
                    }
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") { save() }
                        .disabled(trimmedDraft.isEmpty || trimmedDraft == savedURL)
                }
            }
            .onAppear { draft = savedURL }
        }
    }

    @ViewBuilder
    private var testStatus: some View {
        switch test {
        case .idle:
            EmptyView()
        case .running:
            ProgressView()
        case .success(let text):
            Label(text, systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.caption)
                .foregroundStyle(.green)
        case .failure(let text):
            Label(text, systemImage: "xmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }

    private func explanation(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(body).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private func runTest() async {
        test = .running
        do {
            let repo = try TrendRepository(baseURLString: trimmedDraft)
            let result = try await repo.index()
            if result.fromCache {
                test = .failure("오프라인 — 캐시만 있음")
            } else {
                test = .success("연결됨 · \(PeriodFormatter.relative(result.value.generatedAt)) 수집")
            }
        } catch {
            test = .failure(error.localizedDescription)
        }
    }

    private func save() {
        savedURL = trimmedDraft
        let value = trimmedDraft
        Task { await model.updateBaseURL(value) }
        dismiss()
    }
}

/// 출처 설명 화면 — 어떤 데이터를 어떻게 모으는지 투명하게 공개
struct SourceInfoView: View {
    let info: SourceInfo

    var body: some View {
        Form {
            Section {
                Label {
                    Text(info.name).font(.headline)
                } icon: {
                    Image(systemName: SourceStyle.symbol(info.id, fallback: info.symbol))
                        .foregroundStyle(SourceStyle.color(info.id))
                }
                Text(info.description)
                    .font(.subheadline)
            }
            Section("수집 방식") {
                Text(info.method).font(.subheadline)
            }
            Section("지표") {
                LabeledContent("측정값", value: info.metricName)
                LabeledContent("종합 순위 반영", value: info.inCombined ? "예 (가중치 \(String(format: "%.1f", info.weight)))" : "아니요")
            }
            if let url = URL(string: info.homepage) {
                Section {
                    Link(destination: url) {
                        Label("공식 페이지 열기", systemImage: "safari")
                    }
                }
            }
        }
        .navigationTitle(info.shortName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

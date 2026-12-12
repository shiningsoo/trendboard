import SwiftUI

/// 종합 순위 전체 (검색 가능)
struct CombinedListView: View {
    let report: PeriodReport
    @State private var query = ""

    private var filtered: [CombinedItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return report.combined }
        return report.combined.filter { $0.keyword.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        List(filtered) { item in
            NavigationLink(value: Route.keyword(item.key)) {
                CombinedRow(item: item, comparable: report.comparesWithPrevious,
                            showsDays: report.period != .daily)
            }
        }
        .listStyle(.plain)
        .overlay {
            if filtered.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query, prompt: "키워드 검색")
        .navigationTitle("종합 순위")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 출처별 순위 전체 (검색 가능)
struct SourceListView: View {
    @Environment(DashboardModel.self) private var model
    let report: PeriodReport
    let sourceID: String
    @State private var query = ""
    @State private var showsInfo = false

    private var source: SourceReport? { report.source(sourceID) }

    private var filtered: [SourceItem] {
        let items = source?.items ?? []
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return items }
        return items.filter {
            $0.keyword.localizedCaseInsensitiveContains(q) || ($0.subtitle?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var body: some View {
        List {
            if let note = source?.note {
                Section {
                    Label(note, systemImage: "line.3.horizontal.decrease.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(filtered) { item in
                    NavigationLink(value: Route.sourceItem(sourceID: sourceID, key: item.key)) {
                        SourceItemRow(sourceID: sourceID, item: item, showsDays: report.period != .daily)
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if filtered.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .searchable(text: $query, prompt: "검색")
        .navigationTitle(model.sourceInfo(sourceID)?.name ?? sourceID)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let info = model.sourceInfo(sourceID) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showsInfo = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("출처 정보")
                        .sheet(isPresented: $showsInfo) {
                            NavigationStack { SourceInfoView(info: info) }
                                .presentationDetents([.medium, .large])
                        }
                }
            }
        }
    }
}

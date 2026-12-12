import SwiftUI

enum Route: Hashable {
    case keyword(String)
    case sourceItem(sourceID: String, key: String)
    case source(String)
    case combinedList
}

struct DashboardView: View {
    @Environment(DashboardModel.self) private var model
    @State private var showsSettings = false

    var body: some View {
        NavigationStack {
            content
                .background(Color.groupedBackground)
                .navigationTitle("트렌드보드")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { RegionMenu() }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showsSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("설정")
                    }
                }
                .navigationDestination(for: Route.self) { route in
                    destination(for: route)
                }
                .sheet(isPresented: $showsSettings) {
                    SettingsView()
                }
        }
        .task {
            if model.index == nil { await model.refresh() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            ProgressView("트렌드 불러오는 중…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("데이터를 불러오지 못했어요", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("다시 시도") { Task { await model.refresh() } }
                    .buttonStyle(.borderedProminent)
                Button("데이터 저장소 설정") { showsSettings = true }
            }
        case .loaded:
            ScrollView {
                LazyVStack(spacing: 16) {
                    PeriodHeader()
                    if model.isShowingCachedData {
                        OfflineBanner()
                    }
                    reportSections
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .refreshable { await model.refresh() }
        }
    }

    @ViewBuilder
    private var reportSections: some View {
        if let report = model.report, report.key == model.selectedKey {
            if report.hasAnyData {
                SummaryTiles(report: report)
                if !report.combined.isEmpty {
                    TopKeywordsChartCard(report: report)
                    if report.period != .daily, report.settledDayIndices.count >= 2 {
                        TrendLinesCard(report: report)
                    }
                    CombinedRankingCard(report: report)
                }
                ForEach(report.sources) { source in
                    SourceSectionCard(report: report, source: source)
                }
            } else {
                ContentUnavailableView(
                    "아직 데이터가 없어요",
                    systemImage: "hourglass",
                    description: Text("이 기간의 수집이 진행 중이에요. 잠시 후 다시 확인해 주세요.")
                )
                .padding(.top, 40)
            }
            DataFooter(report: report)
        } else if let error = model.reportError {
            ContentUnavailableView {
                Label("이 기간을 불러오지 못했어요", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("다시 시도") { Task { await model.refresh() } }
            }
            .padding(.top, 40)
        } else if model.availableKeys.isEmpty {
            ContentUnavailableView(
                "수집된 기간이 없어요",
                systemImage: "calendar.badge.exclamationmark",
                description: Text("GitHub Actions 수집이 실행되면 여기에 표시돼요.")
            )
            .padding(.top, 40)
        } else {
            ProgressView()
                .padding(.top, 60)
        }
    }

    @ViewBuilder
    private func destination(for route: Route) -> some View {
        if let report = model.report {
            switch route {
            case .keyword(let key):
                KeywordDetailView(report: report, combinedKey: key)
            case .sourceItem(let sourceID, let key):
                KeywordDetailView(report: report, sourceID: sourceID, itemKey: key)
            case .source(let id):
                SourceListView(report: report, sourceID: id)
            case .combinedList:
                CombinedListView(report: report)
            }
        } else {
            ContentUnavailableView("데이터가 없어요", systemImage: "questionmark.folder")
        }
    }
}

private struct RegionMenu: View {
    @Environment(DashboardModel.self) private var model

    var body: some View {
        if let index = model.index, index.regions.count > 1 {
            Menu {
                ForEach(index.regions) { region in
                    Button {
                        Task { await model.setRegion(region.code) }
                    } label: {
                        if region.code == model.regionCode {
                            Label("\(region.flag) \(region.name)", systemImage: "checkmark")
                        } else {
                            Text("\(region.flag) \(region.name)")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(model.region.map { "\($0.flag) \($0.name)" } ?? model.regionCode)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
            }
            .accessibilityLabel("지역 선택")
        }
    }
}

private struct OfflineBanner: View {
    var body: some View {
        Label("오프라인 상태예요. 마지막으로 받은 데이터를 보여드려요.", systemImage: "icloud.slash")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

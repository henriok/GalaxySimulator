import SwiftUI

/// The Help window (Hjälp > Galaxy Simulator-hjälp, ⌘?): a sidebar of topics and a scrolling page per topic.
struct HelpView: View {
    enum Page: String, CaseIterable, Identifiable {
        case overview, galaxy, search, filters, nebulae, packs
        case system, planets, planet, surface, star, variables, blackHoles
        case time, files, shortcuts, data
        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: "Översikt"
            case .galaxy: "Galaxvyn"
            case .search: "Sök och fokuspunkt"
            case .filters: "Filter och synlighet"
            case .nebulae: "Nebulosor"
            case .packs: "Stjärnkataloger och bibliotek"
            case .system: "Stjärnsystemet"
            case .planets: "Planeter och FAB-koder"
            case .planet: "Planetvyn"
            case .surface: "På ytan"
            case .star: "Stjärnan på nära håll"
            case .variables: "Variabla stjärnor"
            case .blackHoles: "Svarta hål"
            case .time: "Tiden"
            case .files: "Exportera och öppna system"
            case .shortcuts: "Kortkommandon"
            case .data: "Data och källor"
            }
        }
        var symbol: String {
            switch self {
            case .overview: "sparkles"
            case .galaxy: "circle.hexagongrid"
            case .search: "magnifyingglass"
            case .filters: "line.3.horizontal.decrease.circle"
            case .nebulae: "cloud"
            case .packs: "books.vertical"
            case .system: "circle.circle"
            case .planets: "globe.europe.africa"
            case .planet: "globe"
            case .surface: "mountain.2"
            case .star: "sun.max"
            case .variables: "waveform.path.ecg"
            case .blackHoles: "smallcircle.filled.circle"
            case .time: "clock"
            case .files: "doc"
            case .shortcuts: "keyboard"
            case .data: "books.vertical.circle"
            }
        }
        static let sections: [(String, [Page])] = [
            ("Kom igång", [.overview]),
            ("Galaxen", [.galaxy, .search, .filters, .nebulae, .packs]),
            ("Världarna", [.system, .planets, .planet, .surface, .star, .variables, .blackHoles]),
            ("Mer", [.time, .files, .shortcuts, .data]),
        ]
    }

    @State private var page: Page? = Page(rawValue: UserDefaults.standard.string(forKey: "GSHelp") ?? "") ?? .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                ForEach(Page.sections, id: \.0) { title, pages in
                    Section(localized(title)) {
                        ForEach(pages) { page in Label(localized(page.title), systemImage: page.symbol).tag(page) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Self.content(for: page ?? .overview, open: { page = $0 })
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(28)
                    .id("top")
                }
                .onChange(of: page) { proxy.scrollTo("top", anchor: .top) }
            }
        }
        .frame(minWidth: 820, idealWidth: 1040, minHeight: 560, idealHeight: 760)
    }

    @ViewBuilder static func content(for page: Page, open: @escaping (Page) -> Void) -> some View {
        switch page {
        case .overview: HelpOverviewPage(open: open)
        case .galaxy: HelpGalaxyPage()
        case .search: HelpSearchPage()
        case .filters: HelpFiltersPage()
        case .nebulae: HelpNebulaePage()
        case .packs: HelpPacksPage()
        case .system: HelpSystemPage()
        case .planets: HelpPlanetsPage()
        case .planet: HelpPlanetViewPage()
        case .surface: HelpSurfacePage()
        case .star: HelpStarPage()
        case .variables: HelpVariablesPage()
        case .blackHoles: HelpBlackHolesPage()
        case .time: HelpTimePage()
        case .files: HelpFilesPage()
        case .shortcuts: HelpShortcutsPage()
        case .data: HelpDataPage()
        }
    }
}

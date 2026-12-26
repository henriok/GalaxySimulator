import SwiftUI

/// Sidebar: the base catalogue and every loaded star pack as a layer that can be shown or hidden.
/// A star stays visible while any visible layer contains it.
struct StarLayersSection: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Stjärnkataloger").font(.headline)
                Spacer()
                if model.starPacksLoading { ProgressView().controlSize(.small) }
                Button("Bibliotek…") { model.starLibrary.open() }.controlSize(.small)
            }
            let layers = model.starLibrary.layers.isEmpty
                ? [MergedCatalog.Layer(id: "base", title: "Grundkatalog", bit: 0, starCount: model.baseStarCount, newStars: model.baseStarCount)]
                : model.starLibrary.layers
            ForEach(layers, id: \.id) { layer in
                Toggle(isOn: Binding(get: { !model.starLibrary.hidden.contains(layer.id) },
                                     set: { model.setLayerVisible(layer.id, $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(layer.id == "base" ? String(localized: "Grundkatalog (\(model.catalogLabel))") : localized(layer.title)).lineLimit(2)
                        Text(layerDetails(layer))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if layers.count == 1 {
                Text("Ladda in fler stjärnkataloger från biblioteket, eller öppna en .gspack-fil. Flera kataloger kan vara inladdade samtidigt; stjärnor som finns i flera visas en gång.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("En stjärna som finns i flera kataloger visas så länge någon av dem är påslagen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func layerDetails(_ layer: MergedCatalog.Layer) -> String {
        var parts: [String] = []
        if layer.id == "base" || layer.starCount > 0 {
            parts.append(layer.id == "base" || layer.newStars == layer.starCount
                         ? String(localized: "\(layer.starCount.formatted()) stjärnor")
                         : String(localized: "\(layer.starCount.formatted()) stjärnor · \(layer.newStars.formatted()) nya"))
        }
        if layer.nebulaCount > 0 { parts.append(String(localized: "\(layer.nebulaCount.formatted()) nebulosor")) }
        return parts.joined(separator: " · ")
    }
}

/// Inspector row: which loaded catalogues contain the star.
struct StarLayerMembership: View {
    let model: AppModel
    let index: Int
    @State private var titles: [String] = []

    var body: some View {
        Group {
            if model.starLibrary.layers.count > 1, !titles.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ingår i").font(.caption).foregroundStyle(.secondary)
                    Text(titles.joined(separator: ", ")).font(.callout).textSelection(.enabled)
                }
            }
        }
        .task(id: "\(index)-\(model.starsGeneration)") { titles = await model.layerTitles(index).map { localized($0) } }
    }
}

/// The library window: published packs with descriptions, sizes and download, and installed packs to load or remove.
struct StarLibrarySheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false

    private var library: StarLibraryModel { model.starLibrary }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Stjärnbibliotek").font(.title2.bold())
                    Text("Stjärnkataloger som kan laddas in i kartan, var för sig eller flera samtidigt.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if library.refreshing { ProgressView().controlSize(.small) }
                Button { library.fetchIndex() } label: { Label("Uppdatera", systemImage: "arrow.clockwise") }
                    .help("Hämta listan över stjärnpaket på nytt (⌘R)")
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(library.refreshing || library.remote == .loading)
                Button("Öppna fil…") { importing = true }
                Button("Klar") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let message = library.message {
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
                            .onTapGesture { library.message = nil }
                    }
                    ForEach(rows, id: \.id) { row in rowView(row) }
                    switch library.remote {
                    case .loading: HStack { ProgressView().controlSize(.small); Text("Hämtar biblioteket…").foregroundStyle(.secondary) }
                    case .failed(let message):
                        HStack {
                            Text("Biblioteket kunde inte hämtas: \(message)").foregroundStyle(.secondary)
                            Button("Försök igen") { library.fetchIndex() }
                        }
                    default: EmptyView()
                    }
                    Text("Egna kataloger skapas med verktyget galaxy-pack (tools/galaxy-pack i källkoden), från Gaia DR4 eller från egna, påhittade stjärnor. Öppna den färdiga .gspack-filen här eller dubbelklicka på den i Finder.")
                        .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                }.padding(20)
            }
        }
        .frame(width: 640, height: 620)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.galaxyStarPack], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach(model.openStarPack) }
        }
    }

    private struct Row: Identifiable {
        let id: String
        let title: String
        let summary: String
        let description: String?
        let category: String?
        let starCount: Int
        let nebulaCount: Int
        let maxDistanceLy: Double
        let installedVersion: String?
        let remote: StarLibrary.Entry?
    }

    /// Published entries first (in library order), then installed packs that are not in the library (own packs).
    private var rows: [Row] {
        var result: [Row] = []
        var seen = Set<String>()
        if case .loaded(let index) = library.remote {
            for entry in index.packs {
                seen.insert(entry.id)
                result.append(Row(id: entry.id, title: entry.title, summary: entry.summary, description: entry.description,
                                  category: entry.category, starCount: entry.starCount, nebulaCount: entry.nebulaCount ?? 0,
                                  maxDistanceLy: entry.maxDistanceLy,
                                  installedVersion: library.installed[entry.id]?.info.version, remote: entry))
            }
        }
        for (id, pack) in library.installed.sorted(by: { $0.value.info.title < $1.value.info.title }) where !seen.contains(id) {
            let info = pack.info
            result.append(Row(id: id, title: info.title, summary: info.summary, description: info.description,
                              category: info.category ?? "Egna paket", starCount: info.starCount, nebulaCount: info.nebulaCount,
                              maxDistanceLy: info.maxDistanceLy,
                              installedVersion: info.version, remote: nil))
        }
        return result
    }

    @ViewBuilder private func rowView(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(localized(row.title)).font(.headline)
                    Text(details(row)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                actions(row)
            }
            Text(localized(row.summary))
            if let description = row.description, !description.isEmpty, description != row.summary {
                Text(localized(description)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let progress = library.downloads[row.id] {
                HStack {
                    ProgressView(value: progress)
                    Button("Avbryt") { library.cancel(row.id) }.controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }

    private func details(_ row: Row) -> String {
        var parts = [row.category.map { localized($0) }, row.starCount > 0 ? String(localized: "\(row.starCount.formatted()) stjärnor") : nil,
                     row.nebulaCount > 0 ? String(localized: "\(row.nebulaCount.formatted()) nebulosor") : nil,
                     String(localized: "ut till \(Int(row.maxDistanceLy).formatted()) ly")].compactMap { $0 }
        if let remote = row.remote { parts.append(ByteCountFormatter.string(fromByteCount: remote.bytes, countStyle: .file)) }
        if let version = row.installedVersion { parts.append(String(localized: "installerad v\(version)")) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func actions(_ row: Row) -> some View {
        let loaded = library.loaded.contains(row.id)
        HStack(spacing: 8) {
            if let remote = row.remote, library.downloads[row.id] == nil,
               row.installedVersion == nil || CatalogStore.compareVersions(remote.version, row.installedVersion ?? "0") == .orderedDescending {
                if let minimum = remote.minAppVersion, CatalogStore.compareVersions(minimum, library.appVersion) == .orderedDescending {
                    Text("Kräver v\(minimum)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(row.installedVersion == nil ? String(localized: "Hämta") : String(localized: "Uppdatera")) {
                        library.download(remote) { id in if !library.loaded.contains(id) { model.setPackLoaded(id, true) } else { Task { await model.applyStarPacks() } } }
                    }
                }
            }
            if row.installedVersion != nil {
                Toggle("Inladdad", isOn: Binding(get: { loaded }, set: { model.setPackLoaded(row.id, $0) }))
                    .toggleStyle(.switch).controlSize(.small)
                Menu {
                    Button("Visa i Finder") { library.revealInFinder(row.id) }
                    Button("Ta bort", role: .destructive) {
                        library.remove(row.id)
                        Task { await model.applyStarPacks() }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
            }
        }
    }
}

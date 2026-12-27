import PlanetCore
import SwiftUI

@main
struct GalaxySimulatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(.dark)
                .task {
                    AppDelegate.openPacks = { [model] urls in
                        if model.loading { model.pendingOpenURLs += urls } else { urls.forEach(model.openFile) }
                    }
                    AppDelegate.flush()
                    await model.load()
                    // The old "Tillägg" add-on is gone; its users are offered the Koïnon packs in the library.
                    if LegacyKoinonPack.removeIfPresent(), model.starLibrary.installed["koinon"] == nil {
                        model.starLibrary.message = "Koïnon-tillägget har ersatts av stjärnpaketen \"Koïnon – stjärnkartan\" och \"Koïnon – handelsstråk och hemvärldar\". Ladda ner dem här."
                        model.starLibrary.open()
                    }
                }
                .sheet(isPresented: $model.starLibrary.presented) { StarLibrarySheet(model: model) }
                .sheet(isPresented: $model.catalogUpdater.presented) {
                    CatalogUpdateSheet(updater: model.catalogUpdater, source: model.catalogSource, starCount: model.stars.count)
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                OpenWindowButton(title: "Om data och källor…", id: "data-sources")
                CheckForUpdatesButton()
                Button("Sök efter ny stjärnkatalog…") { model.catalogUpdater.check(interactive: true) }
                Button("Stjärnbibliotek…") { model.starLibrary.open() }.keyboardShortcut("b", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .importExport) {
                Button("Öppna stjärnsystem…") { model.openSystemFilePanel() }
                Button("Exportera stjärnsystem…") { model.exportSystem() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.exportableSystem == nil)
            }
            CommandGroup(after: .toolbar) {
                Button("Återställ kamera") { model.reset() }.keyboardShortcut("0")
                Toggle("Visa namn", isOn: $model.labelsEnabled).keyboardShortcut("l")
                Toggle("Visa prestanda", isOn: Binding(get: { model.world.showPerformance }, set: { model.world.showPerformance = $0 }))
                Toggle("Automatisk renderingskvalitet", isOn: Binding(get: { model.world.automaticQuality }, set: { model.world.automaticQuality = $0 }))
                Toggle("Visa nebulosor", isOn: $model.nebulaFilter.enabled).keyboardShortcut("n", modifiers: [.command, .shift])
                Toggle("Visa världsnamn", isOn: $model.showWorldNames).keyboardShortcut("l", modifiers: [.command, .shift])
                    .disabled(model.worldTags.isEmpty)
                Toggle("Visa planetsystem", isOn: $model.showPlanets).keyboardShortcut("p", modifiers: [.command, .shift])
                Toggle("Visa stjärninformation", isOn: $model.showInspector).keyboardShortcut("i")
                Divider()
                // ⇧⌘S: the selected star's system, generated on demand; Solsystemet when nothing is selected.
                Button("Visa stjärnsystemet") { model.openSelectedSystem() }.keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Visa Solsystemet") { model.openSystem("sol") }
                Button("Upp en nivå") { model.world.goUp(app: model) }.keyboardShortcut(.upArrow, modifiers: [.command])
            }
            CommandGroup(replacing: .help) {
                OpenWindowButton(title: "Galaxy Simulator-hjälp", id: "help").keyboardShortcut("?", modifiers: .command)
            }
        }
        Window("Galaxy Simulator-hjälp", id: "help") {
            HelpView().preferredColorScheme(.dark)
        }
        .defaultSize(width: 1040, height: 760)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        Window("Om data och källor", id: "data-sources") {
            DataSourcesView(source: model.catalogSource, starCount: model.stars.count).preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        // Never reopen on launch: restored alone it would replace the main window.
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
    }
}

/// .gspack files opened from Finder or dropped on the Dock icon go to the running window (no new window per file).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var openPacks: (([URL]) -> Void)?
    private static var waiting: [URL] = []

    static func flush() {
        guard let openPacks, !waiting.isEmpty else { return }
        let urls = waiting; waiting = []
        openPacks(urls)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await AppUpdates.shared.start() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let packs = urls.filter { [StarPack.fileExtension, PlanetSystemDocument.fileExtension].contains($0.pathExtension.lowercased()) }
        guard !packs.isEmpty else { return }
        Self.waiting += packs
        Self.flush()
    }
}

/// Menu commands cannot read `openWindow` from the scene, so a tiny view does it.
private struct OpenWindowButton: View {
    @Environment(\.openWindow) private var openWindow
    let title: String
    let id: String
    var body: some View { Button(localized(title)) { openWindow(id: id) } }
}

struct ContentView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 275)
            ZStack(alignment: .bottomLeading) {
                MetalScene(model: model, active: model.world.displayed == .galaxy)
                if model.world.displayed == .galaxy { galaxyOverlay }
                // System, planet and surface views: a second renderer cross-faded over the galaxy.
                if model.world.displayed != .galaxy {
                    WorldScene(model: model, active: true)
                    WorldOverlay(model: model)
                }
                // Transition cover: fades to black between levels so no cut is visible.
                Color.black.opacity(model.world.fade).allowsHitTesting(false)
                if model.world.displayed == .galaxy, model.world.level == .galaxy, model.selected != nil {
                    Button { model.openSelectedSystem() } label: { Label("Visa stjärnsystemet", systemImage: "circle.circle") }
                        .buttonStyle(.borderedProminent).padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if model.loading { ProgressView("Laddar stjärnkatalog…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                if let error = model.error {
                    VStack { Image(systemName: "exclamationmark.triangle"); Text(error).textSelection(.enabled) }
                        .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if model.world.displayed == .galaxy {
                if model.showInspector, let selected = model.selected { inspector(selected).frame(width: 300) }
                else if model.showInspector, let nebula = model.selectedNebula { nebulaInspector(nebula).frame(width: 300) }
            }
        }
        
        .onChange(of: model.query) { model.search() }
        .onChange(of: model.filter.maxDistance) { model.refreshCount() }
        .onChange(of: model.filter.maxMagnitude) { model.refreshCount() }
        .onChange(of: model.filter.reliableOnly) { model.refreshCount() }
        .onChange(of: model.filter.names) { model.refreshCount() }
        .onChange(of: model.filter.thinCore) { model.refreshCount() }
        .onChange(of: model.filter.fullRadius) { model.refreshCount() }
        .onChange(of: model.labelsEnabled) { model.hover(nil) }
        .onChange(of: model.nebulaFilter) { model.hover(nil) }
        .onChange(of: model.showWorldNames) { model.hover(nil) }
        // Hidden launch argument for screenshots of the Help window: -GSHelp <page id>.
        .task { if UserDefaults.standard.string(forKey: "GSHelp") != nil { openWindow(id: "help") } }
    }


    /// Labels, markers, hover cards and the status box of the galaxy view.
    private var galaxyOverlay: some View {
        ZStack(alignment: .bottomLeading) {
                GeometryReader { geometry in
                    TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !model.labelsEnabled && !(model.showWorldNames && !model.worldTags.isEmpty) && model.selected == nil && model.selectedNebula == nil
                                                      && model.results.isEmpty && model.nebulaResults.isEmpty)) { _ in
                        Canvas { context, size in
                            // Planet systems: a small tilted orbit ring around the host; green when a temperate rocky planet is known.
                            for (system, point) in planetMarkers(model: model, size: size) {
                                let ring = Path(ellipseIn: CGRect(x: point.x - 7, y: point.y - 3, width: 14, height: 6))
                                let color: Color = system.hasTemperateRocky ? Color(red: 0.45, green: 1, blue: 0.6) : Color(red: 0.6, green: 0.8, blue: 1)
                                context.stroke(ring, with: .color(color.opacity(0.8)), lineWidth: 1)
                            }
                            // Search hits: rings where they are, edge arrows toward those outside the view.
                            for marker in searchMarkers(model: model, size: size) {
                                let emphasised = marker.id == model.hoveredResult
                                let color: Color = marker.kind == .nebula ? .pink : .cyan
                                let radius: CGFloat = emphasised ? 13 : 9
                                let style = StrokeStyle(lineWidth: emphasised ? 2.5 : 1.5, dash: marker.hidden ? [3, 3] : [])
                                let shading = GraphicsContext.Shading.color(color.opacity(emphasised ? 1 : 0.75))
                                if marker.onScreen {
                                    let ring = Path(ellipseIn: CGRect(x: marker.point.x - radius, y: marker.point.y - radius, width: radius * 2, height: radius * 2))
                                    context.stroke(ring, with: shading, style: style)
                                } else {
                                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                                    let angle = atan2(marker.point.y - center.y, marker.point.x - center.x)
                                    var arrow = Path()
                                    arrow.move(to: CGPoint(x: radius, y: 0))
                                    arrow.addLine(to: CGPoint(x: -radius * 0.6, y: radius * 0.6))
                                    arrow.addLine(to: CGPoint(x: -radius * 0.6, y: -radius * 0.6))
                                    arrow.closeSubpath()
                                    let transform = CGAffineTransform(translationX: marker.point.x, y: marker.point.y).rotated(by: angle)
                                    context.fill(arrow.applying(transform), with: shading)
                                }
                            }
                            for label in sceneLabels(model: model, size: size) {
                                if let tag = label.world {
                                    // World labels (star packs): tinted by affiliation, homeworlds bold.
                                    let selected = label.index == model.selected?.index
                                    let text = Text(label.name)
                                        .font(.system(size: tag.homeworld ? 12 : 11, weight: tag.homeworld ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color.yellow : worldColor(tag.affiliation, colors: model.worldTags.colors))
                                    context.draw(context.resolve(text), at: label.rect.origin, anchor: .topLeading)
                                    continue
                                }
                                if let index = label.nebula {
                                    // Nebula labels: italic, tinted by type, centered on the object.
                                    let nebula = model.nebulae[index]
                                    let selected = nebula.id == model.selectedNebula?.id
                                    let text = Text(label.name).font(.system(size: 11, weight: .medium).italic())
                                        .foregroundStyle(selected ? Color.yellow : nebula.type.labelColor)
                                    context.draw(context.resolve(text), at: CGPoint(x: label.rect.midX, y: label.rect.midY), anchor: .center)
                                    continue
                                }
                                let text = Text(label.name).font(.system(size: 11))
                                    .foregroundStyle(label.index == model.selected?.index ? .yellow : .white.opacity(0.75))
                                context.draw(context.resolve(text), at: label.rect.origin, anchor: .topLeading)
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    if let hovered = model.hovered, model.filter.includes(model.stars[hovered.index]) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(hovered.name).font(.callout.bold()).lineLimit(2)
                            if let tag = model.visibleWorldTags[hovered.index] {
                                Text(tag.summary).foregroundStyle(worldColor(tag.affiliation, colors: model.worldTags.colors))
                            }
                            if let distance = Double(hovered.fields["distance_ly"] ?? "") {
                                if !model.focusPoint.isSun, let focus = model.focusDistance(hovered.index) {
                                    Text(focus < 0.01 ? "Fokuspunkt" : "\(focus.formatted(.number.precision(.fractionLength(1)))) ljusår \(model.focusPoint.fromText)")
                                }
                                if !(hovered.fields["id"] == "sun") {
                                    Text("\(distance.formatted(.number.precision(.fractionLength(1)))) ljusår från Solen")
                                        .foregroundStyle(model.focusPoint.isSun ? .primary : .secondary)
                                }
                            }
                            if hovered.fields["distance_reliable"] == "0" {
                                Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
                            }
                            if let system = model.planetByIndex[hovered.index] {
                                Label(system.summary, systemImage: "circle.dashed").foregroundStyle(Color(red: 0.6, green: 0.85, blue: 1))
                            }
                            Text("Klicka på stjärnan eller namnet för att välja").foregroundStyle(.secondary)
                        }
                        .font(.caption).padding(10).frame(width: 260, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .position(x: min(max(140, model.hoverPoint.x + 150), max(140, geometry.size.width - 140)),
                                  y: min(max(65, model.hoverPoint.y + 75), max(65, geometry.size.height - 65)))
                    }
                    if let nebula = model.hoveredNebula, model.nebulaFilter.includes(nebula) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(nebula.name).font(.callout.bold()).lineLimit(2)
                            Text(nebula.type.title).foregroundStyle(nebula.type.labelColor)
                            Text("\(nebula.distanceLy.formatted(.number.precision(.fractionLength(0)))) ljusår från Solen")
                            if !model.focusPoint.isSun {
                                Text("\(model.focusDistance(nebula).formatted(.number.precision(.fractionLength(0)))) ljusår \(model.focusPoint.fromText)")
                            }
                            Text("Storlek: \(nebula.sizeDescription)")
                            if !nebula.distanceReliable {
                                Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
                            }
                            Text("Klicka på nebulosan eller namnet för att välja").foregroundStyle(.secondary)
                        }
                        .font(.caption).padding(10).frame(width: 260, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .position(x: min(max(140, model.hoverPoint.x + 150), max(140, geometry.size.width - 140)),
                                  y: min(max(75, model.hoverPoint.y + 85), max(75, geometry.size.height - 75)))
                    }
                }.allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(model.visibleCount.formatted()) stjärnor · \(model.visibleNebulaCount) nebulosor · \(Int(model.fps)) fps").monospacedDigit()
                    Text("Dra: rotera · Skift-dra: panorera · Rulla/nyp: zooma · Klicka: välj · Dubbelklicka: öppna stjärnsystem")
                        .foregroundStyle(.secondary)
                }.font(.caption).padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(16)
        }
    }


    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading) {
                    Text("Galaxy Simulator").font(.title2.bold())
                    HStack(spacing: 4) {
                        Text("Gaia DR4 · lokal stjärnkarta ·")
                        OpenWindowButton(title: "Källor", id: "data-sources").buttonStyle(.link)
                    }.font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Sök namn, HIP, HD, Gaia, nebulosa…", text: $model.query)
                        .textFieldStyle(.roundedBorder).onSubmit {
                            if let nebula = model.nebulaResults.first { model.focus(nebula) }
                            else if let first = model.results.first { model.focus(first) }
                        }
                    if model.starLibrary.layers.contains(where: { model.starLibrary.hidden.contains($0.id) }) {
                        Toggle("Utökad sökning (även avslagna paket)", isOn: $model.extendedSearch)
                            .toggleStyle(.checkbox).font(.caption)
                    }
                    ForEach(model.nebulaResults) { nebula in
                        Button { model.focus(nebula) } label: {
                            VStack(alignment: .leading) {
                                Text(nebula.name).lineLimit(2)
                                Text("\(nebula.type.title) · \(nebula.distanceLy.formatted(.number.precision(.fractionLength(0)))) ljusår")
                                    .font(.caption).foregroundStyle(nebula.type.labelColor)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).padding(.vertical, 4)
                            .onHover { inside in if inside { model.hoveredResult = nebula.id } else if model.hoveredResult == nebula.id { model.hoveredResult = nil } }
                    }
                    ForEach(model.results, id: \.id) { result in
                        Button { model.focus(result) } label: {
                            VStack(alignment: .leading) {
                                Text(result.name).lineLimit(2)
                                if let distance = result.fields["distance_ly"], let value = Double(distance) {
                                    Text("\(value.formatted(.number.precision(.fractionLength(1)))) ljusår").font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).padding(.vertical, 4)
                            .onHover { inside in if inside { model.hoveredResult = result.id } else if model.hoveredResult == result.id { model.hoveredResult = nil } }
                    }
                }
                VStack(alignment: .leading) {
                    Text("Max avstånd: \(Int(model.filter.maxDistance).formatted()) ly")
                    Slider(value: $model.filter.maxDistance, in: 0...model.catalogMaxDistance)
                    Text(String(localized: "Max magnitud: \(model.filter.maxMagnitude.formatted(.number.precision(.fractionLength(1))))")
                         + (model.filter.maxMagnitude == nakedEyeMagnitude ? String(localized: " (blotta ögat)") : ""))
                    MagnitudeSlider(value: $model.filter.maxMagnitude, range: -3...model.catalogMaxMagnitude)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Jämn täthet (extra gles kärna)", isOn: $model.filter.thinCore)
                    if model.filter.thinCore {
                        Text("Alla stjärnor inom \(Int(model.filter.fullRadius)) ly").font(.caption)
                        Slider(value: $model.filter.fullRadius, in: 0...30, step: 5)
                        Text(model.filter.homeworldCentres.isEmpty
                             ? "Katalogen är redan glesad: alla stjärnor inom 30 ly från Solen, sedan bara allt ljusstarkare ut mot 326 ly. Här kan du gallra ännu mer genom att minska radien. Namngivna stjärnor, blotta-ögat-stjärnor och exoplanetvärdar behålls."
                             : "Katalogen är redan glesad: alla stjärnor inom 30 ly från Solen och kärnvärldarna, sedan bara allt ljusstarkare ut mot 326 ly. Här kan du gallra ännu mer genom att minska radien. Namngivna stjärnor, blotta-ögat-stjärnor, exoplanetvärdar och stjärnor med världsuppgifter (hemvärldar, kolonier) behålls.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Endast pålitliga avstånd", isOn: $model.filter.reliableOnly)
                    Toggle(model.focusPoint.isSun ? "Jordsynlighet" : "Synlighet \(model.focusPoint.fromText)", isOn: $model.filter.earthBrightness)
                    Toggle("Visa namn", isOn: $model.labelsEnabled)
                    Picker("Urval", selection: $model.filter.names) {
                        Text("Alla stjärnor").tag(0)
                        Text("Namngivna").tag(1)
                        Text("Trivialnamn").tag(2)
                    }
                }
                Button("Återställ kamera") { model.reset() }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Fokuspunkt: \(model.focusPoint.name)").font(.callout.bold()).foregroundStyle(model.focusPoint.isSun ? Color.primary : Color.orange)
                    Text("Avstånd och synlighet räknas \(model.focusPoint.fromText). \"Flyg till stjärnan\" flyttar fokuspunkten.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !model.focusPoint.isSun { Button("Fokus på Solen") { model.resetFocus() } }
                }
                // Only when an active (loaded and switched on) pack carries nebulae.
                if model.hasActiveNebulae {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Nebulosor", isOn: $model.nebulaFilter.enabled).font(.headline)
                    ForEach(NebulaKind.allCases, id: \.self) { kind in
                        Toggle(isOn: Binding(get: { model.nebulaFilter.kinds.contains(kind) },
                                             set: { if $0 { model.nebulaFilter.kinds.insert(kind) } else { model.nebulaFilter.kinds.remove(kind) } })) {
                            HStack(spacing: 6) {
                                Circle().fill(kind.labelColor).frame(width: 8, height: 8)
                                Text("\(kind.pluralTitle) (\(model.nebulae.filter { $0.type == kind && ($0.layers == 0 || $0.layers & model.starLibrary.layerMask != 0) }.count))")
                            }
                        }
                    }.disabled(!model.nebulaFilter.enabled)
                    Text("Förstärkning: \(model.nebulaFilter.brightness.formatted(.number.precision(.fractionLength(2))))×")
                    Slider(value: $model.nebulaFilter.brightness, in: 0.02...1).disabled(!model.nebulaFilter.enabled)
                    Text("Nebulosor är kraftigt förstärkta för att synas. Storlek och form är fysiska (ljusår), men inre struktur och orientering är påhittade.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error = model.nebulaError { Text(error).font(.caption).foregroundStyle(.yellow) }
                }
                }
                Divider()
                StarLayersSection(model: model)
                Divider()
                if !model.homeworlds.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Hemvärldar", isOn: $model.showWorldNames).font(.headline)
                        ForEach(model.homeworlds, id: \.index) { world in
                            Button { model.focus(renderIndex: world.index) } label: {
                                HStack(spacing: 6) {
                                    Circle().fill(worldColor(world.tag.affiliation, colors: model.worldTags.colors)).frame(width: 8, height: 8)
                                    Text(world.name)
                                    Spacer()
                                    Text(world.tag.affiliation ?? "").font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        Text("Från de inlästa stjärnpaketen. Rutan styr namnen på hemvärldar och kolonier, oberoende av \"Visa namn\" (⇧⌘L).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                }
                // Planet systems: hiding the rings only affects the map; the inspector still lists planets.
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Planetsystem", isOn: $model.showPlanets).font(.headline)
                    let temperate = model.planetSystems.filter(\.hasTemperateRocky).count
                    Text("\(model.planetSystems.count.formatted()) kända system · \(temperate) med tempererad stenplanet").font(.caption).foregroundStyle(.secondary)
                    Text("Ringar runt värdstjärnan: gröna när en tempererad stenplanet är känd, annars blå. De 100 intressantaste har namn när \"Visa namn\" är på. Planetdata visas i informationspanelen även när ringarna är dolda. ⇧⌘P")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Text("\(model.stars.count.formatted()) katalogposter\n\(model.gpuName)\nMetal-rendering · \(model.catalogLabel)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Jordsynlighet använder katalogens magnitud från Jorden, eller från fokuspunkten när en annan stjärna är vald (M_G0 + 5 log10(d/10 pc), utan extinktion längs den linjen), inte ljusstyrka från kamerans position.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }.background(.background)
    }

    private func inspector(_ metadata: StarMetadata) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Text(metadata.name).font(.title3.bold()); Spacer(); Button { model.selected = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain) }
                ProvenanceLabel(provenance: .catalog(source: metadata.fields["source_type"]))
                Text("Katalogdata kan vara uppmätta eller härledda. Se källan för varje storhet.").font(.caption).foregroundStyle(.secondary)
                Button("Flyg till stjärnan") { model.focus(metadata) }
                Button("Visa stjärnsystemet") { model.openSystem(renderIndex: metadata.index) }.buttonStyle(.borderedProminent)
                if model.systemID(forRenderIndex: metadata.index) == nil && model.planetByIndex[metadata.index] == nil {
                    Text("Inga kända planeter: systemet genereras med FAB-modellen när du öppnar det.").font(.caption).foregroundStyle(.secondary)
                }
                focusRows(metadata)
                StarLayerMembership(model: model, index: metadata.index)
                ForEach([("catalog_name", "Katalog"), ("source_type", "Källa"), ("layer", "Lager"), ("spectral_class", "Spektralklass"),
                         ("constellation", "Stjärnbild"), ("distance_ly", "Avstånd från Solen (ly)"), ("distance_quality", "Avståndskvalitet"),
                         ("distance_source", "Avståndskälla"), ("apparent_magnitude", "Magnitud från Jorden"),
                         ("mass_solar", "Massa (solmassor)"), ("mass_source", "Massakälla"),
                         ("luminosity_solar", "Luminositet (solluminositeter)"), ("luminosity_source", "Luminositetskälla"),
                         ("spectral_class_source", "Spektralkälla")], id: \.0) { key, title in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(localized(title)).font(.caption).foregroundStyle(.secondary)
                        Text(metadata.fields[key].map { value in
                            ["distance_quality", "distance_source", "mass_source", "luminosity_source", "spectral_class_source"].contains(key)
                                ? localized(value) : value
                        } ?? String(localized: "Okänd")).font(.callout).textSelection(.enabled)
                    }
                }
                if let visible = metadata.visibleFromDescription {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Synlig från").font(.caption).foregroundStyle(.secondary)
                        Text(visible).font(.callout).textSelection(.enabled)
                    }
                }
                if metadata.fields["distance_reliable"] == "0" { Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow) }
                if let system = model.planetByIndex[metadata.index] { planetSection(system) }
                if let tag = model.visibleWorldTags[metadata.index] {
                    Divider()
                    Text(tag.summary).font(.headline).foregroundStyle(worldColor(tag.affiliation, colors: model.worldTags.colors))
                    worldRows(tag)
                }
                Text("Alias").font(.caption).foregroundStyle(.secondary)
                Text(metadata.aliases.prefix(20).joined(separator: "\n")).font(.caption).textSelection(.enabled)
            }.padding(20)
        }.background(.background)
    }

    @ViewBuilder private func planetSection(_ system: PlanetSystem) -> some View {
        Divider()
        HStack {
            Text("Planeter").font(.headline)
            Spacer()
            Text(system.featured ? String(localized: "#\(system.rank) av 100 utvalda") : String(localized: "#\(system.rank) av \(model.planetSystems.count.formatted()) kända"))
                .font(.caption).foregroundStyle(.secondary)
        }
        Text(system.reasons.map { localized($0) }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        ForEach(system.planets, id: \.name) { planet in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(planet.name).font(.callout.bold())
                    if planet.temperate && planet.rocky {
                        Text("tempererad stenplanet").font(.caption2).foregroundStyle(Color(red: 0.45, green: 1, blue: 0.6))
                    } else if planet.temperate {
                        Text("tempererad").font(.caption2).foregroundStyle(Color(red: 0.6, green: 0.85, blue: 1))
                    }
                }
                Text(planetDetails(planet)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        Text("Källa: NASA Exoplanet Archive. Urval: de 100 intressantaste systemen inom 100 pc.").font(.caption2).foregroundStyle(.secondary)
    }

    /// Distance and visibility from the focus point; only shown when the focus is not the Sun.
    @ViewBuilder private func focusRows(_ metadata: StarMetadata) -> some View {
        let focus = model.focusPoint
        if !focus.isSun, let distance = model.focusDistance(metadata.index) {
            focusRow(String(localized: "Avstånd \(focus.fromText) (ly)"), distance < 0.01 ? String(localized: "Fokuspunkt") : distance.formatted(.number.precision(.fractionLength(2))))
            focusRow(String(localized: "Synlighet \(focus.fromText)"), distance < 0.01 ? String(localized: "Fokuspunkt (avstånd 0)") : model.focusMagnitude(metadata).map(visibilityDescription) ?? String(localized: "Okänd"))
        }
    }

    private func focusRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(localized(title)).font(.caption).foregroundStyle(.orange)
            Text(value).font(.callout).textSelection(.enabled)
        }
    }

    /// World-building fields from a star pack (affiliation, colony type, homeworld, description).
    @ViewBuilder private func worldRows(_ tag: StarPack.WorldTag) -> some View {
        let rows: [(String, String?)] = [
            ("Hemvärld", tag.homeworld ? String(localized: "Ja") : nil), ("Tillhörighet", tag.affiliation),
            ("Kolonityp", tag.colonyClass.map(worldColonyTitle)), ("Beskrivning", tag.description.map { localized($0) })]
        ForEach(rows.compactMap { row in row.1.map { (row.0, $0) } }, id: \.0) { title, value in
            VStack(alignment: .leading, spacing: 3) {
                Text(localized(title)).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.callout).textSelection(.enabled)
            }
        }
    }

    private func nebulaInspector(_ nebula: Nebula) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Text(nebula.name).font(.title3.bold()); Spacer(); Button { model.selectedNebula = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain) }
                ProvenanceLabel(provenance: .modeled)
                Text("Läge och storlek: källkatalogen nedan. Inre struktur, djup och orientering är modellerade.").font(.caption)
                Button("Flyg till nebulosan") { model.focus(nebula) }
                let note = NebulaNotes.text(for: nebula, notes: model.nebulaNotes)
                Text(note.text).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .help(note.curated ? "" : "Beräknad utifrån typ, storlek och avstånd")
                if !model.focusPoint.isSun {
                    focusRow(String(localized: "Avstånd \(model.focusPoint.fromText) (ly)"), model.focusDistance(nebula).formatted(.number.precision(.fractionLength(0))))
                }
                let rows: [(String, String)] = [
                    ("Typ", nebula.type.title + (nebula.shell ? String(localized: " (sfäriskt skal)") : "")),
                    ("Avstånd från Solen (ly)", "\(nebula.distanceLy.formatted(.number.precision(.fractionLength(0)))) ± \(nebula.distanceErrLy.formatted(.number.precision(.fractionLength(0))))"),
                    ("Avståndskälla", nebula.distanceSource),
                ] + (model.nearestHomeworld(nebula).map { [("Närmaste hemvärld", String(localized: "\($0.name), \($0.distanceLy.formatted(.number.precision(.fractionLength(0)))) ljusår"))] } ?? []) + [
                    ("Storlek (ly)", nebula.sizeDescription),
                    ("Storlekskälla", nebula.sizeSource),
                    ("Rektascension / deklination", "\(nebula.raDeg.formatted(.number.precision(.fractionLength(3))))° / \(nebula.decDeg.formatted(.number.precision(.fractionLength(3))))°"),
                    ("Katalog-id", nebula.id)]
                ForEach(rows, id: \.0) { title, value in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(localized(title)).font(.caption).foregroundStyle(.secondary)
                        Text(value).font(.callout).textSelection(.enabled)
                    }
                }
                if !nebula.distanceReliable { Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow) }
                Text("Alias").font(.caption).foregroundStyle(.secondary)
                Text(nebula.aliases.joined(separator: "\n")).font(.caption).textSelection(.enabled)
                Text("Djup och orientering är okända och modellerade; den inre strukturen är procedurell.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }.background(.background)
    }
}

extension NebulaKind {
    var labelColor: Color {
        switch self {
        case .emission: Color(red: 1.0, green: 0.5, blue: 0.6)
        case .reflection: Color(red: 0.55, green: 0.7, blue: 1.0)
        case .dark: Color(red: 0.8, green: 0.65, blue: 0.45)
        case .planetary: Color(red: 0.4, green: 0.95, blue: 0.8)
        case .snr: Color(red: 0.85, green: 0.6, blue: 1.0)
        }
    }
}

extension Nebula {
    var sizeDescription: String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
        return String(localized: "\(sizeLy[0].formatted(format)) × \(sizeLy[1].formatted(format)) ljusår")
    }
}

extension AppModel {
    var visibleNebulaCount: Int { nebulae.reduce(0) { $0 + (nebulaFilter.includes($1) ? 1 : 0) } }
}

func planetDetails(_ planet: PlanetSystem.Planet) -> String {
    let short = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...3))
    var parts: [String] = []
    if let r = planet.radiusEarth { parts.append("\(r.formatted(short)) R⊕") }
    if let m = planet.massEarth { parts.append("\(m.formatted(short)) M⊕") }
    if let a = planet.semiMajorAxisAu { parts.append(String(localized: "\(a.formatted(short)) AE")) }
    if let p = planet.periodDays { parts.append(p < 1000 ? "\(p.formatted(short)) d" : String(localized: "\((p / 365.25).formatted(short)) år")) }
    if let s = planet.insolationEarth { parts.append(String(localized: "\(s.formatted(short))× Jordens instrålning")) }
    if let t = planet.eqTempK { parts.append("\(Int(t)) K") }
    parts.append("\(planet.method)\(planet.year.map { ", \($0)" } ?? "")")
    return parts.joined(separator: " · ")
}

/// Faintest stars a human eye sees under a dark sky (V ≈ 6).
let nakedEyeMagnitude: Float = 6

/// The magnitude slider with a notch at the naked-eye limit: values near 6 snap to it, and a tick marks the spot.
struct MagnitudeSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>

    var body: some View {
        Slider(value: Binding(get: { value }, set: { value = abs($0 - nakedEyeMagnitude) < snap ? nakedEyeMagnitude : $0 }),
               in: range)
            .overlay(alignment: .topLeading) {
                GeometryReader { geometry in
                    // The track runs inside the knob's half-width on either side.
                    let inset: CGFloat = 10
                    let fraction = CGFloat((nakedEyeMagnitude - range.lowerBound) / max(range.upperBound - range.lowerBound, 0.01))
                    Image(systemName: "eye").font(.system(size: 8)).foregroundStyle(.secondary)
                        .position(x: inset + fraction * (geometry.size.width - 2 * inset), y: geometry.size.height + 5)
                        .help("Blotta ögats gräns (magnitud 6)")
                }
            }
            .padding(.bottom, 8)
            .accessibilityHint("Magnitud 6 är gränsen för blotta ögat")
    }

    /// About 1.5 % of the range, so the notch is easy to hit without blocking nearby values.
    private var snap: Float { (range.upperBound - range.lowerBound) * 0.015 }
}

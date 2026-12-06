import SwiftUI

@main
struct GalaxySimulatorApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(.dark)
                .task { await model.load() }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Återställ kamera") { model.reset() }.keyboardShortcut("0")
                Toggle("Visa namn", isOn: $model.labelsEnabled).keyboardShortcut("l")
                Toggle("Visa nebulosor", isOn: $model.nebulaFilter.enabled).keyboardShortcut("n", modifiers: [.command, .shift])
                Toggle("Visa stjärninformation", isOn: $model.showInspector).keyboardShortcut("i")
            }
        }
    }
}

struct ContentView: View {
    @Bindable var model: AppModel
    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 275)
            ZStack(alignment: .bottomLeading) {
                MetalScene(model: model)
                GeometryReader { geometry in
                    TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !model.labelsEnabled && model.selected == nil && model.selectedNebula == nil)) { _ in
                        Canvas { context, size in
                            for label in sceneLabels(model: model, size: size) {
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
                            if let distance = Double(hovered.fields["distance_ly"] ?? "") {
                                Text("\(distance.formatted(.number.precision(.fractionLength(1)))) ljusår från solen")
                            }
                            if hovered.fields["distance_reliable"] == "0" {
                                Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow)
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
                            Text("\(nebula.distanceLy.formatted(.number.precision(.fractionLength(0)))) ljusår från solen")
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
                    Text("Dra: rotera · Skift-dra: panorera · Rulla/nyp: zooma · Klicka: välj")
                        .foregroundStyle(.secondary)
                }.font(.caption).padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(16)
                if model.loading { ProgressView("Laddar stjärnkatalog…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                if let error = model.error {
                    VStack { Image(systemName: "exclamationmark.triangle"); Text(error).textSelection(.enabled) }
                        .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if model.showInspector, let selected = model.selected { inspector(selected).frame(width: 300) }
            else if model.showInspector, let nebula = model.selectedNebula { nebulaInspector(nebula).frame(width: 300) }
        }
        .onChange(of: model.query) { model.search() }
        .onChange(of: model.filter.maxDistance) { model.refreshCount() }
        .onChange(of: model.filter.maxMagnitude) { model.refreshCount() }
        .onChange(of: model.filter.reliableOnly) { model.refreshCount() }
        .onChange(of: model.filter.names) { model.refreshCount() }
        .onChange(of: model.labelsEnabled) { model.hover(nil) }
        .onChange(of: model.nebulaFilter) { model.hover(nil) }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading) {
                    Text("Galaxy Simulator").font(.title2.bold())
                    Text("Gaia DR3 · lokal stjärnkarta").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Sök namn, HIP, HD, Gaia, nebulosa…", text: $model.query)
                        .textFieldStyle(.roundedBorder).onSubmit {
                            if let nebula = model.nebulaResults.first { model.focus(nebula) }
                            else if let first = model.results.first { model.focus(first) }
                        }
                    ForEach(model.nebulaResults) { nebula in
                        Button { model.focus(nebula) } label: {
                            VStack(alignment: .leading) {
                                Text(nebula.name).lineLimit(2)
                                Text("\(nebula.type.title) · \(nebula.distanceLy.formatted(.number.precision(.fractionLength(0)))) ljusår")
                                    .font(.caption).foregroundStyle(nebula.type.labelColor)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).padding(.vertical, 4)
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
                    }
                }
                VStack(alignment: .leading) {
                    Text("Max avstånd: \(Int(model.filter.maxDistance).formatted()) ly")
                    Slider(value: $model.filter.maxDistance, in: 0...model.catalogMaxDistance)
                    Text("Max magnitud: \(model.filter.maxMagnitude.formatted(.number.precision(.fractionLength(1))))")
                    Slider(value: $model.filter.maxMagnitude, in: -3...model.catalogMaxMagnitude)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Endast pålitliga avstånd", isOn: $model.filter.reliableOnly)
                    Toggle("Jordsynlighet", isOn: $model.filter.earthBrightness)
                    Toggle("Visa namn", isOn: $model.labelsEnabled)
                    Picker("Urval", selection: $model.filter.names) {
                        Text("Alla stjärnor").tag(0)
                        Text("Namngivna").tag(1)
                        Text("Trivialnamn").tag(2)
                    }
                }
                Button("Återställ kamera") { model.reset() }
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Nebulosor", isOn: $model.nebulaFilter.enabled).font(.headline)
                    ForEach(NebulaKind.allCases, id: \.self) { kind in
                        Toggle(isOn: Binding(get: { model.nebulaFilter.kinds.contains(kind) },
                                             set: { if $0 { model.nebulaFilter.kinds.insert(kind) } else { model.nebulaFilter.kinds.remove(kind) } })) {
                            HStack(spacing: 6) {
                                Circle().fill(kind.labelColor).frame(width: 8, height: 8)
                                Text("\(kind.pluralTitle) (\(model.nebulae.filter { $0.type == kind }.count))")
                            }
                        }
                    }.disabled(!model.nebulaFilter.enabled)
                    Text("Förstärkning: \(model.nebulaFilter.brightness.formatted(.number.precision(.fractionLength(2))))×")
                    Slider(value: $model.nebulaFilter.brightness, in: 0.02...1).disabled(!model.nebulaFilter.enabled)
                    Text("Nebulosor är kraftigt förstärkta för att synas. Storlek och form är fysiska (ljusår), men inre struktur och orientering är påhittade.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let error = model.nebulaError { Text(error).font(.caption).foregroundStyle(.yellow) }
                }
                Divider()
                Text("\(model.stars.count.formatted()) katalogposter\n\(model.gpuName)\nMetal-rendering · lokal katalog")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Jordsynlighet använder katalogens magnitud från jorden, inte ljusstyrka från kamerans position.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }.background(.background)
    }

    private func inspector(_ metadata: StarMetadata) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Text(metadata.name).font(.title3.bold()); Spacer(); Button { model.selected = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain) }
                Button("Flyg till stjärnan") { model.focus(metadata) }
                ForEach([("catalog_name", "Katalog"), ("source_type", "Källa"), ("layer", "Lager"), ("spectral_class", "Spektralklass"),
                         ("constellation", "Stjärnbild"), ("distance_ly", "Avstånd (ly)"), ("distance_quality", "Avståndskvalitet"),
                         ("distance_source", "Avståndskälla"), ("apparent_magnitude", "Magnitud från jorden"),
                         ("mass_solar", "Massa (solmassor)"), ("mass_source", "Massakälla"),
                         ("luminosity_solar", "Luminositet (solluminositeter)"), ("luminosity_source", "Luminositetskälla"),
                         ("spectral_class_source", "Spektralkälla")], id: \.0) { key, title in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.caption).foregroundStyle(.secondary)
                        Text(metadata.fields[key] ?? "Okänd").font(.callout).textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Synlig från").font(.caption).foregroundStyle(.secondary)
                    Text(metadata.visibleFromDescription ?? "Ingen hemvärld (svagare än 6,5 mag)")
                        .font(.callout).textSelection(.enabled)
                }
                if metadata.fields["distance_reliable"] == "0" { Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow) }
                Text("Alias").font(.caption).foregroundStyle(.secondary)
                Text(metadata.aliases.prefix(20).joined(separator: "\n")).font(.caption).textSelection(.enabled)
            }.padding(20)
        }.background(.background)
    }

    private func nebulaInspector(_ nebula: Nebula) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Text(nebula.name).font(.title3.bold()); Spacer(); Button { model.selectedNebula = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain) }
                Button("Flyg till nebulosan") { model.focus(nebula) }
                let rows: [(String, String)] = [
                    ("Typ", nebula.type.title + (nebula.shell ? " (sfäriskt skal)" : "")),
                    ("Avstånd (ly)", "\(nebula.distanceLy.formatted(.number.precision(.fractionLength(0)))) ± \(nebula.distanceErrLy.formatted(.number.precision(.fractionLength(0))))"),
                    ("Avståndskälla", nebula.distanceSource),
                    ("Storlek (ly)", nebula.sizeDescription),
                    ("Storlekskälla", nebula.sizeSource),
                    ("Rektascension / deklination", "\(nebula.raDeg.formatted(.number.precision(.fractionLength(3))))° / \(nebula.decDeg.formatted(.number.precision(.fractionLength(3))))°"),
                    ("Katalog-id", nebula.id)]
                ForEach(rows, id: \.0) { title, value in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.caption).foregroundStyle(.secondary)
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
        return "\(sizeLy[0].formatted(format)) × \(sizeLy[1].formatted(format)) ljusår"
    }
}

extension AppModel {
    var visibleNebulaCount: Int { nebulae.reduce(0) { $0 + (nebulaFilter.includes($1) ? 1 : 0) } }
}

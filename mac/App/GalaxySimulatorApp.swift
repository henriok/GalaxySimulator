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
                    TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !model.labelsEnabled && model.selected == nil)) { _ in
                        Canvas { context, size in
                            var occupied: [CGRect] = []
                            let selectedName = model.namedStars.first { $0.index == model.selected?.index }
                            let names = (selectedName.map { [$0] } ?? []) + model.namedStars.filter { $0.index != selectedName?.index }
                            for metadata in names where model.labelsEnabled || metadata.index == model.selected?.index {
                                let star = model.stars[metadata.index]
                                guard model.filter.includes(star), let point = model.camera.project(scenePosition(star), size: size) else { continue }
                                let name = model.filter.names == 2 ? metadata.fields["common_name"] ?? metadata.name : metadata.name
                                let text = Text(name).font(.system(size: 11)).foregroundStyle(metadata.index == model.selected?.index ? .yellow : .white.opacity(0.75))
                                let resolved = context.resolve(text), measured = resolved.measure(in: size)
                                let rect = CGRect(x: point.x + 7, y: point.y - 7, width: measured.width + 5, height: measured.height + 4)
                                guard !occupied.contains(where: { $0.intersects(rect) }) else { continue }
                                context.draw(resolved, at: rect.origin, anchor: .topLeading)
                                occupied.append(rect)
                                if occupied.count >= 120 { break }
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }.allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(model.visibleCount.formatted()) stjärnor · \(Int(model.fps)) fps").monospacedDigit()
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
        }
        .onChange(of: model.query) { model.search() }
        .onChange(of: model.filter.maxDistance) { model.refreshCount() }
        .onChange(of: model.filter.maxMagnitude) { model.refreshCount() }
        .onChange(of: model.filter.reliableOnly) { model.refreshCount() }
        .onChange(of: model.filter.names) { model.refreshCount() }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading) {
                    Text("Galaxy Simulator").font(.title2.bold())
                    Text("Gaia DR3 · lokal stjärnkarta").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Sök namn, HIP, HD, Gaia…", text: $model.query)
                        .textFieldStyle(.roundedBorder).onSubmit { if let first = model.results.first { model.focus(first) } }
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
                Text("\(model.stars.count.formatted()) katalogposter\n\(model.gpuName)\nMetal · offline")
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
                ForEach([("catalog_name", "Katalog"), ("source_type", "Källa"), ("spectral_class", "Spektralklass"),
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
                if metadata.fields["distance_reliable"] == "0" { Label("Osäkert avstånd", systemImage: "exclamationmark.triangle").foregroundStyle(.yellow) }
                Text("Alias").font(.caption).foregroundStyle(.secondary)
                Text(metadata.aliases.prefix(20).joined(separator: "\n")).font(.caption).textSelection(.enabled)
            }.padding(20)
        }.background(.background)
    }
}

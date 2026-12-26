import SwiftUI

/// "Om data och källor": licences and the attributions the catalog sources require (Gaia, NASA, CDS).
struct DataSourcesView: View {
    let source: CatalogStore.Resolved?
    let starCount: Int

    private struct Credit: Identifiable {
        let id: String
        let use: String
        let text: String
        let link: URL
    }

    private let credits: [Credit] = [
        Credit(id: "ESA Gaia DR4", use: "Positioner, parallaxer, fotometri och astrofysiska parametrar",
               text: "This work has made use of data from the European Space Agency (ESA) mission Gaia (https://www.cosmos.esa.int/gaia), processed by the Gaia Data Processing and Analysis Consortium (DPAC, https://www.cosmos.esa.int/web/gaia/dpac/consortium). Funding for the DPAC has been provided by national institutions, in particular the institutions participating in the Gaia Multilateral Agreement. Gaia data are available under CC BY-SA 3.0 IGO.",
               link: URL(string: "https://www.cosmos.esa.int/gaia")!),
        Credit(id: "NASA Exoplanet Archive", use: "Kända exoplaneter (pscomppars)",
               text: "This research has made use of the NASA Exoplanet Archive, which is operated by the California Institute of Technology, under contract with the National Aeronautics and Space Administration under the Exoplanet Exploration Program.",
               link: URL(string: "https://exoplanetarchive.ipac.caltech.edu")!),
        Credit(id: "SIMBAD (CDS, Strasbourg)", use: "Namn, identifierare och kompletterande stjärnor",
               text: "This research has made use of the SIMBAD database, operated at CDS, Strasbourg, France.",
               link: URL(string: "https://simbad.cds.unistra.fr")!),
        Credit(id: "VizieR (CDS) – nebulosakataloger", use: "Nebulosor: avstånd och storlekar",
               text: "Zucker et al. 2020 (molnavstånd), González-Santamaría et al. 2021 och Chornay & Walton 2021 (planetariska nebulosor), Ranasinghe & Leahy 2022 och Green 2019 (supernovarester), Foster & Brunt 2015 och Sharpless 1959 (HII-regioner), samt maserparallaxer (VLBA/VERA) och Gaia-hopavstånd (Kuhn et al. 2019/2021). This research has made use of the VizieR catalogue access tool, CDS, Strasbourg, France.",
               link: URL(string: "https://vizier.cds.unistra.fr")!),
        Credit(id: "HYG Database v4.1", use: "Ljusa Hipparcos-stjärnor i stjärnpaketet ”Synligt för blotta ögat”",
               text: "HYG Database by David Nash (astronexus), combining the Hipparcos, Yale Bright Star and Gliese catalogues; CC BY-SA 4.0.",
               link: URL(string: "https://codeberg.org/astronexus/hyg")!),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Om data och källor").font(.title2.bold())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Aktiv katalog").font(.headline)
                    Text(catalogDescription).foregroundStyle(.secondary).textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Licenser").font(.headline)
                    Text("Programkoden är licensierad under MIT-licensen. Den härledda stjärnkatalogen (stjärnor, metadata, nebulosor och planeter) är licensierad under CC BY-SA 4.0, © 2026 Henrik Wannheden, med källornas villkor nedan. Den som sprider eller bearbetar katalogen ska behålla tillskrivningarna och använda samma licens.")
                    Link("Creative Commons BY-SA 4.0", destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!)
                    Text("Koïnon-namn, platser och världsbygge omfattas inte av licenserna. Alla rättigheter förbehålls.")
                        .foregroundStyle(.secondary)
                }
                Divider()
                ForEach(credits) { credit in
                    VStack(alignment: .leading, spacing: 4) {
                        Link(localized(credit.id), destination: credit.link).font(.headline)
                        Text(localized(credit.use)).font(.callout).foregroundStyle(.secondary)
                        Text(localized(credit.text)).font(.caption).textSelection(.enabled)
                    }
                }
                Divider()
                Text("Planeter utan kända data genereras procedurellt från stjärnans egenskaper och är påhittade. Nebulosornas inre struktur och orientering är också modellerade.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 520, idealWidth: 600, minHeight: 480, idealHeight: 640)
    }

    private var catalogDescription: String {
        let count = String(localized: "\(starCount.formatted()) stjärnor")
        guard let source else { return count }
        let origin: String = switch source.source {
        case .bundled: String(localized: "Medföljande startkatalog")
        case .installed: String(localized: "Nedladdad katalog")
        case .launchArgument: String(localized: "Lokal katalogmapp")
        }
        return "\(origin.prefix(1).uppercased() + origin.dropFirst()) \(source.version ?? "") · \(count)"
    }
}

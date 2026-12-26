import PlanetCore
import SwiftUI

struct HelpStarPage: View {
    var body: some View {
        HelpHeading(text: "Stjärnan på nära håll")
        HelpParagraph("Klicka på stjärnan i systemvyn och välj **Zooma in till …**, eller dubbelklicka på den. Då ser du stjärnans yta. Hur den ser ut beror på temperatur och storlek. Sollika stjärnor har granulation och fläckar, svala röda dvärgar har stora fläckar och kraftiga utbrott, och heta stjärnor saknar konvektion i de yttre lagren och har därför en jämn yta.")
        HelpImage(id: "star", caption: "Solen i filmisk stil. Panelen förklarar granulation, solfläckar, differentiell rotation, utbrott, protuberanser och korona.")
        HelpSubheading(text: "Filmisk och realistisk stil")
        HelpParagraph("**Filmisk** överdriver plasma och utbrott för dramatikens skull. **Realistisk** liknar en teleskopbild med randfördunkling, granulation och fläckar. Valet sparas.")
        HelpImage(id: "star-realistic", caption: "Solen i realistisk stil.")
        HelpKeyTable(rows: [
            ("Dra", "Rotera runt stjärnan"),
            ("Rulla", "Zooma; ut förbi gränsen för att gå tillbaka till systemet"),
            ("Esc", "Tillbaka till systemet"),
        ])
        HelpNote("Mönstret är typiskt för stjärnans temperatur och storlek, men det är inte observerat. Fläckar och utbrott slumpas fram ur stjärnans namn, och rotation och utbrott är kraftigt uppsnabbade.")
    }
}

struct HelpVariablesPage: View {
    var body: some View {
        HelpHeading(text: "Variabla stjärnor")
        HelpParagraph("Ett antal kända variabla stjärnor ändrar ljusstyrka med sin verkliga period och amplitud. Panelen visar typen, perioden, amplituden och en ljuskurva där en gul punkt markerar fasen just nu. En period spelas upp på några sekunder.")
        HelpImage(id: "star-variable", caption: "Delta Cephei, prototypen för cepheiderna, på nära håll.")
        VStack(alignment: .leading, spacing: 10) {
            ForEach([StarVariability.Kind.cepheid, .rrLyrae, .mira, .semiRegular, .eclipsing], id: \.self) { kind in
                HelpTerm(title: StarFeatures.title(kind), text: StarFeatures.explanation(kind), color: .orange)
            }
        }
        HelpParagraph("Cepheiderna är viktiga i astronomin. Deras period hänger ihop med deras verkliga ljusstyrka, och därför kan man mäta avstånd med dem.")
    }
}

struct HelpBlackHolesPage: View {
    var body: some View {
        HelpHeading(text: "Svarta hål")
        HelpParagraph("Stjärnpaketet **Svarta hål inom 5 kpc** innehåller Gaias vilande svarta hål och ett antal klassiska röntgendubbelstjärnor. Varje system visas med den synliga följeslagaren, eftersom det svarta hålet självt inte sänder ut något ljus. Öppna systemet så ritas hålet bredvid följeslagaren.")
        HelpImage(id: "blackhole", caption: "Cyg X-1: ett svart hål på cirka 21 solmassor drar gas från en blå superjätte till en het ackretionsskiva.")
        HelpParagraph("I en **röntgendubbelstjärna** drar hålet gas från följeslagaren. Gasen bildar en ackretionsskiva som är ljusare och blåare på den sida som rör sig mot dig. Ett **vilande** svart hål sväljer nästan ingen gas och syns bara genom att det böjer ljuset bakom sig och drar följeslagaren i bana. Gaia hittade dem genom att stjärnan vinglar på himlen.")
        HelpImage(id: "blackhole-dormant", caption: "Gaia BH3, det tyngsta kända stjärnmasse-svarta hålet i Vintergatans närhet. Ljuset från bakgrunden böjs runt skuggan.")
        HelpParagraph("Med **Visa ackretionsskiva** och **Visa följeslagare** slår du av och på delarna. Panelen visar hålets massa, Schwarzschildradie, omloppsperiod, excentricitet och avstånd mellan kropparna.")
        HelpNote("Skuggan, fotonringen och linsningen är beräknade: ljusstrålarna följs genom Schwarzschild-metriken. Avstånd, storlekar och de snabba omloppen är inte skalenliga.")
    }
}

struct HelpTimePage: View {
    var body: some View {
        HelpHeading(text: "Tiden")
        HelpParagraph("I system-, planet-, yt- och stjärnvyerna går tiden. Planeterna rör sig i sina banor, planeterna roterar, stjärnan går upp och ner på ytan och variabla stjärnor pulserar. Tidsrutan nere till vänster har en paus­knapp (eller mellanslag), en hastighetsväljare från 1 minut till 1 år per sekund, och hur mycket tid som har gått.")
        HelpParagraph("Varje nivå har en egen hastighet som minns när du kommer tillbaka: en vecka per sekund i systemet, en timme per sekund på planeten och en minut per sekund på ytan.")
    }
}

struct HelpFilesPage: View {
    var body: some View {
        HelpHeading(text: "Exportera och öppna system")
        HelpParagraph("**Arkiv › Exportera stjärnsystem…** (⇧⌘E) sparar systemet du tittar på som en .planetsystem-fil. Det är samma format som PlanetGen öppnar och redigerar. Filen innehåller stjärnan och varje planet och måne med exakt det utseende som appen ritar.")
        HelpParagraph("**Arkiv › Öppna stjärnsystem…**, en dubbelklickad .planetsystem-fil eller en fil som dras till appens ikon läggs i appens mapp för egna system. Filen ersätter då det system som appen visade för samma stjärna, oavsett om det var kartlagt, känt eller påhittat. Så kan du till exempel ge en stjärna egna planeter i PlanetGen och sedan besöka dem här.")
        HelpParagraph("Stjärnpaket (.gspack) öppnas på samma sätt, se Stjärnkataloger och bibliotek.")
    }
}

struct HelpShortcutsPage: View {
    var body: some View {
        HelpHeading(text: "Kortkommandon")
        HelpSubheading(text: "Menyer")
        HelpKeyTable(rows: [
            ("⌘?", "Den här hjälpen"),
            ("⇧⌘B", "Stjärnbibliotek"),
            ("⇧⌘E", "Exportera stjärnsystem"),
            ("⌘0", "Återställ kamera"),
            ("⌘L", "Visa namn"),
            ("⇧⌘N", "Visa nebulosor"),
            ("⇧⌘P", "Visa planetsystem"),
            ("⌘I", "Visa stjärninformation"),
            ("⇧⌘S", "Visa den valda stjärnans system (Solsystemet om ingen är vald)"),
            ("⌘↑", "Upp en nivå"),
        ])
        HelpSubheading(text: "I vyerna")
        HelpKeyTable(rows: [
            ("Dra", "Rotera, eller titta runt på ytan"),
            ("Skift-dra / högerdra", "Panorera (galax och system)"),
            ("Rulla / nyp", "Zooma; förbi gränserna byter nivå"),
            ("Klicka", "Välj"),
            ("Dubbelklicka", "Åk dit"),
            ("Esc", "Tillbaka en nivå"),
            ("Mellanslag", "Pausa eller starta tiden"),
        ])
    }
}

struct HelpDataPage: View {
    var body: some View {
        HelpHeading(text: "Data och källor")
        HelpParagraph("Stjärnornas positioner, parallaxer, färger och fysiska parametrar kommer från **ESA Gaia DR4**. Namn och beteckningar kommer från **SIMBAD** (CDS, Strasbourg), kända exoplaneter från **NASA Exoplanet Archive**, nebulosornas avstånd och storlekar från kataloger i **VizieR**, och de ljusa stjärnorna i paketet för blotta ögat från **HYG-databasen**.")
        HelpParagraph("**Om data och källor…** i appmenyn visar den aktiva katalogen, licenserna och de tillskrivningar som källorna kräver. Programkoden är licensierad under MIT och den härledda katalogen under CC BY-SA 4.0.")
        HelpSubheading(text: "Vad är verkligt?")
        VStack(alignment: .leading, spacing: 10) {
            ProvenanceLabel(provenance: .observed)
            HelpParagraph("Observerat betyder att objektet finns i en observationskatalog, till exempel Gaia, SIMBAD eller NASA Exoplanet Archive. Det betyder inte att varje storhet är direkt uppmätt: massa, avstånd och temperatur kan vara härledda. Panelen visar tillgängliga källor.")
            ProvenanceLabel(provenance: .modeled)
            HelpParagraph("Modellerat betyder en beräknad eller författad visualisering. PlanetKit ritar stjärnytor, nebulosor och kända specialobjekt med fysikaliska modeller och förinställningar. Planeternas ytor och moln är inte fotografier. En .planetsystem-fil kan innehålla både verkliga och påhittade objekt; filformatet bevisar inte deras ursprung.")
            ProvenanceLabel(provenance: .invented)
            HelpParagraph("Påhittat betyder att PlanetForge har skapat världar utan observationsdata för planeterna. Värdstjärnan kan ändå vara verklig. Märkningen av planetdata och visualisering hålls därför åtskild, och samma stjärna ger alltid samma genererade system.")
        }
    }
}

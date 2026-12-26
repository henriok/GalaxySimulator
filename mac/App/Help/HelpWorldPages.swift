import SwiftUI

struct HelpSystemPage: View {
    var body: some View {
        HelpHeading(text: "Stjärnsystemet")
        HelpParagraph("Systemvyn visar en stjärna med sina planeter i bana, deras månar och eventuella bälten och stoftskivor. Du öppnar den genom att dubbelklicka på en stjärna i galaxen, med **Visa stjärnsystemet** (⇧⌘S) eller med **Visa Solsystemet** i menyn Innehåll.")
        HelpImage(id: "system", caption: "Solsystemet med omloppsbanor. Panelen till höger listar planeterna med FAB-kod, och bältena står under stjärnans data.")
        HelpNote("Systemvyn är **ej skalenlig**. Avstånden är logaritmiskt komprimerade så att både inre och yttre planeter får plats, och planeter och stjärna är kraftigt förstorade. Ordningen och de relativa omloppstiderna stämmer.")
        HelpSubheading(text: "Styrning")
        HelpKeyTable(rows: [
            ("Dra", "Rotera"),
            ("Skift-dra / högerdra", "Panorera"),
            ("Rulla", "Zooma; zooma ut förbi gränsen för att gå tillbaka till galaxen"),
            ("Klicka", "Välj en planet, stjärnan eller en bakgrundsstjärna"),
            ("Dubbelklicka", "Åk till planeten (eller stjärnan)"),
            ("Esc / ⌘↑", "Upp en nivå"),
            ("Mellanslag", "Pausa eller starta tiden"),
        ])
        HelpImage(id: "system-planet", caption: "Jorden vald: typ, FAB-kod, beskrivning, bana, storlek, massa, rotation, temperatur och månar.")
        HelpSubheading(text: "Livszonen")
        HelpParagraph("**Visa livszon** ritar det område där en planet med jordlik atmosfär kan ha flytande vatten på ytan, beräknat ur stjärnans temperatur och luminositet (Kopparapu m.fl. 2014). Det mörkare gröna bandet är den konservativa zonen och det ljusare är den optimistiska marginalen. Panelen listar då bara planeterna i zonen.")
        HelpImage(id: "system-hz", caption: "TRAPPIST-1 med livszonen påslagen: fyra av sju planeter ligger i eller vid zonen.")
        HelpSubheading(text: "Bälten och stoftskivor")
        HelpParagraph("Solsystemet har asteroidbältet och Kuiperbältet. Ett antal andra stjärnor har uppmätta stoftskivor, till exempel Epsilon Eridani, Fomalhaut, Vega och Beta Pictoris. **Visa bälten och stoftskivor** slår av och på dem.")
        HelpParagraph("Påhittade system får bälten och månar efter samma regler som astronomerna tror styr dem: ett asteroidbälte innanför den första gasjätten bortom snölinjen, ett Kuiperbälte utanför den yttersta planeten och ibland en stoftskiva kring unga, heta stjärnor. Jättarna får en handfull stora månar, och en stenplanet eller dvärgplanet kan ha en stor måne från en jättekollision, som Månen eller Charon. Planeter nära sin stjärna har inga månar, eftersom tidvattnet har tagit dem.")
        HelpImage(id: "system-belts", caption: "Epsilon Eridani med sitt inre asteroidbälte och sitt yttre isbälte.")
        HelpSubheading(text: "Tre sorters system")
        VStack(alignment: .leading, spacing: 10) {
            HelpTerm(title: "Kartlagda system", text: "Solsystemet och system du själv har lagt till. Allt om planeterna kommer från en .planetsystem-fil: kontinenter, bergskedjor, stormar och ringar.", color: .green)
            HelpTerm(title: "Kända exoplanetsystem", text: "Alla planetsystem i NASA Exoplanet Archive vars stjärna finns i katalogen, drygt 1 100 system. Banor, radier och massor är uppmätta; utseendet härleds ur radie och temperatur.", color: .blue)
            HelpTerm(title: "Påhittade system", text: "Alla andra stjärnor. PlanetForge skapar ett system ur stjärnans temperatur, massa och luminositet, och samma stjärna ger alltid samma system. Panelen märker dem med orange text.", color: .orange)
        }
        HelpImage(id: "system-forged", caption: "Altair har inga kända planeter, så systemet är påhittat av PlanetForge.")
        HelpParagraph("Kring en stjärna med kända planeter hittar appen aldrig på några egna, för att inte motsäga observationerna.")
    }
}

struct HelpPlanetsPage: View {
    var body: some View {
        HelpHeading(text: "Planeter och FAB-koder")
        HelpParagraph("Varje planet har en typ (stenplanet, gasjätte, isjätte eller dvärgplanet) och en **FAB-kod** på tre bokstäver som sammanfattar vad det är för värld. Jorden är **FAC**: en terran med land och hav (F), en luftlik atmosfär (A) och en jordlik biosfär (C).")
        HelpSubheading(text: "F – fysisk typ")
        letterGrid("ABCDEFGHIJKLQRSTUVW") { Planet.fabPhysicalTitle($0) }
        HelpSubheading(text: "A – atmosfär")
        letterGrid("ABCDEFG") { Planet.fabAtmosphereTitle($0) }
        HelpSubheading(text: "B – biologi")
        letterGrid("ABCDEG") { Planet.fabBiologyTitle($0) }
        HelpSubheading(text: "Planetpanelen")
        HelpParagraph("Panelen visar avståndet till stjärnan i astronomiska enheter (AE), omloppstid, radie och massa jämfört med Jorden, excentricitet, axellutning, rotation (baklänges när den är negativ), jämviktstemperatur, om planeten ligger i livszonen och ett urval av månarna. För kartlagda planeter finns också **Rymdskeppets kartläggning**: namngivna kontinenter, bergskedjor, biomer, polarisar, stormar och ringar.")
        HelpNote("Jämviktstemperaturen är den temperatur planeten får av stjärnljuset utan växthuseffekt. En brun dvärg eller ung gasjätte kan vara mycket varmare än så tack vare egen inre värme.")
    }

    private func letterGrid(_ letters: String, _ title: @escaping (Character) -> String) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(letters), id: \.self) { letter in
                HStack(spacing: 8) {
                    Text(String(letter)).font(.callout.monospaced().bold()).foregroundStyle(.orange).frame(width: 18)
                    Text(title(letter)).font(.callout)
                }
            }
        }
    }
}

struct HelpPlanetViewPage: View {
    var body: some View {
        HelpHeading(text: "Planetvyn")
        HelpParagraph("Dubbelklicka på en planet i systemvyn, eller använd **Zooma in till …** i panelen, för att se planeten som en glob. Stjärnans ljus faller från rätt håll, och på nattsidan lyser städer på bebodda världar. Moln, atmosfärens blå rand, polarisar, ringar och gasjättarnas band och stormar ritas ur planetens beskrivning.")
        HelpImage(id: "planet", caption: "Jorden med kontinenter, moln och atmosfär.")
        HelpImage(id: "planet-giant", caption: "Saturnus med band och ringar. Panelen har månar och en anteckning om ringarna.")
        HelpKeyTable(rows: [
            ("Dra", "Vrid planeten (långsammare nära ytan)"),
            ("Rulla", "Zooma; rulla ända in för att landa på ytan, och ut för att gå tillbaka"),
            ("Dubbelklicka", "Landa på den punkten"),
            ("Klicka på en stjärna", "Information om bakgrundsstjärnan"),
        ])
        HelpParagraph("**Stå på ytan** i panelen landar direkt. Det går på planeter med fast yta eller atmosfär.")
        HelpNote("Ytan ritas ur en beskrivning av kontinenter, bergskedjor och biomer, inte ur fotografier. Höjder är överdrivna så att de syns.")
    }
}

struct HelpSurfacePage: View {
    var body: some View {
        HelpHeading(text: "På ytan")
        HelpParagraph("På ytan står du på planeten och ser landskapet, horisonten och himlen. Stjärnan går upp och ner i takt med planetens rotation, och på natten syns stjärnhimlen som den verkligen ser ut från just den platsen i galaxen, med de stjärnbilder som går att känna igen och de som har förskjutits.")
        HelpImage(id: "surface", caption: "Morgon i Göteborg. Rutan nere till höger visar position, solens höjd och azimut, blickriktning och synfält.")
        HelpKeyTable(rows: [
            ("Dra", "Titta runt"),
            ("Rulla", "Ändra synfältet; rulla ut helt för att lämna ytan"),
            ("Klicka på en stjärna", "Namn, avstånd härifrån och magnitud på den här himlen"),
            ("Esc", "Tillbaka till planetvyn"),
        ])
        HelpParagraph("På Jorden finns knappen **Göteborg** som flyttar dig dit. Snabba upp tiden för att se dygnet gå. Med **Visa stjärnnamn** märks de ljusa stjärnorna.")
        HelpParagraph("Klickar du på en bakgrundsstjärna visas ett kort med avståndet från det här systemet och hur ljus den är härifrån. **Visa stjärnsystemet** åker dit, och **Visa i galaxen** visar stjärnan i galaxvyn.")
    }
}

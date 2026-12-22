import SwiftUI

struct HelpOverviewPage: View {
    let open: (HelpView.Page) -> Void
    var body: some View {
        HelpHeading(text: "Välkommen till Galaxy Simulator")
        HelpParagraph("Galaxy Simulator är en tredimensionell karta över vårt hörn av Vintergatan, byggd på mätningar från ESA:s rymdteleskop Gaia (Data Release 4). Varje punkt är en verklig stjärna på sin uppmätta plats. Du kan flyga mellan stjärnorna, öppna deras planetsystem, zooma in på planeterna och till sist stå på en planetyta och se himlen därifrån.")
        HelpImage(id: "galaxy", caption: "Galaxvyn med namn påslagna. Sidopanelen till vänster har sökning, filter och kataloger.")
        HelpSubheading(text: "Fem nivåer")
        HelpParagraph("Appen har fem nivåer som du rör dig mellan genom att zooma, dubbelklicka eller använda brödsmulorna högst upp (Galax › system › planet › ytan):")
        VStack(alignment: .leading, spacing: 10) {
            HelpTerm(title: "Galaxen", text: "Alla stjärnor i katalogen, nebulosor och markeringar för kända planetsystem.", color: .white)
            HelpTerm(title: "Stjärnsystemet", text: "En stjärna med sina planeter, månar, bälten och livszon, schematiskt och ej skalenligt.", color: .orange)
            HelpTerm(title: "Planeten", text: "En planet som en glob du kan vrida på, med moln, ringar, nattljus och atmosfär.", color: .blue)
            HelpTerm(title: "Ytan", text: "Stå på planeten och se horisonten, stjärnan och natthimlen härifrån.", color: .green)
            HelpTerm(title: "Stjärnan", text: "Stjärnan själv på nära håll: granulation, fläckar, protuberanser och korona.", color: .yellow)
        }
        HelpSubheading(text: "Att komma igång")
        HelpParagraph("1. Dra i galaxvyn för att rotera och rulla för att zooma.\n2. Skriv **Proxima** eller **Sirius** i sökfältet och klicka på träffen: kameran flyger dit.\n3. Klicka **Visa stjärnsystemet** (⇧⌘S) för att öppna systemet.\n4. Dubbelklicka på en planet för att åka dit, och rulla in mot ytan för att landa.\n5. Tryck **Esc** för att gå tillbaka en nivå.")
        HStack {
            Button("Galaxvyn") { open(.galaxy) }
            Button("Stjärnsystemet") { open(.system) }
            Button("Kortkommandon") { open(.shortcuts) }
        }
        HelpNote("Allt som syns är inte uppmätt. Stjärnornas positioner, ljusstyrkor och kända exoplaneter är verkliga data. Utseendet på planeter, stjärnytor och nebulosornas inre struktur är modellerat, och planeter runt stjärnor utan kända planeter är påhittade. Hjälpen och panelerna säger varje gång vad som gäller.")
    }
}

struct HelpGalaxyPage: View {
    var body: some View {
        HelpHeading(text: "Galaxvyn")
        HelpParagraph("Galaxvyn är startvyn. Solen ligger i mitten, och varje punkt är en stjärna på sin verkliga plats i rymden, i ljusår från Solen. Punkternas färg följer stjärnans temperatur (röda svala dvärgar, gula solar, blåvita heta stjärnor) och deras storlek och ljusstyrka följer magnituden.")
        HelpImage(id: "galaxy", caption: "Stjärnor med namn. Statusrutan nere till vänster visar antal stjärnor, nebulosor och bildfrekvens.")
        HelpSubheading(text: "Styrning")
        HelpKeyTable(rows: [
            ("Dra", "Rotera kameran runt fokuspunkten"),
            ("Skift-dra / högerdra", "Panorera"),
            ("Rulla / nyp", "Zooma"),
            ("Klicka", "Välj en stjärna eller nebulosa och visa informationspanelen"),
            ("Dubbelklicka", "Öppna stjärnans system"),
            ("⌘0", "Återställ kameran till Solen"),
        ])
        HelpSubheading(text: "Informationspanelen")
        HelpParagraph("När du väljer en stjärna visas en panel till höger med namn, spektralklass, stjärnbild, avstånd och hur säkert avståndet är, magnitud från Jorden, massa och luminositet, samt varifrån varje värde kommer. Under **Alias** står stjärnans alla beteckningar (HIP, HD, Gaia med flera). ⌘I visar och döljer panelen.")
        HelpImage(id: "galaxy-star", caption: "Sirius vald efter Flyg till stjärnan. Fokuspunkten har flyttats dit, så avstånd och synlighet räknas från Sirius.")
        HelpParagraph("**Flyg till stjärnan** flyger kameran dit och gör stjärnan till fokuspunkt. **Visa stjärnsystemet** öppnar systemet. Har stjärnan inga kända planeter genereras ett påhittat system när du öppnar det (se Planeter och FAB-koder).")
        HelpSubheading(text: "Markeringar")
        VStack(alignment: .leading, spacing: 10) {
            HelpTerm(title: "Grön ring", text: "Ett planetsystem med minst en känd tempererad stenplanet.", color: Color(red: 0.45, green: 1, blue: 0.6))
            HelpTerm(title: "Blå ring", text: "Ett av de 100 intressantaste kända planetsystemen inom 100 parsec.", color: Color(red: 0.6, green: 0.8, blue: 1))
            HelpTerm(title: "Cyan cirkel och pil", text: "Sökträffar. Träffar utanför bilden visas som pilar vid kanten.", color: .cyan)
            HelpTerm(title: "Gul text", text: "Den valda stjärnan eller nebulosan.", color: .yellow)
        }
        HelpParagraph("Planetsystemens ringar slås av och på med **Visa planetsystem** (⇧⌘P). Planetdata visas i panelen även när ringarna är dolda.")
    }
}

struct HelpSearchPage: View {
    var body: some View {
        HelpHeading(text: "Sök och fokuspunkt")
        HelpParagraph("Sökfältet överst i sidopanelen hittar stjärnor på namn (Sirius, Betelgeuse), katalognummer (HIP 71683, HD 10700, Gaia DR4-id) och stjärnbild, och nebulosor på namn eller Messier- och NGC-nummer (M42, NGC 7293). Träffarna listas under fältet och markeras i kartan.")
        HelpImage(id: "galaxy-search", caption: "Sökning på Tau Ceti: träffen listas i sidopanelen och markeras i kartan.")
        HelpParagraph("Klicka på en träff, eller tryck retur för den första, så flyger kameran dit och väljer den. Om stjärnan ligger utanför filtren (för långt bort eller för ljussvag) vidgas filtren så att den syns.")
        HelpParagraph("Rutan **Utökad sökning** visas när du har stjärnkataloger inladdade men avslagna. Då söker appen även i dem.")
        HelpSubheading(text: "Fokuspunkten")
        HelpParagraph("Avstånd och synlighet räknas normalt från Solen. När du flyger till en stjärna blir den fokuspunkt, och då visar panelerna även avståndet därifrån och hur ljus varje stjärna skulle se ut från dess himmel. Med **Synlighet från …** påslagen ritas stjärnorna med den ljusstyrkan, så du ser hur grannskapet ser ut från en annan sol. **Fokus på Solen** återställer.")
    }
}

struct HelpFiltersPage: View {
    var body: some View {
        HelpHeading(text: "Filter och synlighet")
        HelpParagraph("Med filtren i sidopanelen väljer du vilka stjärnor som ritas. Antalet synliga stjärnor står i statusrutan.")
        VStack(alignment: .leading, spacing: 10) {
            HelpTerm(title: "Max avstånd", text: "Döljer stjärnor längre bort än gränsen (ljusår från Solen).")
            HelpTerm(title: "Max magnitud", text: "Döljer stjärnor som är ljussvagare än gränsen sett från Jorden. Lägre tal betyder ljusare; blotta ögat når ungefär magnitud 6.")
            HelpTerm(title: "Jämn täthet (extra gles kärna)", text: "Katalogen är redan glesad: alla stjärnor inom 30 ly och därefter bara de ljusstarkare. Här kan du gallra ännu mer nära Solen. Namngivna stjärnor, stjärnor som syns för blotta ögat och stjärnor med kända planeter behålls alltid.")
            HelpTerm(title: "Endast pålitliga avstånd", text: "Döljer stjärnor vars parallax är för osäker. Osäkra avstånd märks annars med en gul varningstriangel.")
            HelpTerm(title: "Jordsynlighet", text: "Ritar stjärnorna så ljusa som de ser ut från Jorden (eller från fokuspunkten), i stället för efter avståndet till kameran.")
            HelpTerm(title: "Visa namn och Urval", text: "Visar namnen (⌘L). Urvalet väljer alla stjärnor, bara namngivna eller bara de med trivialnamn som Vega och Rigel.")
        }
        HelpNote("Jordsynligheten räknas från stjärnans absoluta magnitud och avståndet till fokuspunkten. Interstellärt stoft längs den nya siktlinjen räknas inte med.")
    }
}

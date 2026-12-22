import SwiftUI

struct HelpNebulaePage: View {
    var body: some View {
        HelpHeading(text: "Nebulosor")
        HelpParagraph("Nebulosor är moln av gas och stoft. De kommer från stjärnpaketen **Nebulosor** (226 nebulosor inom 4 500 ljusår) och **Nebulosor ut till 5 kpc**. När ett sådant paket är inladdat och påslaget visas avsnittet Nebulosor i sidopanelen, och ⇧⌘N slår av och på dem.")
        HelpImage(id: "galaxy-nebula", caption: "Orionnebulosan (M42) vald: typ, avstånd med felmarginal, storlek i ljusår och källorna till värdena.")
        VStack(alignment: .leading, spacing: 10) {
            ForEach(NebulaKind.allCases, id: \.self) { kind in
                HelpTerm(title: kind.pluralTitle, text: Self.text(kind), color: kind.labelColor)
            }
        }
        HelpParagraph("Informationspanelen berättar vad nebulosan är. Ett hundratal kända nebulosor har en egen text, och för de övriga räknar appen fram en utifrån typ, storlek, katalog och avstånd, till exempel hur gammalt en planetarisk nebulosas skal är och när ljuset vi ser lämnade den.")
        HelpParagraph("Rutorna för de olika typerna slår av och på var och en. **Förstärkning** styr hur starkt nebulosorna lyser. De är kraftigt förstärkta, för i verkligheten är de alldeles för ljussvaga för att synas så här.")
        HelpParagraph("Nebulosorna syns också på himlen i system-, planet- och ytvyerna (**Visa nebulosor**), sedda därifrån. Klicka på en för att se vad det är och hur stor den ser ut.")
        HelpNote("Läge, avstånd och storlek i ljusår är uppmätta. Djupet längs siktlinjen, orienteringen och den inre strukturen är okända och därför modellerade.")
    }

    static func text(_ kind: NebulaKind) -> String {
        switch kind {
        case .emission: "Gas som joniseras av heta unga stjärnor och lyser rött av väte, till exempel Orionnebulosan."
        case .reflection: "Stoft som reflekterar ljus från närliggande stjärnor och därför lyser blått, till exempel kring Plejaderna."
        case .dark: "Täta stoftmoln som skymmer ljuset bakom sig, till exempel Kolsäcken."
        case .planetary: "Gasskal som en döende sollik stjärna har stött bort, till exempel Helixnebulosan."
        case .snr: "Resterna efter en supernovaexplosion, till exempel Velaresten."
        }
    }
}

struct HelpPacksPage: View {
    var body: some View {
        HelpHeading(text: "Stjärnkataloger och biblioteket")
        HelpParagraph("Appen har en **grundkatalog** och kan dessutom läsa in **stjärnpaket** (.gspack-filer). Varje paket blir ett lager i sidopanelens avsnitt Stjärnkataloger som du kan slå av och på. En stjärna som finns i flera paket ritas en gång och syns så länge något av dem är påslaget. Panelen **Ingår i** visar vilka kataloger en stjärna kommer från.")
        HelpImage(id: "library", caption: "Stjärnbiblioteket (⇧⌘B) listar de publicerade paketen med storlek, innehåll och version.")
        HelpParagraph("I **Stjärnbiblioteket** hämtar och uppdaterar du paket. Där finns bland annat solgrannskapet inom 100 parsec, alla stjärnor som syns för blotta ögat, röda och vita dvärgar, ljusstarka jättar, Vintergatan ut till 5 000 parsec, nebulosor och svarta hål. Med **Inladdad** väljer du vilka paket som läses in, och i menyn ⋯ kan du ta bort ett paket eller visa det i Finder.")
        HelpParagraph("Du kan också öppna en .gspack-fil med **Öppna fil…**, genom att dubbelklicka på den i Finder eller genom att dra den till appens ikon. Egna paket, med verkliga eller påhittade stjärnor, byggs med verktyget `galaxy-pack` i källkoden. Exempelpaketet *Exempel: påhittade stjärnor* visar hur.")
        HelpSubheading(text: "Stjärnkatalogen")
        HelpParagraph("Appen levereras med en liten startkatalog. Vid start ser den efter om det finns en större katalog att hämta. **Sök efter ny stjärnkatalog…** i appmenyn gör samma sak när du vill.")
    }
}

import Foundation

/// Short Swedish texts about nebulae for the inspector: hand-written notes for well-known objects
/// (Catalog/nebula_notes.json, keyed by nebula id) and a text built from type, size, distance and the
/// discovery catalogue for all others.
enum NebulaNotes {
    private struct File: Decodable { let notes: [String: String] }

    static func load(_ url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        return file.notes
    }

    /// The hand-written note when there is one, otherwise a generated description; `curated` tells them apart.
    static func text(for nebula: Nebula, notes: [String: String]) -> (text: String, curated: Bool) {
        // Short notes (just a name or a location) get the general explanation of what such an object is.
        if let note = notes[nebula.id] { return (note.count < 160 ? note + " " + physics(nebula) : note, true) }
        return ([physics(nebula), catalogue(nebula), light(nebula)].compactMap { $0 }.joined(separator: " "), false)
    }

    private static let years = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...2))

    /// What the object is, with what its size says about it (largest extent in light-years).
    static func physics(_ nebula: Nebula) -> String {
        let size = nebula.sizeLy.max() ?? 1
        switch nebula.type {
        case .emission:
            let scale = size > 100 ? " Med den storleken är den ett stort komplex, där flera generationer stjärnor kan bildas efter varandra."
                : size < 10 ? " Den är liten, så den joniseras troligen av en enda eller ett fåtal heta stjärnor." : ""
            return "En HII-region: vätgas som joniseras av ultraviolett ljus från unga, heta O- och B-stjärnor och lyser rött i vätelinjen Hα. Sådana nebulosor finns bara några miljoner år, lika länge som stjärnorna som lyser upp dem." + scale
        case .reflection:
            return "Ett stoftmoln som inte lyser själv utan sprider ljus från närliggande stjärnor. Små stoftkorn sprider blått ljus mer än rött, av samma skäl som jordens himmel är blå, så nebulosan ser blå ut."
        case .dark:
            return "Ett kallt och tätt moln av molekylär vätgas och stoft, bara 10–20 grader över absoluta nollpunkten. Stoftet skymmer stjärnorna bakom, och i molnets täta kärnor kan gravitationen få gasen att falla ihop till nya stjärnor."
        case .planetary:
            // Expansion of about 20 km/s (6.7e-5 c): radius in light-years over that speed gives the age in years.
            // Planetary nebulae fade within some 50,000 years; a larger figure means a very old, slowed shell or an
            // uncertain size, so no age is quoted then.
            let age = (size / 2) / 6.7e-5
            let ageText = age <= 60_000 ? " Med en typisk expansion på 20 km/s är skalet omkring \(age.formatted(years)) år gammalt."
                : " Den är ovanligt stor för en planetarisk nebulosa: antingen mycket gammal och utbromsad, eller så är storleken osäker."
            let stage = age > 60_000 ? "" : size > 3 ? " Den är stor, så den är gammal och har tunnats ut; snart blandas gasen med den interstellära."
                : size < 0.3 ? " Den är liten och tät, alltså ung." : ""
            return "Gasskal som en döende stjärna, med en till omkring åtta gånger Solens massa, har stött bort när den slutade som röd jätte. Den blottade kärnan, snart en vit dvärg, är över 30 000 kelvin het och får gasen att lysa." + ageText + stage
        case .snr:
            let stage = size < 30 ? " Den är liten, så explosionen ligger troligen bara några tusen år bakåt i tiden."
                : size > 100 ? " Den är stor, så den är gammal, kanske hundratusen år, och chockvågen har bromsats upp." : ""
            return "Resterna efter en supernova: en chockvåg som rusar ut med tusentals km/s och värmer upp den omgivande gasen till miljontals grader, så att den lyser i röntgen och radio. Supernovarester sprider de grundämnen som stjärnan har bildat och accelererar kosmisk strålning." + stage
        }
    }

    /// Where the name comes from, for the catalogue designations that are not names.
    static func catalogue(_ nebula: Nebula) -> String? {
        let name = nebula.name
        let prefixes: [(String, String)] = [
            ("Sh 2-", "Namnet kommer från Stewart Sharpless katalog över HII-regioner (1959), fotograferad från Palomar."),
            ("RCW", "Namnet kommer från Rodgers, Campbell och Whiteoaks katalog (1960) över nebulosor på södra himlen."),
            ("WISE G", "Den hittades i infrarött av rymdteleskopet WISE (Anderson et al. 2014); numret är dess galaktiska koordinater."),
            ("SNR G", "Numret är dess galaktiska longitud och latitud."),
            ("PN G", "Numret är dess galaktiska longitud och latitud."),
            ("Abell", "Den finns i George Abells katalog (1966) över stora och svaga planetariska nebulosor, hittade på Palomarplåtar."),
            ("IPHAS", "Den hittades i IPHAS, en kartläggning av norra Vintergatan i Hα-ljus med Isaac Newton-teleskopet."),
            ("PHR", "Den hittades i MASH-katalogen, Macquarie/AAO/Strasbourgs kartläggning av södra Vintergatan i Hα-ljus."),
            ("LDN", "Den finns i Beverly Lynds katalog över mörka nebulosor (1962)."),
            ("Fr ", "Den finns i David Frews kataloger, ofta hittad i djupa Hα-bilder."),
            ("Kn ", "Den hittades av amatörastronomen Matthias Kronberger; många nya planetariska nebulosor hittas i dag av amatörer."),
            ("StDr", "Den hittades av amatörastronomerna Strottner och Drechsler i djupa amatörbilder."),
            ("Pa1", "Den hittades av amatörastronomen Dana Patchick."), ("Pa2", "Den hittades av amatörastronomen Dana Patchick."),
            ("Pa3", "Den hittades av amatörastronomen Dana Patchick."), ("Pa4", "Den hittades av amatörastronomen Dana Patchick."),
            ("Pa5", "Den hittades av amatörastronomen Dana Patchick."), ("Pa6", "Den hittades av amatörastronomen Dana Patchick."),
            ("Pa7", "Den hittades av amatörastronomen Dana Patchick."), ("Pa8", "Den hittades av amatörastronomen Dana Patchick."),
            ("Pa9", "Den hittades av amatörastronomen Dana Patchick."),
            ("M 1-", "Den finns i Rudolph Minkowskis kataloger från 1940-talet."), ("M1-", "Den finns i Rudolph Minkowskis kataloger från 1940-talet."),
            ("M 2-", "Den finns i Rudolph Minkowskis kataloger från 1940-talet."), ("M2-", "Den finns i Rudolph Minkowskis kataloger från 1940-talet."),
            ("Hen", "Den finns i Karl Henizes katalog över emissionsobjekt på södra himlen."),
            ("NGC", "Den finns i New General Catalogue (Dreyer 1888), så den var känd redan på 1800-talet."),
            ("IC ", "Den finns i Index Catalogue (Dreyer 1895–1908), tillägget till New General Catalogue."),
        ]
        return prefixes.first { name.hasPrefix($0.0) }?.1
    }

    /// How long its light has travelled to us.
    static func light(_ nebula: Nebula) -> String {
        // Two significant digits, like the distance in the sentence (distances are rarely better than 10 %).
        let scale = pow(10, floor(log10(max(nebula.distanceLy, 1))) - 1)
        let travel = (nebula.distanceLy / scale).rounded() * scale
        let year = Int((2026 - travel).rounded())
        let when = year > 0 ? "år \(year)" : "\((1 - year).formatted()) f.Kr."
        let around = travel < 20_000 ? " (kring \(when))" : ""
        return "Ljuset vi ser nu lämnade den för omkring \(travel.formatted(years)) år sedan\(around)."
    }
}

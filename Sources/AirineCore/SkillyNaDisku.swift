import Foundation

/// Skilly, které na tomhle Macu leží na disku, proti místní kopii katalogu.
/// Agent se na začátku session (SessionStart hook) a v místním `co_plati`
/// dozví, který skill je nahrazený, starší nebo místně změněný. Plugin nic
/// nepřepisuje ani nepřesouvá, jen to řekne. Bez sítě: vše je v kopii.
///
/// Čte jen `SKILL.md` přímo ve složkách skillů (`<kořen>/<skill>/SKILL.md`),
/// jiné soubory ani hlubší složky ne. Skill bez `metadata.airine-id` se
/// nehlásí: nemá kartu, se kterou by šel porovnat.
public struct SkillNaDisku: Equatable, Sendable {
    public enum Stav: Equatable, Sendable {
        /// Obsah na disku je verze, kterou má Airine.
        case plati
        /// Obsah na disku je verze, kterou odsud plugin nahlásil dřív;
        /// novější vznikla jinde.
        case starsi
        /// Karta je nahrazená jinou platnou kartou.
        case nahrazeny(platna: Karta)
        /// Obsah na disku nezná Airine ani tenhle Mac: změna, kterou nikdo nenahlásil.
        case mistniZmena
    }

    public let cesta: String
    public let karta: Karta
    public let stav: Stav

    /// Jedna věta pro agenta. Cesta se zkracuje na `~`.
    public func veta(domu: String = NSHomeDirectory()) -> String {
        let jmeno = karta.name ?? karta.id
        let kde = domu.isEmpty || !cesta.hasPrefix(domu + "/") ? cesta : "~" + cesta.dropFirst(domu.count)
        switch stav {
        case .plati:
            return "- \(jmeno) (\(kde)) platí."
        case .starsi:
            return "- \(jmeno) (\(kde)) je starší verze, platnou dá precti_soubor \(karta.id)."
        case .nahrazeny(let p):
            return "- \(jmeno) (\(kde)) je nahrazený, nepoužívat, platí \(p.name ?? p.id) (precti_soubor \(p.id))."
        case .mistniZmena:
            return "- \(jmeno) (\(kde)) má místní změnu, kterou Airine nezná: nahlas_soubor, nebo platnou verzi přes precti_soubor \(karta.id)."
        }
    }
}

public enum SkillyNaDisku {
    /// Složky, ve kterých agenti hledají skilly: osobní a projektové.
    /// `cwd` je pracovní složka session, `koren` kořen propojené složky.
    public static func koreny(cwd: String?, koren: String? = nil, domu: String = NSHomeDirectory()) -> [String] {
        var k = [domu + "/.claude/skills"]
        for c in [cwd, koren].compactMap({ $0 }) where !c.isEmpty { k.append(c + "/.claude/skills") }
        var videne = Set<String>()
        return k.map { URL(fileURLWithPath: $0).standardizedFileURL.path }.filter { videne.insert($0).inserted }
    }

    /// Projde `koreny` a porovná každý skill s kartou v kopii. Skilly s kartou,
    /// kterou kopie nezná, vynechá (mohou patřit jinému workspace).
    public static func kontrola(kopie: Kopie, koreny: [String], zarizeni: String?) throws -> [SkillNaDisku] {
        let vsechny = try kopie.karty()
        let podleId = Dictionary(vsechny.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Nahrazená = jiná živá karta na ni ukazuje přes nahrazuje (jako Doporuceni).
        var nahrazenaKym: [String: Karta] = [:]
        for k in vsechny where k.bez_prava != true && !k.archivovana && k.smazano != true {
            if let n = k.nahrazuje { nahrazenaKym[n] = k }
        }
        let otiskyMist = try kopie.stav(Nahlasovani.otiskyMist, [String: String].self) ?? [:]
        // Hlášení čekající ve frontě: obsah už je na cestě do Airine, není to místní změna.
        let veFronte = Set(try kopie.fronta().map { $0.hlaseni.id + "\n" + $0.hlaseni.otisk })

        var out: [SkillNaDisku] = []
        for cesta in try souborySkillu(koreny) {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: cesta)), data.count <= 1_048_576,
                  let obsah = String(data: data, encoding: .utf8) else { continue }
            // Jen `metadata.airine-id`: skill bez něj Airine nezná.
            guard let id = Hlavicka.precti(obsah).meta["id"], let karta = podleId[id],
                  karta.smazano != true, karta.bez_prava != true else { continue }
            let otisk = Otisk.sha256(data)
            let stav: SkillNaDisku.Stav
            if let p = nahrazenaKym[id] {
                stav = .nahrazeny(platna: p)
            } else if otisk == karta.otisk || veFronte.contains(id + "\n" + otisk) {
                stav = .plati
            } else if otiskyMist[Nahlasovani.klicMista(id, cesta)] == otisk
                        || (karta.mista ?? []).contains(where: { $0.otisk == otisk && (zarizeni == nil || $0.zarizeni_id == zarizeni) }) {
                stav = .starsi
            } else {
                stav = .mistniZmena
            }
            out.append(SkillNaDisku(cesta: cesta, karta: karta, stav: stav))
        }
        return out
    }

    /// `<kořen>/<skill>/SKILL.md`, nic jiného. Neexistující kořen se přeskočí.
    static func souborySkillu(_ koreny: [String]) throws -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        for koren in koreny {
            guard let slozky = try? fm.contentsOfDirectory(atPath: koren) else { continue }
            for s in slozky.sorted() where !s.hasPrefix(".") {
                let p = koren + "/" + s + "/SKILL.md"
                var adresar: ObjCBool = false
                if fm.fileExists(atPath: p, isDirectory: &adresar), !adresar.boolValue { out.append(p) }
            }
        }
        return out
    }

    /// Nejvýš tolik řádků (včetně nadpisu a počtu zbylých), kolik dovolí `strop`.
    public static let stropRadku = 10

    /// Blok pro agenta: nejdřív nahrazené, starší a místně změněné skilly po
    /// jedné větě, platné jen počtem. `nil`, když na disku žádný skill s kartou není.
    public static func text(_ skilly: [SkillNaDisku], strop: Int = stropRadku, domu: String = NSHomeDirectory()) -> [String]? {
        guard !skilly.isEmpty else { return nil }
        let poradi: (SkillNaDisku.Stav) -> Int = {
            switch $0 { case .nahrazeny: 0; case .starsi: 1; case .mistniZmena: 2; case .plati: 3 }
        }
        let problemy = skilly.filter { $0.stav != .plati }.sorted { poradi($0.stav) < poradi($1.stav) }
        let platne = skilly.count - problemy.count
        var r = ["Skilly na disku proti Airine:"]
        // Místo na nadpis a na řádek se zbytkem.
        let volno = max(1, strop - 2)
        let vypsane = problemy.count <= volno + 1 && platne == 0 ? problemy.count : min(problemy.count, volno)
        r += problemy.prefix(vypsane).map { $0.veta(domu: domu) }
        let zbyle = problemy.count - vypsane
        if zbyle > 0 {
            r.append("… a dalších \(zbyle) s problémem" + (platne > 0 ? ", \(platne) platí." : "."))
        } else if platne > 0 {
            r.append(problemy.isEmpty ? "Všech \(platne) odpovídá Airine." : "Dalších \(platne) odpovídá Airine.")
        }
        return r
    }
}

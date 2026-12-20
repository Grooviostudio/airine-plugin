import Foundation

/// Doporučení na začátek práce složené z místní kopie, takže funguje
/// i bez spojení. PROZATÍMNÍ pravidla: srovnají se s pravidly serveru
/// podle sdílené sady vstup → výstup a shodu bude hlídat test nad ní.
public struct Doporuceni: Sendable {
    public let projekt: String?
    public let platne: [Karta]
    public let nahrazene: [Karta]
    public let bezPrava: [Karta]
    public let archivovane: [Karta]
    public let stavK: Date?
    public let navod: Navod?
    /// Skilly na disku tohoto Macu proti kopii (`SkillyNaDisku.kontrola`).
    /// Prázdné = kontrola neběžela nebo žádný skill s kartou na disku není.
    public var skilly: [SkillNaDisku] = []
    /// Propojený projekt, ke kterému zatím není žádná platná karta: místo
    /// prázdné hlavičky se ukáže celý katalog (jen se `zalozni: true`).
    public private(set) var prazdnyProjekt: String?

    /// `zalozni`: projekt bez platných karet ukáže celý katalog workspace,
    /// ať agent nedostane prázdnou hlavičku (hook a `co_plati`).
    public init(kopie: Kopie, projekt: String?, zalozni: Bool = false) throws {
        let vsechny = try kopie.karty()
        if zalozni, let p = projekt, try Doporuceni(kopie: kopie, projekt: p).platne.allSatisfy({ Self.firemni($0) }) {
            self = try Doporuceni(kopie: kopie, projekt: nil)
            self.prazdnyProjekt = p
            return
        }
        self.projekt = projekt
        prazdnyProjekt = nil
        // Server „nahrazeno“ neposílá: karta je nahrazená, když na ni jiná živá
        // karta ukazuje přes nahrazuje (stejně jako `doporuceni()` v lib/katalog.js).
        let nahrazenaId = Set(vsechny.filter { $0.bez_prava != true && !$0.archivovana }.compactMap(\.nahrazuje))
        // Jako server: k projektu patří i karty bez projektu u jeho klienta.
        // Klienta projektu plugin pozná z vlastních karet (contact_id kterékoli
        // karty s tím projektem); bez takové karty klientské karty vynechá.
        let klient = projekt.flatMap { p in vsechny.first { $0.projekt_id == p && $0.klient_id != nil }?.klient_id }
        // Jako serverové co_plati: k projektu patří i pravidla firmy (rozsah
        // firma: karta bez projektu i klienta typu pravidla, postup, skill,
        // šablona; TYPY_PRAVIDEL v lib/mcp-katalog.js). Dřív je místní
        // co_plati ve složce s projektem vynechalo, takže firemní skilly chyběly.
        let vse = vsechny.filter {
            projekt == nil || $0.projekt_id == projekt || ($0.projekt_id == nil && klient != nil && $0.klient_id == klient)
                || Self.firemni($0)
        }
        // Archivovaná karta je duplicita, kterou člověk schoval: agent ji nemá
        // používat, jen vědět, že ji jde vrátit.
        let zive = vse.filter { !$0.archivovana }
        // Vypisuje se jen prvních 40: nahoru karty s popisem (agent z nich pozná,
        // k čemu jsou), uvnitř podle poslední změny. Bez popisu bývají README
        // archivů a pracovní poznámky (TIK-2026-0045).
        platne = zive.filter { $0.bez_prava != true && !nahrazenaId.contains($0.id) }
            .sorted {
                // S projektem napřed jeho a klientovy karty, firemní za nimi
                // (přednost projekt > klient > firma jako na serveru).
                let (fa, fb) = (projekt != nil && Self.firemni($0), projekt != nil && Self.firemni($1))
                if fa != fb { return fb }
                let (a, b) = ($0.popis?.isEmpty == false, $1.popis?.isEmpty == false)
                return a != b ? a : ($0.updated_at ?? "") > ($1.updated_at ?? "")
            }
        nahrazene = zive.filter { $0.bez_prava != true && nahrazenaId.contains($0.id) }
        archivovane = vse.filter { $0.archivovana && $0.bez_prava != true }
            .sorted { ($0.archivovano_at ?? "") > ($1.archivovano_at ?? "") }
        bezPrava = vse.filter { $0.bez_prava == true }
        stavK = kopie.posledniSynchronizace
        navod = kopie.navod
    }

    /// Typy, které serverové co_plati bere jako pravidla (`TYPY_PRAVIDEL`).
    static let typyPravidel: Set<String> = ["pravidla", "postup", "skill", "sablona"]

    /// Karta firmy (bez projektu i klienta) s pravidly: platí v každém projektu.
    static func firemni(_ k: Karta) -> Bool {
        k.projekt_id == nil && k.klient_id == nil && typyPravidel.contains(k.typ ?? "")
    }

    static let cas: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "cs_CZ"); f.dateFormat = "d. M. H:mm"; return f
    }()

    /// Úvod do každé session (SessionStart hook). Platí se v každém volání,
    /// proto nanejvýš 5 karet propojeného projektu a pod 1 KB. Celý katalog
    /// dá `co_plati` nebo `airine doporuceni`; Znalosti najde `najdi_soubory`.
    public static let hookLimit = 1000

    public func textHook(fronta: Int = 0, workspace: String? = nil) -> String {
        var r = ["# Airine" + (workspace.map { " (workspace \($0))" } ?? "")]
        // Úvod ukazuje jen karty projektu a klienta; firemní pravidla dá co_plati.
        let karty = projekt == nil ? [] : platne.filter { !Self.firemni($0) }
        if !karty.isEmpty {
            r.append("Ke složce patří projekt v Airine. Nejnovější karty (celý seznam dá co_plati):")
            for k in karty.prefix(5) {
                r.append("- \((k.name ?? "soubor").prefix(60)): precti_soubor \(k.id)" + (k.rozpor == true ? " (⚠ rozpor verzí)" : ""))
            }
            if karty.count > 5 { r.append("… a dalších \(karty.count - 5)") }
        }
        r.append("Znalosti hledej přes najdi_soubory celou otázkou, pak precti_soubor na nejlepší shodu.")
        if navod != nil { r.append("Firma má návod pro agenty, vypíše ho co_plati.") }
        if fronta > 0 { r.append("Čeká na odeslání do Airine: \(fronta) hlášení.") }
        // Skilly na disku hned pod nadpis, kolik se jich vejde do limitu;
        // co se nevejde, jde do posledního řádku jako počet.
        if !skilly.isEmpty {
            let zbytek = r.joined(separator: "\n").utf8.count
            for strop in stride(from: SkillyNaDisku.stropRadku, through: 3, by: -1) {
                let blok = SkillyNaDisku.text(skilly, strop: strop) ?? []
                if zbytek + blok.joined(separator: "\n").utf8.count + 1 <= Self.hookLimit || strop == 3 {
                    r.insert(contentsOf: blok, at: 1); break
                }
            }
        }
        var t = r.joined(separator: "\n")
        // Pojistka na dlouhé jméno workspace: řeže se po celých znacích.
        while t.utf8.count > Self.hookLimit { t.removeLast() }
        return t
    }

    /// Text pro kontext agenta. Jen karty, obsah si agent načte, až ho potřebuje
    /// (postupné odhalování). ~100 tokenů na kartu, proto jen projekt.
    /// `workspace`: jméno workspace, když jich je na Macu víc (profily).
    /// Agent pak ví, ze které firmy katalog je.
    public func text(fronta: Int = 0, workspace: String? = nil) -> String {
        var r: [String] = []
        r.append("# Airine" + (workspace.map { " (workspace \($0))" } ?? "") + ": co platí" + (projekt == nil ? "" : " k projektu") + " (stav k \(stavK.map { Self.cas.string(from: $0) } ?? "nikdy, zatím bez synchronizace"))")
        if let p = prazdnyProjekt {
            r.append("K propojenému projektu (\(p)) zatím nic nahlášeného. Ukazuju celý katalog" + (workspace.map { " workspace \($0)" } ?? "") + ".")
        } else if projekt == nil {
            r.append("Složka není propojená s projektem v Airine (`airine propoj <projekt_id>`). Ukazuju celý katalog.")
        }
        if let s = SkillyNaDisku.text(skilly) { r += s }
        if platne.isEmpty { r.append("K projektu zatím nic nahlášeného.") }
        for k in platne.prefix(40) {
            var radek = "- \(k.name ?? k.id)"
            if let t = k.typ { radek += " [\(t)]" }
            if let p = k.popis { radek += ": \(p.prefix(300))" }
            r.append(radek)
            if let n = k.nahrazuje, let stara = nahrazene.first(where: { $0.id == n }) { r.append("  nahrazuje \(stara.name ?? stara.id), starou verzi nepoužívat") }
            if let f = k.fakta, !f.isEmpty { r.append("  " + f.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")) }
            if k.rozpor == true { r.append("  ⚠ dvě verze v rozporu, rozhodne \(k.vlastnik_jmeno ?? "vlastník")") }
            // Obsah ve Znalostech: číst přes `precti_soubor`, cesta na disku je jen
            // původ (u dokumentů přesunutých 8. 11. 2026 v ní zbyl odkaz s id karty).
            // „Jen na jednom počítači“ jen tam, kde obsah ve Znalostech chybí:
            // jinak ho kolegové vidí a varování by lhalo (TIK-2026-0045).
            let cesta = k.mista?.first?.cesta
            if k.veZnalostech {
                r.append("  ve Znalostech, čti precti_soubor \(k.id)" + (cesta.map { " (původ: \($0))" } ?? ""))
                if k.neniVAirine { r.append("  místní verze se liší od té ve Znalostech") }
            } else {
                if k.jenNaJednomZarizeni { r.append("  ⚠ leží jen na jednom počítači, kolegové ho nevidí") }
                if k.neniVAirine { r.append("  obsah zatím není v Airine, jen karta") }
                if let m = cesta { r.append("  \(m)") }
            }
            // Přesun v Airine mění jen cestu v katalogu, soubor na disku plugin
            // nepřesouvá (sám nic nepřesouvá ani nemaže). Jen to doporučí.
            if let m = k.mista?.first(where: { $0.presun_z != nil }), let z = m.presun_z, let na = m.cesta {
                r.append("  přesunuto v Airine: \(z) → \(na), soubor na disku přesuň stejně")
            }
        }
        if platne.count > 40 { r.append("… a dalších \(platne.count - 40), vypíše `airine doporuceni --vse`") }
        for k in bezPrava.prefix(10) { r.append("- \(k.name ?? "soubor"): bez přístupu, požádej o něj \(k.vlastnik_jmeno ?? "vlastníka")") }
        if !archivovane.isEmpty {
            r.append("Archivované (duplicity, nepoužívat; vrátí je `airine vrat <id>`): "
                     + archivovane.prefix(10).map { "\($0.name ?? "soubor") (\($0.id))" }.joined(separator: ", ")
                     + (archivovane.count > 10 ? " a dalších \(archivovane.count - 10)" : ""))
        }
        if fronta > 0 { r.append("Čeká na odeslání do Airine: \(fronta) hlášení.") }
        if let n = navod { r.append("\n## Návod firmy pro agenty (verze \(n.verze))\n\(n.obsah)") }
        return r.joined(separator: "\n")
    }
}

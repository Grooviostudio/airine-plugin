import CryptoKit
import Foundation
import Testing
@testable import AirineCore

/// Skill s `metadata.airine-id` ve složce `<koren>/<jmeno>/SKILL.md`.
private func skill(_ koren: URL, _ jmeno: String, id: String?, telo: String = "# Postup\n") throws -> (String, String) {
    let meta = id.map { "metadata:\n  airine-id: \($0)\n  airine-schema: 1\n" } ?? ""
    let obsah = "---\nname: \(jmeno)\ndescription: Testovací skill\n\(meta)---\n\(telo)"
    let url = koren.appendingPathComponent(jmeno).appendingPathComponent("SKILL.md")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try obsah.write(to: url, atomically: true, encoding: .utf8)
    return (url.path, Otisk.sha256(Data(obsah.utf8)))
}

private func docasnaSlozka() throws -> URL {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("airine-skilly-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u.resolvingSymlinksInPath()
}

@Suite struct SkillyNaDiskuTests {
    @Test func ctyriStavy() throws {
        let k = try kopie(try docasnyDomov())
        let koren = try docasnaSlozka().appendingPathComponent("skills")
        let (_, oa) = try skill(koren, "alfa", id: "a")
        let (pb, ob) = try skill(koren, "beta", id: "b")
        _ = try skill(koren, "gama", id: "c")
        _ = try skill(koren, "delta", id: "d")
        let (_, oe) = try skill(koren, "epsilon", id: "e")
        try k.ulozKarty([
            Karta(id: "a", name: "alfa", typ: "skill", otisk: oa),
            // Na disku je verze, kterou odsud plugin nahlásil; Airine má novější.
            Karta(id: "b", name: "beta", typ: "skill", otisk: "novejsi-b"),
            Karta(id: "c", name: "gama", typ: "skill", otisk: "c1"),
            Karta(id: "c2", name: "gama-nova", typ: "skill", nahrazuje: "c", otisk: "c2"),
            // Nikdo tenhle obsah nenahlásil.
            Karta(id: "d", name: "delta", typ: "skill", otisk: "jina-d"),
            // Starší podle místa karty u tohohle zařízení.
            Karta(id: "e", name: "epsilon", typ: "skill", otisk: "novejsi-e",
                  mista: [Misto(zarizeni_id: "mac-1", cesta: "/jinde/SKILL.md", otisk: oe), Misto(zarizeni_id: "mac-2", otisk: "x")]),
        ])
        try k.nastavStav(Nahlasovani.otiskyMist, [Nahlasovani.klicMista("b", pb): ob])

        let s = try SkillyNaDisku.kontrola(kopie: k, koreny: [koren.path], zarizeni: "mac-1")
        let stav = Dictionary(uniqueKeysWithValues: s.map { ($0.karta.id, $0.stav) })
        #expect(stav["a"] == .plati)
        #expect(stav["b"] == .starsi)
        #expect(stav["e"] == .starsi)
        #expect(stav["d"] == .mistniZmena)
        guard case .nahrazeny(let p) = stav["c"] else { Issue.record("gama není nahrazený"); return }
        #expect(p.id == "c2")

        let t = try #require(SkillyNaDisku.text(s, domu: ""))
        #expect(t.count <= SkillyNaDisku.stropRadku)
        // Nejdřív nahrazený s cestou a platnou kartou, platné jen počtem.
        #expect(t[1].contains("gama") && t[1].contains(koren.path + "/gama/SKILL.md") && t[1].contains("precti_soubor c2"))
        #expect(t.contains { $0.contains("beta") && $0.contains("starší") })
        #expect(t.contains { $0.contains("delta") && $0.contains("místní změnu") })
        #expect(!t.contains { $0.contains("alfa") })
        #expect(t.last == "Dalších 1 odpovídá Airine.")
        // Jedna věta na skill, bez oddělovačů.
        #expect(!t.joined().contains("·") && !t.joined().contains("•"))
    }

    @Test func jinyMacNeniStarsi() throws {
        // Otisk z místa jiného zařízení neříká, že tenhle Mac tu verzi nahlásil.
        let k = try kopie(try docasnyDomov())
        let koren = try docasnaSlozka()
        let (_, o) = try skill(koren, "alfa", id: "a")
        try k.ulozKarty([Karta(id: "a", name: "alfa", typ: "skill", otisk: "nova", mista: [Misto(zarizeni_id: "mac-2", otisk: o)])])
        #expect(try SkillyNaDisku.kontrola(kopie: k, koreny: [koren.path], zarizeni: "mac-1").map(\.stav) == [.mistniZmena])
    }

    @Test func hlaseniVeFronteNeniMistniZmena() throws {
        let k = try kopie(try docasnyDomov())
        let koren = try docasnaSlozka()
        let (p, o) = try skill(koren, "alfa", id: "a")
        try k.ulozKarty([Karta(id: "a", name: "alfa", typ: "skill", otisk: "stara")])
        try k.zaradit(Hlaseni(id: "a", name: "alfa", cesta: p, otisk: o, radku: 6, bajty: 80))
        #expect(try SkillyNaDisku.kontrola(kopie: k, koreny: [koren.path], zarizeni: nil).map(\.stav) == [.plati])
    }

    @Test func bezIdAMimoSlozkyNic() throws {
        let k = try kopie(try docasnyDomov())
        let koren = try docasnaSlozka().appendingPathComponent("skills")
        // Skill bez airine-id se nehlásí, i když jméno sedí na kartu.
        _ = try skill(koren, "alfa", id: nil)
        // Soubor mimo známé složky: karta ho má jako místo tohoto Macu, ale plugin ho nečte.
        let mimo = try docasnaSlozka().appendingPathComponent("jinde")
        let (pm, _) = try skill(mimo, "beta", id: "b")
        // Hlubší složka a jiný soubor než SKILL.md v kořeni se nečtou.
        _ = try skill(koren.appendingPathComponent("vnoreny"), "gama", id: "c")
        let md = koren.appendingPathComponent("poznamka.md")
        try "---\nmetadata:\n  airine-id: d\n---\n".write(to: md, atomically: true, encoding: .utf8)
        try k.ulozKarty([Karta(id: "a", name: "alfa", typ: "skill", otisk: "x"),
                         Karta(id: "b", name: "beta", typ: "skill", otisk: "x", mista: [Misto(zarizeni_id: "mac-1", cesta: pm, otisk: "y")]),
                         Karta(id: "c", name: "gama", typ: "skill", otisk: "x"),
                         Karta(id: "d", name: "delta", typ: "skill", otisk: "x")])
        let s = try SkillyNaDisku.kontrola(kopie: k, koreny: [koren.path, koren.appendingPathComponent("neexistuje").path], zarizeni: "mac-1")
        #expect(s.isEmpty)
        #expect(SkillyNaDisku.text(s) == nil)
        // Skill s id, které kopie nezná (jiný workspace), se taky nehlásí.
        _ = try skill(koren, "cizi", id: "neznama-karta")
        #expect(try SkillyNaDisku.kontrola(kopie: k, koreny: [koren.path], zarizeni: "mac-1").isEmpty)
    }

    @Test func seznamNejvysDesetRadku() throws {
        let k = try kopie(try docasnyDomov())
        let koren = try docasnaSlozka()
        var karty: [Karta] = []
        for i in 1...15 { _ = try skill(koren, "skill-\(i)", id: "s\(i)"); karty.append(Karta(id: "s\(i)", name: "skill-\(i)", typ: "skill", otisk: "jina")) }
        for i in 1...3 { let (_, o) = try skill(koren, "ok-\(i)", id: "o\(i)"); karty.append(Karta(id: "o\(i)", name: "ok-\(i)", typ: "skill", otisk: o)) }
        try k.ulozKarty(karty)
        let s = try SkillyNaDisku.kontrola(kopie: k, koreny: [koren.path], zarizeni: nil)
        #expect(s.count == 18)
        let t = try #require(SkillyNaDisku.text(s))
        #expect(t.count == 10)
        #expect(t.last == "… a dalších 7 s problémem, 3 platí.")
        // Jen platné: jeden řádek s počtem.
        #expect(SkillyNaDisku.text(s.filter { $0.stav == .plati }) == ["Skilly na disku proti Airine:", "Všech 3 odpovídá Airine."])
        // Hook se vejde pod limit i s blokem skillů.
        var d = try Doporuceni(kopie: k, projekt: nil)
        d.skilly = s
        let h = d.textHook(fronta: 1, workspace: "Firma")
        #expect(h.utf8.count <= Doporuceni.hookLimit)
        #expect(h.contains("Skilly na disku") && h.contains("najdi_soubory"))
        #expect(d.text().contains("… a dalších 7 s problémem"))
    }

    @Test func firemniPravidlaVeSlozceSProjektem() async throws {
        let d = try docasnyDomov(); let k = try kopie(d)
        try k.ulozKarty([Karta(id: "p", name: "brief-projektu", typ: "brief", projekt_id: "p1"),
                         Karta(id: "f", name: "firemni-skill", typ: "skill"),
                         Karta(id: "g", name: "firemni-postup", typ: "postup"),
                         Karta(id: "z", name: "firemni-zapis", typ: "zapis"),
                         Karta(id: "x", name: "pravidla-ciziho-klienta", typ: "pravidla", klient_id: "c9")])
        let dop = try Doporuceni(kopie: k, projekt: "p1")
        // Jako serverové co_plati (rozsah firma), projekt napřed.
        #expect(dop.platne.map(\.id).first == "p")
        #expect(Set(dop.platne.map(\.id)) == ["p", "f", "g"])
        // Úvod session dál jen karty projektu.
        #expect(!dop.textHook().contains("firemni-skill"))
        // Projekt jen s firemními kartami: záložní celý katalog jako dřív.
        #expect(try Doporuceni(kopie: k, projekt: "p9", zalozni: true).prazdnyProjekt == "p9")

        let slozka = d.slozka.appendingPathComponent("projekt").path
        try FileManager.default.createDirectory(atPath: slozka, withIntermediateDirectories: true)
        try k.propoj(slozka: slozka, projekt: "p1")
        try k.nastavStav("posledni_sync", Date())
        let m = MistniMcp(kopie: k)
        let odp = try #require(await m.zpracuj(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"co_plati","arguments":{"cesta":"\#(slozka)"}}}"#))
        #expect(odp.contains("co platí k projektu"))
        #expect(odp.contains("firemni-skill") && odp.contains("firemni-postup") && odp.contains("brief-projektu"))
        #expect(!odp.contains("firemni-zapis") && !odp.contains("pravidla-ciziho-klienta"))
    }
}

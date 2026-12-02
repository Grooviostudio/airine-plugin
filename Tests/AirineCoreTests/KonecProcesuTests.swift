import Foundation
import Testing
@testable import AirineCore

/// `airine mcp` nesmí po zavřené session zůstat běžet.
@Suite struct KonecProcesuTests {
    final class Stav: @unchecked Sendable {
        private let z = NSLock()
        private var _ppid: pid_t
        private var _konce = 0
        init(_ p: pid_t) { _ppid = p }
        var ppid: pid_t { get { z.lock(); defer { z.unlock() }; return _ppid } set { z.lock(); _ppid = newValue; z.unlock() } }
        var konce: Int { z.lock(); defer { z.unlock() }; return _konce }
        func konec() { z.lock(); _konce += 1; z.unlock() }
    }

    @Test func smyckaKonciNaEof() async {
        var vstup = ["{\"a\":1}", "", "{\"b\":2}"]
        var zapsano: [String] = []
        await KonecProcesu.smycka(cti: { vstup.isEmpty ? nil : vstup.removeFirst() },
                                  zpracuj: { "odp " + $0 }, zapis: { zapsano.append($0) })
        #expect(zapsano == ["odp {\"a\":1}", "odp {\"b\":2}"], "prázdný řádek se přeskočí, po EOF smyčka skončí")
    }

    @Test func rodicZmizel() {
        #expect(KonecProcesu.rodicZmizel(puvodni: 500, ted: 1))
        #expect(KonecProcesu.rodicZmizel(puvodni: 500, ted: 777))
        #expect(!KonecProcesu.rodicZmizel(puvodni: 500, ted: 500), "živý rodič: proces běží dál")
        #expect(!KonecProcesu.rodicZmizel(puvodni: 1, ted: 1), "spuštěný launchd: běží dál")
    }

    @Test func hlidacUkonciPoSmrtiRodice() async throws {
        let s = Stav(500)
        let t = KonecProcesu.hlidejRodice(interval: 0.01, ppid: { s.ppid }, konec: { s.konec() })
        defer { t.cancel() }
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(s.konce == 0, "rodič žije, hlídač nic nedělá")
        s.ppid = 1
        for _ in 0..<100 where s.konce == 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(s.konce == 1, "konec jednou, pak se hlídač zastaví")
    }
}

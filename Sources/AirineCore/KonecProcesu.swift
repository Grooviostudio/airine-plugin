import Foundation

/// Konec `airine mcp`, když session, která ho spustila, skončí.
/// Proces končí třemi cestami: konec stdin (EOF), zmizelý rodič (proces
/// přejde pod launchd, i když roura zůstala otevřená v jiném procesu)
/// a SIGHUP/SIGPIPE.
public enum KonecProcesu {
    /// Rodič zmizel: proces dostal jiného rodiče (po smrti rodiče launchd, pid 1).
    /// Proces spuštěný rovnou launchd (rodič 1 od startu) běží dál.
    public static func rodicZmizel(puvodni: pid_t, ted: pid_t) -> Bool { ted != puvodni }

    /// Čte řádky do konce vstupu a odpovědi zapisuje. Vrací se po EOF.
    public static func smycka(cti: () -> String?, zpracuj: (String) async -> String?, zapis: (String) -> Void) async {
        while let radek = cti() {
            if radek.isEmpty { continue }
            if let odp = await zpracuj(radek) { zapis(odp) }
        }
    }

    /// Každých `interval` sekund porovná rodiče s tím při startu; když zmizel,
    /// zavolá `konec` (jednou). Časovač je potřeba držet, dokud má běžet.
    public static func hlidejRodice(interval: TimeInterval = 2, ppid: @escaping @Sendable () -> pid_t = { getppid() },
                                    konec: @escaping @Sendable () -> Void) -> DispatchSourceTimer {
        let puvodni = ppid()
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now() + interval, repeating: interval)
        t.setEventHandler { [weak t] in
            guard rodicZmizel(puvodni: puvodni, ted: ppid()) else { return }
            t?.cancel()
            konec()
        }
        t.resume()
        return t
    }

    /// SIGHUP (zavřený terminál nebo session) ukončí proces. SIGPIPE zůstává
    /// výchozí: zápis do zavřené roury proces ukončí, nečeká se na další řádek.
    public static func nastavSignaly() {
        signal(SIGHUP) { _ in _exit(0) }
        signal(SIGPIPE, SIG_DFL)
    }
}

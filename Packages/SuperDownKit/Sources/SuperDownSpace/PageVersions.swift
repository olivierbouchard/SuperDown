import Foundation

/// Les versions d'une page de Space (Q152 10/11, audit ENR-7) : le magasin de versions de macOS (`NSFileVersion`),
/// le même que File › Revert To › Browse All Versions… d'un document seul. macOS le range à la racine du volume
/// (`.DocumentRevisions-V100`), jamais dans le dossier du Space ; il suit la page renommée ou déplacée sur le même
/// volume (son identifiant de document, gardé par l'enregistrement `replaceItemAt`) et fait lui-même le tri des
/// vieilles versions. Rien n'est gardé en mémoire : la liste est relue quand la fenêtre d'historique s'ouvre.
public enum PageVersions {
    /// Une version gardée au plus toutes les 10 minutes par page pendant qu'on écrit (plus une en quittant la page).
    public nonisolated static let interval: TimeInterval = 10 * 60

    /// Remplace la vérification du volume (tests).
    nonisolated(unsafe) static var volumeCheck: ((URL) -> Bool)?

    /// Vrai si macOS peut garder des versions de ce fichier : un volume local, en écriture, aux identifiants de
    /// fichier persistants (APFS, HFS+). Faux pour un partage réseau (SMB, AFP, WebDAV), un volume en lecture seule,
    /// une clé en exFAT ou FAT (essai : `addOfItem` y échoue avec l'erreur 512).
    public nonisolated static func isSupported(_ url: URL) -> Bool {
        if let volumeCheck { return volumeCheck(url) }
        let target = URL(fileURLWithPath: url.resolvingSymlinksInPath().path)
        let probe = FileManager.default.fileExists(atPath: target.path) ? target : target.deletingLastPathComponent()
        guard let v = try? probe.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeSupportsPersistentIDsKey])
        else { return false }
        return v.volumeIsLocal == true && v.volumeIsReadOnly != true && v.volumeSupportsPersistentIDs == true
    }

    /// Une version est-elle due ? Aucune encore dans cette session, ou la dernière a au moins `interval` secondes.
    public nonisolated static func isDue(last: Date?, now: Date, interval: TimeInterval = interval) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// Les versions gardées de la page (sans la version actuelle, qui est le fichier lui-même), la plus récente
    /// d'abord.
    public nonisolated static func list(_ url: URL) -> [NSFileVersion] {
        let target = url.resolvingSymlinksInPath()
        return (NSFileVersion.otherVersionsOfItem(at: target) ?? [])
            .sorted { ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast) }
    }

    /// Copie le fichier tel qu'il est (octets et date de modification) dans le dossier temporaire de l'app, jamais à
    /// côté de la page ; `nil` s'il n'existe pas.
    nonisolated static func stash(_ file: URL) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return nil }
        let folder = fm.temporaryDirectory.appendingPathComponent("SuperDown-versions-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(file.lastPathComponent)
            try fm.copyItem(at: file, to: copy)
            return copy
        } catch {
            try? fm.removeItem(at: folder)
            return nil
        }
    }

    public enum AddResult: Equatable, Sendable { case added, unchanged, failed }

    /// Ajoute le contenu de `copy` (fait par `stash`) comme version de `url`, avec la date de modification de la
    /// copie (le moment où la page avait ce texte), sauf s'il est identique à la version la plus récente. La copie
    /// est effacée dans tous les cas.
    @discardableResult
    nonisolated static func add(_ copy: URL, for url: URL) -> AddResult {
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        let target = url.resolvingSymlinksInPath()
        guard let data = try? Data(contentsOf: copy) else { return .failed }
        if let latest = list(target).first, (try? Data(contentsOf: latest.url)) == data { return .unchanged }
        do {
            _ = try NSFileVersion.addOfItem(at: target, withContentsOf: copy, options: [])
            return .added
        } catch {
            NSLog("SuperDown : version de la page impossible (%@) : %@", target.lastPathComponent, error.localizedDescription)
            return .failed
        }
    }
}

import Foundation

/// Quand une page s'enregistre toute seule (environ une seconde après la dernière frappe) et quand il faut ⌘S.
/// Q93 (ENR-5) : manuel d'office sur les volumes réseau (SMB, NFS, AFP, WebDAV), où macOS ne prévient pas des
/// changements faits par une autre machine. Q96 (ENR-11) : manuel d'office pour le code et le texte brut (un
/// `.zshrc` ou un `docker-compose.yml` à moitié tapé ne doit pas être enregistré), automatique pour le markdown.
/// Les deux se règlent (Settings › Editor › Saving).
public struct SavePolicy: Equatable, Sendable {
    /// Enregistrer tout seul aussi sur un volume réseau.
    public var autosaveNetworkVolumes: Bool
    /// Enregistrer tout seul aussi le code et le texte brut.
    public var autosaveCodeAndText: Bool

    public init(autosaveNetworkVolumes: Bool = false, autosaveCodeAndText: Bool = false) {
        self.autosaveNetworkVolumes = autosaveNetworkVolumes
        self.autosaveCodeAndText = autosaveCodeAndText
    }

    /// Les clés des préférences.
    public static let networkVolumesKey = "autosaveNetworkVolumes"
    public static let codeAndTextKey = "autosaveCodeAndText"

    /// Le réglage lu dans `defaults` (absent : les valeurs d'office).
    public init(defaults: UserDefaults) {
        self.init(autosaveNetworkVolumes: defaults.bool(forKey: Self.networkVolumesKey),
                  autosaveCodeAndText: defaults.bool(forKey: Self.codeAndTextKey))
    }

    /// Vrai si un fichier de ce genre, sur ce volume, s'enregistre tout seul. Un genre inconnu compte comme du
    /// markdown (les pages d'un Space).
    public func autosaves(kind: DocumentKind?, onNetworkVolume: Bool) -> Bool {
        if onNetworkVolume, !autosaveNetworkVolumes { return false }
        if let kind, !kind.isMarkdown, !autosaveCodeAndText { return false }
        return true
    }

    /// Les systèmes de fichiers réseau (nom donné par `statfs`). Un dossier File Provider (iCloud, Nextcloud…) est
    /// en `apfs` : local, la coordination de fichiers y fonctionne.
    public static func isNetworkFileSystem(_ name: String) -> Bool {
        ["smbfs", "nfs", "afpfs", "webdav", "cifs", "ftp"].contains(name.lowercased())
    }

    /// Vrai si `url` (ou son dossier, s'il n'existe pas encore) est sur un volume réseau.
    public static func isOnNetworkVolume(_ url: URL) -> Bool {
        var info = statfs()
        let path = FileManager.default.fileExists(atPath: url.path) ? url.path : url.deletingLastPathComponent().path
        guard statfs(path, &info) == 0 else { return false }
        let name = withUnsafeBytes(of: info.f_fstypename) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return isNetworkFileSystem(name)
    }
}

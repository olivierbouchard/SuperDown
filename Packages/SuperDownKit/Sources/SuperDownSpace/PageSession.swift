import AppKit
import SuperDownCore
import SuperDownEditor

/// La page ouverte dans une fenêtre de Space : lue et écrite en coordination avec les autres programmes (iCloud,
/// Nextcloud, un autre éditeur), jamais réécrite sans modification, enregistrée environ une seconde après la
/// dernière frappe. Elle suit son fichier s'il est renommé ou déplacé, et se recharge s'il change ailleurs alors
/// qu'elle n'a pas de modification en cours.
public final class PageSession: NSObject, NSFilePresenter {
    public enum ProtectionReason { case finderLocked, other }
    public private(set) var protectionReason: ProtectionReason?
    nonisolated static func readOnlyReason(locked: Bool, volumeReadOnly: Bool, writable: Bool) -> ProtectionReason? {
        if locked { return .finderLocked }
        return volumeReadOnly || !writable ? .other : nil
    }
    public func unlock() throws {
        let target = url.resolvingSymlinksInPath()
        try (target as NSURL).setResourceValue(false, forKey: .isUserImmutableKey)
        refreshWriteProtection()
        if protectionReason == .finderLocked { throw CocoaError(.fileWriteNoPermission) }
    }
    public private(set) var url: URL {
        didSet {
            presented.set(url.resolvingSymlinksInPath())
            editor.documentURL = url
            // Déplacée sur un autre volume : macOS y garde (ou non) des versions.
            keepsVersions = PageVersions.isSupported(url)
        }
    }
    /// Le chemin suivi, lisible depuis n'importe quel fil : macOS demande `presentedItemURL` hors du fil principal.
    private nonisolated let presented: LockedURL
    /// Les messages de macOS sur le fichier arrivent sur cette file, pas sur le fil principal : une écriture
    /// coordonnée faite depuis le fil principal (renommer la page ouverte) attend la réponse du suivi, et les deux
    /// s'attendraient l'un l'autre.
    private nonisolated let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.name = "SuperDown.PageSession"
        return q
    }()
    public let editor: EditorController
    private var hasBOM = false
    /// Le texte tel qu'il est sur le disque (lu ou écrit par nous).
    private(set) var savedText = ""
    private var saveTimer: Timer?
    private var registered = false
    /// Le fichier a été renommé ou déplacé (par la barre latérale, le Finder, un autre programme).
    public var onMove: ((URL, URL) -> Void)?
    /// Le fichier a disparu (mis à la Corbeille ailleurs).
    public var onDelete: (() -> Void)?
    /// Le fichier a changé ailleurs pendant qu'une modification était en cours (vu par macOS ou à la relecture avant
    /// d'écrire) : rien n'est écrit tant que `resolveConflict` n'a pas été appelé.
    public var onConflict: (() -> Void)?

    /// L'enregistrement a échoué (le premier échec d'une série : une seule alerte jusqu'au prochain succès).
    public var onSaveFailure: ((Error) -> Void)?
    public var onWriteProtectionChange: (() -> Void)?

    /// Le résultat d'un enregistrement.
    public enum SaveResult: Equatable, Sendable {
        /// Le texte est sur le disque (écrit, ou rien à écrire).
        case saved
        /// L'écriture a échoué : le texte est seulement dans l'éditeur et dans la copie de secours.
        case failed
        /// Le fichier a changé ailleurs : rien n'est écrit tant que le conflit n'est pas réglé.
        case conflict
    }

    /// La dernière erreur d'enregistrement, effacée au prochain succès (ENR-1).
    public private(set) var saveError: Error?
    /// La copie de secours de cette série d'échecs (dans Application Support de l'app), effacée au prochain succès.
    public private(set) var recoveryURL: URL?
    /// Un conflit est ouvert : le fichier a changé ailleurs alors que nous avions une modification (ENR-2, Q95).
    /// Aucune écriture automatique tant qu'il l'est.
    public private(set) var hasConflict = false
    /// Quand le conflit a été vu : il donne son nom au fichier « conflit ».
    private var conflictDate = Date()
    /// Le texte mis en sûreté ailleurs (Save a Copy…) alors que le fichier refusait l'écriture.
    private var copiedText: String?
    /// Le fichier est protégé (sans droit d'écriture, verrouillé dans le Finder, volume en lecture seule) : la page
    /// s'ouvre en lecture seule et n'est jamais écrite (Q97, ENR-4).
    public private(set) var isReadOnly = false
    /// Enregistrement automatique environ une seconde après la dernière frappe ; sinon seulement par ⌘S (Q93, Q96).
    public var autosaves = true {
        didSet {
            if !autosaves {
                saveTimer?.invalidate()
                saveTimer = nil
            }
        }
    }

    // MARK: Versions (Q152 10/11, ENR-7)

    /// macOS peut garder des versions de cette page (volume local, en écriture, APFS ou HFS+) : File › Page History….
    public private(set) var keepsVersions = false
    /// L'heure (remplacée dans les tests).
    var now: () -> Date = Date.init
    /// L'écart minimal entre deux versions gardées pendant qu'on écrit.
    var versionInterval = PageVersions.interval
    /// Quand cette session a gardé sa dernière version.
    private(set) var lastVersionAt: Date?
    /// Le fichier a reçu un texte qui n'est pas encore dans le magasin de versions (gardé en quittant la page).
    private(set) var hasUnversionedWrite = false
    /// La prochaine écriture garde d'abord le texte du disque, même si la dernière version est récente (Restore).
    private var versionBeforeNextWrite = false

    /// Où vont les copies de secours. Dans l'app : `~/Library/Application Support/<app>/Recovery` ; sous `swift test` :
    /// un dossier temporaire.
    nonisolated(unsafe) public static var recoveryFolder: URL = {
        if AppDefaults.isApp, let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "SuperDown"
            return support.appendingPathComponent(name, isDirectory: true).appendingPathComponent("Recovery", isDirectory: true)
        }
        return FileManager.default.temporaryDirectory.appendingPathComponent("superdown-tests/Recovery", isDirectory: true)
    }()

    public init(url: URL, editor: EditorController) throws {
        self.url = url
        // Chemin réel (sans lien symbolique) : c'est celui que la coordination compare.
        presented = LockedURL(url.resolvingSymlinksInPath())
        self.editor = editor
        super.init()
        // Les images de la page se lisent depuis son dossier (avant le texte : une seule mise en page).
        editor.documentURL = url
        let text = try read()
        savedText = text
        protectionReason = Self.protectionReason(for: url)
        isReadOnly = protectionReason != nil
        keepsVersions = PageVersions.isSupported(url)
        // L'éditeur sert à toutes les pages de la fenêtre : chaque page dit si on peut y écrire.
        editor.textView.isEditable = true
        editor.replaceAll(with: text)
        editor.textView.isEditable = !isReadOnly
        editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
        editor.textView.undoManager?.removeAllActions()
        NSFileCoordinator.addFilePresenter(self)
        registered = true
    }

    public var isEdited: Bool { editor.text != savedText }

    /// Le texte de l'éditeur est en sûreté : sur le disque, ou dans une copie choisie par la personne ; et aucun
    /// conflit n'attend de réponse. Sinon, quitter la page le perdrait.
    public var isSafe: Bool {
        guard !hasConflict else { return false }
        let text = editor.text
        return text == savedText || text == copiedText
    }

    /// Vrai si le fichier (la cible d'un lien symbolique) ne peut pas être écrit : droits, verrou du Finder, volume
    /// en lecture seule.
    nonisolated static func isWriteProtected(_ url: URL) -> Bool {
        protectionReason(for: url) != nil
    }

    nonisolated static func protectionReason(for url: URL) -> ProtectionReason? {
        let target = URL(fileURLWithPath: url.resolvingSymlinksInPath().path)
        let values = try? target.resourceValues(forKeys: [.volumeIsReadOnlyKey, .isUserImmutableKey])
        let writable = !FileManager.default.fileExists(atPath: target.path) || FileManager.default.isWritableFile(atPath: target.path)
        return readOnlyReason(locked: values?.isUserImmutable == true, volumeReadOnly: values?.volumeIsReadOnly == true, writable: writable)
    }

    /// Reprend les droits actuels sans recharger ni réécrire le texte.
    public func refreshWriteProtection() {
        let reason = Self.protectionReason(for: url)
        let changed = protectionReason != reason
        protectionReason = reason
        isReadOnly = reason != nil
        editor.textView.isEditable = !isReadOnly
        if changed { onWriteProtectionChange?() }
    }

    private func read() throws -> String {
        let data = try LibraryOperations.coordinateReading(url) { try Data(contentsOf: $0) }
        guard let (text, bom) = Self.decode(data) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        hasBOM = bom
        return text
    }

    /// Le texte d'un fichier UTF-8, et s'il commence par une marque d'ordre des octets (BOM).
    private nonisolated static func decode(_ data: Data) -> (String, Bool)? {
        let bom = data.starts(with: [0xEF, 0xBB, 0xBF])
        guard let text = String(data: bom ? data.dropFirst(3) : data, encoding: .utf8) else { return nil }
        return (text, bom)
    }

    /// Les octets à écrire pour `text` (avec la BOM si le fichier en avait une).
    private func encode(_ text: String) -> Data {
        var data = Data(hasBOM ? [0xEF, 0xBB, 0xBF] : [])
        data.append(Data(text.utf8))
        return data
    }

    /// Après chaque frappe : enregistrement dans environ une seconde (pas pendant un conflit).
    public func textDidChange() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard !hasConflict, autosaves, !isReadOnly else { return }
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.save() }
        }
    }

    /// Enregistre maintenant, seulement s'il y a une modification. Avant d'écrire, relit le fichier : s'il a changé
    /// ailleurs depuis notre dernière lecture ou écriture, rien n'est écrit et le conflit s'ouvre (ENR-2). Un échec
    /// d'écriture est rendu, retenu dans `saveError`, et le texte part dans une copie de secours (ENR-1).
    /// `notify` : prévenir par `onSaveFailure` au premier échec d'une série (non quand l'appelant montre déjà sa
    /// propre alerte, en quittant la page).
    @discardableResult
    public func save(notify: Bool = true) -> SaveResult {
        saveTimer?.invalidate()
        saveTimer = nil
        guard !hasConflict else { return .conflict }
        let text = editor.text
        guard text != savedText else {
            succeeded()
            return .saved
        }
        if isReadOnly {
            failed(CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path]), text: text, notify: notify)
            return .failed
        }
        let data = encode(text)
        let expected = encode(savedText)
        var coordError: NSError?
        var failure: Error?
        var changedElsewhere = false
        // Le texte du disque est gardé comme version avant d'être remplacé : au plus une fois toutes les 10 minutes,
        // ou juste avant d'écrire une version restaurée.
        let wantsVersion = keepsVersions
            && (versionBeforeNextWrite || PageVersions.isDue(last: lastVersionAt, now: now(), interval: versionInterval))
        var versioned: PageVersions.AddResult?
        NSFileCoordinator(filePresenter: self).coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            // Le fichier tel qu'il est maintenant : absent (effacé ou pas encore créé), on écrit ; autre que ce que
            // nous avons lu ou écrit, et autre que notre texte, quelqu'un l'a changé ailleurs.
            if let disk = try? Data(contentsOf: u), disk != expected {
                if disk == data { return }
                changedElsewhere = true
                return
            }
            let target = u.resolvingSymlinksInPath()
            if wantsVersion, let copy = PageVersions.stash(target) { versioned = PageVersions.add(copy, for: target) }
            // Dans la cible d'un lien symbolique, en gardant tags, attributs, droits et date de création (Q97).
            do { try Self.replaceContents(of: target, with: data) } catch { failure = error }
        }
        if changedElsewhere {
            enterConflict()
            return .conflict
        }
        if let versioned, versioned != .failed {
            lastVersionAt = now()
            versionBeforeNextWrite = false
        }
        if let error = failure ?? coordError {
            failed(error, text: text, notify: notify)
            return .failed
        }
        savedText = text
        hasUnversionedWrite = keepsVersions
        succeeded()
        return .saved
    }

    /// En quittant la page (autre page, fermeture, Quit) : si elle a été écrite depuis sa dernière version, son texte
    /// final est gardé comme version (sauf s'il est déjà le plus récent du magasin). Le fichier n'est pas touché.
    public func keepVersionOnLeave() {
        guard keepsVersions, hasUnversionedWrite, !hasConflict else { return }
        let result = try? LibraryOperations.coordinateReading(url) { u -> PageVersions.AddResult? in
            let target = u.resolvingSymlinksInPath()
            return PageVersions.stash(target).map { PageVersions.add($0, for: target) }
        }
        guard let result, result != .failed else { return }
        hasUnversionedWrite = false
        lastVersionAt = now()
    }

    /// Le texte d'une version (UTF-8, avec ou sans BOM) ; `nil` si ce n'est pas du texte UTF-8.
    public nonisolated static func text(ofVersion data: Data) -> String? { decode(data)?.0 }

    /// Restore : le texte d'une version remplace celui de l'éditeur comme une modification ordinaire (⌘Z la défait,
    /// pas de feuille de conflit) ; le texte actuel du disque est d'abord gardé comme version, puis la page est
    /// enregistrée (ou attend ⌘S). Faux si la page est en lecture seule ou a déjà ce texte.
    @discardableResult
    public func restore(_ text: String, actionName: String) -> Bool {
        guard !isReadOnly, text != editor.text else { return false }
        // Les dernières frappes vont d'abord sur le disque : elles seront dans la version gardée avant la restauration.
        if autosaves, isEdited, !hasConflict { save() }
        versionBeforeNextWrite = true
        editor.replaceAllUndoably(with: text, actionName: actionName)
        guard editor.text == text else {
            versionBeforeNextWrite = false
            return false
        }
        if autosaves, !hasConflict { save() }
        return true
    }

    /// Remplace le contenu du fichier sans perdre ce qui l'accompagne : le nouveau texte est écrit à part (sur le même
    /// volume), puis `replaceItemAt` l'échange avec l'ancien fichier en gardant ses métadonnées (tags du Finder,
    /// attributs étendus, droits, date de création). Si ça échoue, l'ancien fichier reste intact. Un fichier absent
    /// est simplement écrit.
    nonisolated static func replaceContents(of target: URL, with data: Data) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else { return try data.write(to: target, options: .atomic) }
        let folder = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: folder) }
        let temp = folder.appendingPathComponent(target.lastPathComponent)
        try data.write(to: temp)
        _ = try fm.replaceItemAt(target, withItemAt: temp)
    }

    /// Le texte est sur le disque : la série d'échecs se termine, sa copie de secours n'est plus utile.
    private func succeeded() {
        guard saveError != nil, editor.text == savedText else { return }
        saveError = nil
        copiedText = nil
        if let r = recoveryURL {
            try? FileManager.default.removeItem(at: r)
            recoveryURL = nil
        }
    }

    /// L'écriture a échoué : le texte va dans la copie de secours, puis la personne est prévenue (une fois par série).
    private func failed(_ error: Error, text: String, notify: Bool) {
        let first = saveError == nil
        // Une nouvelle série : une nouvelle copie (celle d'une série abandonnée par Discard reste telle quelle).
        if first { recoveryURL = nil }
        saveError = error
        writeRecoveryCopy(text)
        NSLog("SuperDown : enregistrement impossible (%@) : %@", url.lastPathComponent, error.localizedDescription)
        if first, notify { onSaveFailure?(error) }
    }

    /// La copie de secours, sur le disque local de l'app ; la même pour toute une série d'échecs.
    private func writeRecoveryCopy(_ text: String) {
        let folder = Self.recoveryFolder
        let target = recoveryURL ?? Self.datedURL(in: folder, stem: url.deletingPathExtension().lastPathComponent,
                                                  ext: url.pathExtension, label: nil, date: Date(), seconds: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encode(text).write(to: target, options: .atomic)
            recoveryURL = target
        } catch {
            NSLog("SuperDown : copie de secours impossible : %@", error.localizedDescription)
        }
    }

    // MARK: Conflit (ENR-2)

    private func enterConflict() {
        saveTimer?.invalidate()
        saveTimer = nil
        guard !hasConflict else { return }
        hasConflict = true
        conflictDate = Date()
        onConflict?()
    }

    /// Le nom du fichier « conflit » de ce conflit (« Nom (conflict 2026-11-14 15.32).md »).
    public var conflictCopyName: String { Self.conflictURL(for: url, date: conflictDate).lastPathComponent }

    /// Où poser la version écartée d'un conflit : à côté de la page, « Nom (conflict 2026-11-14 15.32).md », avec
    /// « 2 », « 3 »… si ce nom est déjà pris.
    public static func conflictURL(for url: URL, date: Date) -> URL {
        datedURL(in: url.deletingLastPathComponent(), stem: url.deletingPathExtension().lastPathComponent,
                 ext: url.pathExtension, label: L("conflict"), date: date, seconds: false)
    }

    /// « Nom (étiquette AAAA-MM-JJ HH.MM).ext », ou sans étiquette, libre dans `folder`.
    private static func datedURL(in folder: URL, stem: String, ext: String, label: String?, date: Date, seconds: Bool) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = seconds ? "yyyy-MM-dd HH.mm.ss" : "yyyy-MM-dd HH.mm"
        let stamp = label.map { "\($0) " } ?? ""
        let base = "\(stem) (\(stamp)\(f.string(from: date)))"
        func name(_ n: Int) -> String { (n == 1 ? base : "\(base) \(n)") + (ext.isEmpty ? "" : ".\(ext)") }
        var n = 1
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name(n)).path) { n += 1 }
        return folder.appendingPathComponent(name(n))
    }

    /// Règle le conflit sans rien détruire (Q95). `keepMine` : notre version reste à sa place et l'autre va dans le
    /// fichier « conflit » à côté. Sinon l'éditeur prend la version du disque, et la nôtre va dans ce fichier.
    @discardableResult
    public func resolveConflict(keepMine: Bool, notify: Bool = true) -> SaveResult {
        guard hasConflict else { return keepMine ? save(notify: notify) : .saved }
        let disk = try? LibraryOperations.coordinateReading(url) { try Data(contentsOf: $0) }
        let mine = encode(editor.text)
        let aside = keepMine ? disk : mine
        if let aside, disk != mine {
            let target = Self.conflictURL(for: url, date: conflictDate)
            do {
                try LibraryOperations.coordinateWriting(target) { try aside.write(to: $0, options: .withoutOverwriting) }
            } catch {
                // L'autre version ne peut pas être mise de côté : on n'écrase rien, le conflit reste ouvert.
                failed(error, text: editor.text, notify: notify)
                return .failed
            }
        }
        hasConflict = false
        if keepMine {
            // La version du disque devient la référence : l'écriture qui suit la remplace sans la voir comme un conflit.
            if let disk, let (text, _) = Self.decode(disk) { savedText = text }
            return save(notify: notify)
        }
        revertToDisk()
        return .saved
    }

    // MARK: Échec : les choix de la personne (ENR-1)

    /// Save a Copy… : le texte est écrit ailleurs ; il est alors en sûreté, même si le fichier refuse toujours.
    public func saveCopy(to target: URL) throws {
        let text = editor.text
        let data = encode(text)
        try LibraryOperations.coordinateWriting(target) { try data.write(to: $0, options: .atomic) }
        copiedText = text
    }

    /// Discard : l'éditeur revient au texte du disque ; la copie de secours reste, au cas où (`recoveryURL`).
    public func discardChanges() {
        saveTimer?.invalidate()
        saveTimer = nil
        hasConflict = false
        saveError = nil
        copiedText = nil
        if isEdited { editor.replaceAll(with: savedText) }
    }

    /// Le fichier a été renommé par nous (barre latérale, titre) : la suite s'écrit au nouveau chemin.
    public func fileMoved(to newURL: URL) { url = newURL }

    /// La page vient d'être renommée ou dupliquée par nous : ses liens d'images ont été réécrits sur le disque
    /// (`Page/a.png` → `Titre/a.png`). L'éditeur reprend ce texte tout de suite, sans attendre l'avis de macOS ;
    /// une modification pas encore enregistrée garde le texte de l'éditeur, liens réécrits de la même façon.
    public func adoptRewrittenLinks(from oldTitle: String, to newTitle: String) {
        guard DocumentKind(url: url)?.isMarkdown == true else { return }
        guard oldTitle != newTitle, let disk = try? read(), disk != savedText else { return }
        let edited = isEdited
        savedText = disk
        if !edited {
            editor.replaceAll(with: disk)
        } else if let rewritten = ImageLinks.rewritten(editor.text, folder: oldTitle, to: newTitle) {
            editor.replaceAll(with: rewritten)
        }
    }

    /// Reprend le texte du disque (conflit : « Use the Other Version »).
    public func revertToDisk() {
        guard let text = try? read() else { return }
        savedText = text
        hasConflict = false
        editor.replaceAll(with: text)
        succeeded()
    }

    /// Cesse de suivre le fichier sans l'écrire (il a été effacé, ou la personne l'a mis à la Corbeille) ; un texte
    /// pas en sûreté part d'abord dans la copie de secours.
    public func abandon() {
        saveTimer?.invalidate()
        saveTimer = nil
        if !isSafe { writeRecoveryCopy(editor.text) }
        if registered {
            NSFileCoordinator.removeFilePresenter(self)
            registered = false
        }
    }

    /// Enregistre (sans alerte : la page est quittée, son texte a déjà été mis en sûreté) et cesse de suivre le fichier.
    public func close() {
        saveTimer?.invalidate()
        saveTimer = nil
        if !hasConflict { _ = save(notify: false) }
        keepVersionOnLeave()
        if registered {
            NSFileCoordinator.removeFilePresenter(self)
            registered = false
        }
    }

    // MARK: NSFilePresenter

    public nonisolated var presentedItemURL: URL? { presented.get() }
    public nonisolated var presentedItemOperationQueue: OperationQueue { queue }

    public nonisolated func presentedItemDidMove(to newURL: URL) {
        presented.set(newURL)
        onMainRunLoop {
            MainActor.assumeIsolated {
                let old = self.url
                guard old.standardizedFileURL != newURL.standardizedFileURL else { return }
                self.url = newURL
                self.onMove?(old, newURL)
            }
        }
    }

    public nonisolated func presentedItemDidChange() {
        onMainRunLoop {
            MainActor.assumeIsolated { self.changedElsewhere() }
        }
    }

    /// Le fichier a changé ailleurs : sans modification en cours, la page reprend son texte ; sinon conflit.
    private func changedElsewhere() {
        refreshWriteProtection()
        guard !hasConflict, let text = try? read(), text != savedText else { return }
        if isEdited {
            if text == editor.text {
                savedText = text
            } else {
                enterConflict()
            }
        } else {
            savedText = text
            editor.replaceAll(with: text)
        }
    }

    /// Un autre programme veut lire le fichier : l'enregistrement en attente se fera dans la seconde (attendre le
    /// fil principal ici pourrait bloquer).
    public nonisolated func savePresentedItemChanges(completionHandler: @escaping @Sendable (Error?) -> Void) {
        completionHandler(nil)
    }

    /// macOS annonce un effacement. Un autre programme qui remplace le fichier par une écriture coordonnée
    /// « atomique » (`.forReplacing`) passe aussi par ici (ENR-12) : on attend la fin de son écriture, puis on
    /// regarde si le fichier est encore là. Encore là : c'est une modification ; parti : un effacement.
    public nonisolated func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable (Error?) -> Void) {
        let watched = presented.get()
        onMainRunLoop {
            MainActor.assumeIsolated {
                self.saveTimer?.invalidate()
                self.saveTimer = nil
            }
        }
        completionHandler(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            // Une lecture coordonnée passe après l'écriture en cours.
            var err: NSError?
            NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: watched, options: .withoutChanges, error: &err) { _ in }
            onMainRunLoop {
                MainActor.assumeIsolated { self.deletionNoticed() }
            }
        }
    }

    private func deletionNoticed() {
        guard registered else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            changedElsewhere()
            if isEdited, autosaves, !hasConflict { textDidChange() }
        } else {
            onDelete?()
        }
    }
}

/// Une adresse protégée par un verrou.
nonisolated final class LockedURL: @unchecked Sendable {
    private let lock = NSLock()
    private var value: URL
    init(_ v: URL) { value = v }
    func get() -> URL { lock.withLock { value } }
    func set(_ v: URL) { lock.withLock { value = v } }
}

/// Exécute un bloc sur la boucle d'événements principale (depuis n'importe quel fil). Contrairement à
/// `DispatchQueue.main.async`, il passe aussi pendant une boucle imbriquée (feuille modale, attente d'un test).
nonisolated func onMainRunLoop(_ block: @escaping @Sendable () -> Void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, block)
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

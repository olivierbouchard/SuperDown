import AppKit
import FinderSync
import ServiceManagement
import SuperDownCore
import SuperDownEditor
import SuperDownSpace
import SwiftUI

/// SuperDown › Settings… (⌘,), au format commun des apps du propriétaire (guide, chapitre 4) : 820 × 640,
/// barre latérale fixe, panneau aux coins arrondis, formulaire groupé. Créée à l'ouverture et libérée
/// à la fermeture, pour ne pas garder SwiftUI en mémoire.
final class SettingsWindow: NSObject, NSWindowDelegate {
    private static var current: NSWindow?
    private static let delegate = SettingsWindow()

    @objc static func show(_ sender: Any?) {
        if let current {
            current.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: SettingsView())
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        // Le nom de la fenêtre reste pour macOS (menu Window, VoiceOver), sans être dessiné : à sa place, le nom de la
        // page choisie, au-dessus du panneau (`SettingsPageTitle`), comme dans System Settings.
        window.title = L("SuperDown Settings")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 820, height: 640 + SettingsPageTitle.height))
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        window.center()
        window.makeKeyAndOrderFront(nil)
        current = window
    }

    func windowWillClose(_ notification: Notification) {
        SettingsWindow.current?.contentViewController = nil
        SettingsWindow.current = nil
    }
}

/// Langue choisie dans l'app (vide : celle de macOS), prise en compte au prochain lancement.
enum AppLanguage {
    static var current: String {
        (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String])?
            .first ?? ""
    }

    static func set(_ code: String) {
        if code.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
    }
}

@Observable
final class SettingsModel {
    static let shared = SettingsModel()
    var language = AppLanguage.current {
        didSet { AppLanguage.set(language) }
    }
    let languageAtLaunch = AppLanguage.current
    var appearance = AppAppearance.current {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: AppAppearance.key)
            AppAppearance.apply()
        }
    }
    var iconStyle = AppIconStyle.current {
        didSet {
            UserDefaults.standard.set(iconStyle.rawValue, forKey: AppIconStyle.key)
            AppIconStyle.apply()
        }
    }
    /// « Open SuperDown when you log in » : `SMAppService.mainApp` (System Settings › General › Login Items), lu et
    /// changé hors du fil principal (Q27).
    let launchAtLogin = LoginItemSwitch(backend: .system)
    /// SuperDown est-il l'app par défaut des `.md` : lu hors du fil principal (Q27).
    let defaultApp = DefaultAppStatus(backend: .system)
    var defaultAppError: String?
    var showOtherFiles = Preferences.showOtherFiles {
        didSet { Preferences.showOtherFiles = showOtherFiles }
    }
    var showHiddenFiles = Preferences.showHiddenFiles {
        didSet { Preferences.showHiddenFiles = showHiddenFiles }
    }
    /// « Show “Open in SuperDown” in Finder » : lu et changé hors du fil principal (gel de la 0.8.0).
    let finderExtension = FinderExtensionSwitch(backend: .system)

    func makeDefaultApp() {
        let type = DefaultApp.markdownContentType
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { [weak self] error in
            DispatchQueue.main.async {
                if let error {
                    self?.defaultAppError = error.localizedDescription
                } else {
                    self?.defaultAppError = nil
                }
                self?.defaultApp.refresh()
            }
        }
    }
    var fontSize = Double(Preferences.fontSize) {
        didSet { Preferences.fontSize = CGFloat(fontSize) }
    }
    var font = Preferences.font {
        didSet { Preferences.font = font }
    }
    /// View › Full Width passe aussi par ici, pour que les réglages ouverts suivent.
    var fullWidth = Preferences.fullWidth {
        didSet { Preferences.fullWidth = fullWidth }
    }
    var spellCheck = Preferences.spellCheck {
        didSet { Preferences.spellCheck = spellCheck }
    }
    var smartPunctuation = Preferences.smartPunctuation {
        didSet { Preferences.smartPunctuation = smartPunctuation }
    }
    var remoteImages = Preferences.remoteImages {
        didSet { Preferences.remoteImages = remoteImages }
    }
    var autosaveNetworkVolumes = Preferences.savePolicy.autosaveNetworkVolumes {
        didSet { Preferences.savePolicy.autosaveNetworkVolumes = autosaveNetworkVolumes }
    }
    var autosaveCodeAndText = Preferences.savePolicy.autosaveCodeAndText {
        didSet { Preferences.savePolicy.autosaveCodeAndText = autosaveCodeAndText }
    }

    // MARK: Updates

    var updateInterval = UpdatePreferences.interval {
        didSet { UpdatePreferences.interval = updateInterval }
    }
    var updateNotify = UpdatePreferences.notify {
        didSet { UpdatePreferences.notify = updateNotify }
    }

    // MARK: Spaces

    private(set) var spaces: [Space] = []
    /// Change à chaque modification d'un Space (nom, emplacements) : `Space` n'est pas observable.
    private(set) var spacesRevision = 0
    var selectedSpaceID: UUID? {
        didSet { if selectedSpaceID != oldValue { nameDraft = selectedSpace?.name ?? "" } }
    }
    var selectedSpace: Space? { spaces.first { $0.id == selectedSpaceID } }
    /// Le nom en cours de frappe, enregistré à Entrée ou en quittant le champ.
    var nameDraft = ""
    var launchSpace = Preferences.launchSpace {
        didSet { Preferences.launchSpace = launchSpace }
    }
    var newPagePlacement = Preferences.newPagePlacement {
        didSet { Preferences.newPagePlacement = newPagePlacement }
    }
    var updatesLinks = Preferences.updatesLinks {
        didSet { Preferences.updatesLinks = updatesLinks }
    }
    var enabledViewers = Preferences.enabledViewers
    func setViewer(_ family: ViewerFamily, enabled: Bool) {
        Preferences.setViewer(family, enabled: enabled)
        enabledViewers = Preferences.enabledViewers
    }
    @ObservationIgnored private var spacesObserver: (any NSObjectProtocol)?

    init() {
        reloadSpaces()
        spacesObserver = NotificationCenter.default.addObserver(forName: SpaceStore.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSpaces() }
        }
    }

    func reloadSpaces() {
        spaces = SpaceStore.shared.spaces
        spacesRevision += 1
        if selectedSpace == nil { selectedSpaceID = spaces.first?.id }
        nameDraft = selectedSpace?.name ?? ""
        if let id = launchSpace, !spaces.contains(where: { $0.id == id }) { launchSpace = nil }
    }

    func commitName() {
        guard let space = selectedSpace, nameDraft != space.name else { return }
        try? space.rename(nameDraft)
        SpaceStore.shared.save()
        SpaceWindows.shared.spaceChanged(space)
    }

    func removeExternal(_ url: URL) {
        guard let space = selectedSpace else { return }
        space.removeExternal(url)
        SpaceStore.shared.save()
        SpaceWindows.shared.spaceChanged(space)
    }
}

/// Les onglets, dans l'ordre des autres apps du propriétaire : General en premier, Updates en dernier.
extension SuperDownSettingsTab: @MainActor SettingsTab {
    var title: String { L(rawValue) }
    static var groups: [SettingsTabGroup<Self>] {
        [SettingsTabGroup(nil, [.general]),
         SettingsTabGroup(L("Documents"), [.editor, .spaces, .viewers]),
         SettingsTabGroup(L("SuperDown"), [.updates])]
    }
}

private struct SettingsView: View {
    @Bindable private var model = SettingsModel.shared
    @Bindable private var selection = SettingsSelection.shared

    var body: some View {
        SettingsShell(selection: $selection.tab, groups: SuperDownSettingsTab.groups) { tab in
            switch tab {
            case .general: GeneralTab(model: model)
            case .editor: EditorTab(model: model)
            case .spaces: SpacesTab(model: model)
            case .viewers: ViewersTab(model: model)
            case .updates: UpdatesTab(model: model)
            }
        }
        // La barre de titre (transparente) est comptée ici, une fois pour toutes (guide, chapitre 8).
        .padding(.top, SettingsPageTitle.height)
        .overlay(alignment: .topTrailing) { SettingsPageTitle(title: selection.tab.title) }
        .ignoresSafeArea()
    }
}

/// Le nom de la page choisie dans la barre de titre, au-dessus du panneau, comme dans System Settings ; rien au-dessus
/// de la barre latérale. Dans la police du titre d'une fenêtre, estompé avec elle.
private struct SettingsPageTitle: View {
    /// La hauteur d'une barre de titre sans barre d'outils.
    static let height: CGFloat = 32
    let title: String
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(appearsActive ? .primary : .tertiary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 16) // le bord du panneau
            .frame(width: SettingsShell<SuperDownSettingsTab, EmptyView>.paneWidth, height: Self.height, alignment: .leading)
            .allowsHitTesting(false) // la fenêtre se traîne encore par là
    }
}

private struct GeneralTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section(L("Language")) {
                SettingPicker(L("Language"), detail: L("The language of menus and buttons."), selection: $model.language) {
                    Text(L("Same as macOS")).tag("")
                    Text(verbatim: "English").tag("en")
                    Text(verbatim: "Français").tag("fr")
                }
                if model.language != model.languageAtLaunch {
                    HStack {
                        Text(L("The new language applies the next time SuperDown opens."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Relaunch Now")) { Relauncher.shared.relaunch() }
                            .controlSize(.small)
                    }
                }
            }
            Section(L("Appearance")) {
                SettingPicker(L("Appearance"), selection: $model.appearance) {
                    ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                SettingPicker(L("App Icon"), detail: L("In the Dock while SuperDown is open. Automatic follows the macOS icon style."), selection: $model.iconStyle) {
                    ForEach([AppIconStyle.light, .dark, .automatic], id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section("SuperDown") {
                SettingToggle(L("Open SuperDown when you log in"), isOn: Binding(
                    get: { model.launchAtLogin.isOn },
                    set: { model.launchAtLogin.isOn = $0 }
                ))
                    .disabled(model.launchAtLogin.isUnavailable)
                if model.launchAtLogin.requiresApproval {
                    HStack {
                        Text(L("macOS is waiting for your approval in System Settings."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("Open Login Items Settings…")) { SMAppService.openSystemSettingsLoginItems() }
                            .controlSize(.small)
                    }
                }
                if let message = model.launchAtLogin.error {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if model.defaultApp.isDefault == true {
                    Text(L("SuperDown is the default app for .md files"))
                        .foregroundStyle(.secondary)
                } else {
                    Button(L("Make SuperDown the Default for .md Files")) {
                        model.makeDefaultApp()
                    }
                    .disabled(model.defaultApp.isDefault == nil)
                }
                if let message = model.defaultAppError {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                SettingToggle(L("Show Other Files"), isOn: $model.showOtherFiles)
                SettingToggle(L("Show Hidden Files"), isOn: $model.showHiddenFiles)
                SettingToggle(L("Show “Open in SuperDown” in Finder"), isOn: Binding(
                    get: { model.finderExtension.isOn },
                    set: { model.finderExtension.isOn = $0 }
                ))
                    .disabled(model.finderExtension.isUnavailable)
                if let other = model.finderExtension.otherCopy {
                    Text(String(format: L("Another copy of SuperDown at %@ provides the Finder menu."), other))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        // Pas de `.scrollDisabled` (guide commun, chapitre 4) : une ligne de plus (« Relaunch Now », approbation de
        // macOS) serait rognée sans pouvoir défiler.
        .onAppear {
            model.launchAtLogin.refresh()
            model.defaultApp.refresh()
            model.finderExtension.refresh()
        }
    }
}

private struct EditorTab: View {
    @Bindable var model: SettingsModel
    private static let sizes: [Double] = [13, 14, 15, 16, 17, 18, 20, 22]

    var body: some View {
        Form {
            Section(L("Text")) {
                SettingPicker(L("Width"), detail: L("Full Width uses the whole window for every page. Also in View › Full Width."), selection: $model.fullWidth) {
                    Text(L("Normal")).tag(false)
                    Text(L("Full Width")).tag(true)
                }
                SettingPicker(L("Font"), selection: $model.font) {
                    Text(L("Default")).tag(EditorFont.default)
                    Text(L("Serif")).tag(EditorFont.serif)
                    Text(L("Mono")).tag(EditorFont.mono)
                }
                SettingPicker(L("Text Size"), detail: L("The size of body text in documents. Headings follow."), selection: $model.fontSize) {
                    ForEach(Self.sizes, id: \.self) { Text(verbatim: "\(Int($0)) pt").tag($0) }
                }
                // Dans « Text » plutôt qu'une section « Images » à part : avec elle, le panneau dépassait la fenêtre de
                // 30 pt (638 pour 608, mesuré hors écran) et la dernière ligne était coupée.
                SettingPicker(L("Load Remote Images"), detail: L("Images from the web tell their site when you open the page. In Spaces: not in a page opened on its own."), selection: $model.remoteImages) {
                    Text(L("In Spaces")).tag(RemoteImages.inSpaces)
                    Text(L("Always")).tag(RemoteImages.always)
                    Text(L("Never")).tag(RemoteImages.never)
                }
            }
            Section(L("Typing")) {
                SettingToggle(L("Check spelling while typing"), isOn: $model.spellCheck)
                SettingToggle(L("Smart quotes and dashes"), detail: L("Types “ ” instead of \" and — instead of --."), isOn: $model.smartPunctuation)
            }
            Section(L("Saving")) {
                SettingToggle(L("Save automatically on network volumes"), detail: L("SMB, NFS, AFP and WebDAV. Off: press ⌘S to save."), isOn: $model.autosaveNetworkVolumes)
                SettingToggle(L("Save code and plain text automatically"), detail: L("Markdown pages always save automatically. Off: press ⌘S to save."), isOn: $model.autosaveCodeAndText)
            }
        }
        .formStyle(.grouped)
    }
}

/// La liste des Spaces à gauche, les détails de celui choisi à droite, puis les réglages communs à tous.
private struct SpacesTab: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: $model.selectedSpaceID) {
                        ForEach(model.spaces) { space in
                            Text(verbatim: space.name).tag(space.id)
                        }
                    }
                    .id(model.spacesRevision)
                    Divider()
                    HStack(spacing: 0) {
                        Button { SpaceMenuTarget.shared.newSpace(nil) } label: {
                            Image(systemName: "plus").frame(width: 24, height: 20)
                        }
                        .help(L("New Space…"))
                        Button { model.selectedSpace.map(SpaceMenuTarget.shared.remove) } label: {
                            Image(systemName: "minus").frame(width: 24, height: 20)
                        }
                        .help(L("Remove Space from SuperDown…"))
                        .disabled(model.selectedSpace == nil)
                        Spacer()
                    }
                    .buttonStyle(.borderless)
                    .padding(4)
                }
                .frame(width: 190)
                Divider()
                if let space = model.selectedSpace {
                    SpaceDetails(model: model, space: space)
                } else {
                    Text(L("No Spaces yet. Click + to choose a folder."))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 340)
            Divider()
            Form {
                Section(L("All Spaces")) {
                    SettingPicker(L("When SuperDown opens"), selection: $model.launchSpace) {
                        Text(L("Reopen the last Spaces")).tag(UUID?.none)
                        ForEach(model.spaces) { space in
                            Text(String(format: L("Always open “%@”"), space.name)).tag(UUID?.some(space.id))
                        }
                    }
                    SettingPicker(L("New pages (⌘N) go"), selection: $model.newPagePlacement) {
                        Text(L("Next to the open page")).tag(NewPagePlacement.besideOpenPage)
                        Text(L("At the top of the Space")).tag(NewPagePlacement.top)
                    }
                    SettingToggle(L("Update links when pages are renamed or moved"),
                                  detail: L("Links in other pages of the Space follow the page."), isOn: $model.updatesLinks)
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct SpaceDetails: View {
    @Bindable var model: SettingsModel
    let space: Space
    @FocusState private var editingName: Bool

    var body: some View {
        let _ = model.spacesRevision
        Form {
            Section {
                TextField(L("Name"), text: $model.nameDraft)
                    .focused($editingName)
                    .onSubmit { model.commitName() }
                    .onChange(of: editingName) { _, editing in if !editing { model.commitName() } }
                LabeledContent {
                    Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([space.root.url]) }
                        .controlSize(.small)
                } label: {
                    Described(L("Main Folder"), (space.root.url.path as NSString).abbreviatingWithTildeInPath)
                }
            }
            Section {
                ForEach(space.externals, id: \.url) { location in
                    LabeledContent {
                        Button { model.removeExternal(location.url) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .help(L("Remove from the Space"))
                    } label: {
                        Described(location.name, (location.url.path as NSString).abbreviatingWithTildeInPath)
                    }
                }
                LabeledContent {
                    Button(L("Add Folder…")) { SpaceMenuTarget.shared.addFolder(to: space) }
                        .controlSize(.small)
                } label: {
                    Described(L("Other Folders"),
                              L("Folders on this Mac, each in its own section of the Space. Their files stay where they are."))
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Les familles de fichiers que la barre latérale montre par Quick Look, en lecture seule (Show Other Files).
private struct ViewersTab: View {
    @Bindable var model: SettingsModel

    private static func title(_ family: ViewerFamily) -> String {
        switch family {
        case .images: L("Images")
        case .pdf: L("PDF")
        case .office: L("Office Documents")
        case .media: L("Video and Audio")
        case .text: L("Text and Code")
        case .diagrams: L("Mermaid Diagrams")
        }
    }

    private static func detail(_ family: ViewerFamily) -> String {
        switch family {
        case .images: L("PNG, JPEG, HEIC, GIF, SVG…")
        case .pdf: L("PDF documents.")
        case .office: L("Word, Excel, PowerPoint, Pages, Numbers, Keynote and RTF.")
        case .media: L("Movies and sound files.")
        case .text: L("Plain text, JSON, CSV, source code…")
        case .diagrams: L(".mmd and .mermaid files, drawn by SuperDown.")
        }
    }

    var body: some View {
        Form {
            Section(L("Quick Look")) {
                ForEach(ViewerFamily.allCases, id: \.self) { family in
                    SettingToggle(Self.title(family), detail: Self.detail(family),
                                  isOn: Binding(get: { model.enabledViewers.contains(family) },
                                                set: { model.setViewer(family, enabled: $0) }))
                }
                Text(L("Clicking a file in the sidebar shows it here instead of the page, read-only. Other files show their icon, with Open With… and Show in Finder."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct UpdatesTab: View {
    @Bindable var model: SettingsModel
    private var center: UpdateCenter { UpdateCenter.shared }

    var body: some View {
        Form {
            if !Updater.isConfigured {
                // Copie compilée sans adresse de mises à jour (dépôt public sans Local.xcconfig complet).
                Section(L("SuperDown Updates")) {
                    Text(L("This copy of SuperDown does not check for updates."))
                        .foregroundStyle(.secondary)
                    LabeledContent(L("Version")) { Text(verbatim: Updater.currentVersion) }
                }
            } else {
                Section(L("SuperDown Updates")) {
                    SettingPicker(L("Check for updates"), selection: $model.updateInterval) {
                        Text(L("When SuperDown opens")).tag(UpdatePreferences.atLaunch)
                        Text(L("Every hour")).tag(1)
                        Text(L("Every day")).tag(24)
                        Text(L("Every week")).tag(168)
                        Text(L("Never")).tag(0)
                    }
                    SettingToggle(L("Notify me when a new version is available"),
                                  detail: L("macOS asks once for permission to show notifications."),
                                  isOn: $model.updateNotify)
                    NotificationPermissionRow(permission: center.notifications)
                    LabeledContent {
                        HStack {
                            if center.busy { ProgressView().controlSize(.small) }
                            Button(L("Check Now")) { Task { await center.check(interactive: true) } }
                                .disabled(center.busy)
                        }
                    } label: {
                        Described(L("Last checked"), center.lastCheck > 0
                                  ? Date(timeIntervalSince1970: center.lastCheck).formatted(date: .abbreviated, time: .shortened)
                                  : L("Never"))
                    }
                    LabeledContent(L("Version")) { Text(verbatim: Updater.currentVersion) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension LoginItemSwitch.Backend {
    /// Les vrais appels à `SMAppService.mainApp` (questions à `smd`) : jamais sur le fil principal.
    static let system = LoginItemSwitch.Backend(
        status: {
            switch SMAppService.mainApp.status {
            case .enabled: .enabled
            case .requiresApproval: .requiresApproval
            case .notFound: .notFound
            default: .notRegistered
            }
        },
        setEnabled: { enabled in
            do {
                if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    )
}

extension DefaultAppStatus.Backend {
    /// La vraie question à LaunchServices (`NSWorkspace.urlForApplication`) : jamais sur le fil principal.
    static let system = DefaultAppStatus.Backend(isDefault: {
        DefaultApp.isDefault(
            defaultAppURL: NSWorkspace.shared.urlForApplication(toOpen: DefaultApp.markdownContentType),
            bundleURL: Bundle.main.bundleURL,
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    })
}

extension FinderExtensionSwitch.Backend {
    /// Les vrais appels à macOS, jamais sur le fil principal. L'état vient de `pluginkit` (la copie élue de
    /// l'extension, celle que le Finder utilise, Q34), plus de `FIFinderSyncController.isExtensionEnabled`, qui ne
    /// parle que de la copie de cette app et attend sans limite un service XPC (gel de la 0.8.0).
    static let system = FinderExtensionSwitch.Backend(
        state: {
            FinderExtensionState.parse(electedListing: pluginkit(["-m", "-v", "-i", extensionID]),
                                       ownAppex: ownAppex, home: NSHomeDirectory())
        },
        setEnabled: { enabled in
            // Inscrire notre copie (sans effet si elle l'est déjà), puis changer le choix de toutes les copies.
            _ = pluginkit(["-a", ownAppex])
            _ = pluginkit(["-e", enabled ? "use" : "ignore", "-i", extensionID])
        },
        showManagement: { FIFinderSyncController.showExtensionManagementInterface() }
    )

    nonisolated private static var extensionID: String { (Bundle.main.bundleIdentifier ?? "com.example.superdown") + ".FinderSync" }
    nonisolated private static var ownAppex: String {
        (Bundle.main.builtInPlugInsURL ?? Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns"))
            .appendingPathComponent("SuperDownFinderSync.appex").path
    }

    /// Lance `/usr/bin/pluginkit` et rend sa sortie (vide s'il ne se lance pas).
    nonisolated private static func pluginkit(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

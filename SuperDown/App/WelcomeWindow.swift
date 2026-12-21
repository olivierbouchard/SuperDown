import AppKit
import SuperDownCore
import SuperDownEditor
import SuperDownSpace
import SwiftUI

/// L'assistant de premier lancement, au format commun des apps du propriétaire (guide, chapitre 4 ; modèle :
/// l'assistant d’une autre app) : 580 × 472 (440 de contenu sous la barre de titre transparente), en-tête (icône,
/// « Welcome to SuperDown », « Step x of 3 »), traits, « Skip Setup » / Back / Continue.
/// Trois étapes : bienvenue et langue, premier Space, police et largeur. Ouvert au premier lancement, et par
/// SuperDown › Welcome to SuperDown…. Fermer la fenêtre vaut « Skip Setup ».
final class WelcomeWindow: NSObject, NSWindowDelegate {
    private static var current: NSWindow?
    private static let delegate = WelcomeWindow()
    /// SuperDown est en train de quitter : ce n'est pas l'utilisateur qui ferme l'assistant.
    private static var terminating = false
    private static var observer: Any?

    @objc static func show(_ sender: Any?) {
        NSApp.activate()
        if let current {
            current.makeKeyAndOrderFront(nil)
            return
        }
        // Reprise à l'étape où l'on était (relance pour la langue, ou app quittée en cours de route).
        let model = WelcomeModel.shared
        model.step = WelcomeModel.Step(rawValue: UserDefaults.standard.integer(forKey: WelcomeModel.stepKey)) ?? .welcome
        model.prepare()
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                              object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { terminating = true }
            }
        }
        // Taille fixe : le contrôleur SwiftUI ne la recalcule pas (il ajoutait la barre de titre au premier survol).
        let hosting = NSHostingController(rootView: WelcomeView())
        hosting.sizingOptions = []
        let window = NSWindow(contentViewController: hosting)
        window.title = L("Welcome to SuperDown")
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        window.setContentSize(NSSize(width: 580, height: 472))
        window.center()
        window.makeKeyAndOrderFront(nil)
        // Au lancement, macOS peut refuser le premier plan à une app qui vient de s'ouvrir : on la met devant quand même.
        window.orderFrontRegardless()
        current = window
    }

    static func close() { current?.close() }

    func windowWillClose(_ notification: Notification) {
        if !WelcomeWindow.terminating {
            WelcomeModel.shared.markDone()
            // Passé au premier lancement : un document vide, comme un lancement ordinaire sans Space.
            if SpaceWindows.shared.controllers.isEmpty && NSDocumentController.shared.documents.isEmpty {
                DispatchQueue.main.async { NSDocumentController.shared.newDocument(nil) }
            }
        }
        WelcomeWindow.current?.contentViewController = nil
        WelcomeWindow.current = nil
    }
}

@Observable
final class WelcomeModel {
    static let shared = WelcomeModel()
    static let doneKey = "welcomeDone"
    static let stepKey = "welcomeStep"

    enum Step: Int, CaseIterable {
        case welcome, space, editor
    }

    /// Le premier Space : un nouveau dossier « SuperDown » dans Documents, un dossier existant, ou ceux déjà là.
    enum SpaceChoice: Hashable {
        case create, existing, keep
    }

    var step: Step = .welcome {
        didSet { UserDefaults.standard.set(step.rawValue, forKey: Self.stepKey) }
    }
    var language = AppLanguage.current
    let languageAtLaunch = AppLanguage.current
    var spaceChoice = SpaceChoice.create
    var existingFolder: URL?
    private(set) var hasSpaces = false

    static var isDone: Bool { UserDefaults.standard.bool(forKey: doneKey) }

    /// Documents, ou le dossier donné aux bancs (`-SuperDownDocumentsFolder <chemin>`), pour ne rien créer dans le
    /// vrai dossier Documents du second Mac.
    static var documents: URL {
        if let path = UserDefaults.standard.string(forKey: "SuperDownDocumentsFolder") { return URL(fileURLWithPath: path) }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// À chaque ouverture : avec des Spaces déjà là (assistant rouvert), les garder est le choix proposé.
    func prepare() {
        hasSpaces = !SpaceStore.shared.spaces.isEmpty
        spaceChoice = hasSpaces ? .keep : .create
        existingFolder = nil
    }

    var canContinue: Bool { step != .space || spaceChoice != .existing || existingFolder != nil }

    func go(_ delta: Int) {
        step = Step(rawValue: step.rawValue + delta) ?? step
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Choose")
        panel.message = L("Choose the folder of your first Space. Its pages are the .md files inside.")
        if panel.runModal() == .OK, let url = panel.url {
            existingFolder = url
            spaceChoice = .existing
        }
    }

    /// « Done » : le premier Space est créé (ou ajouté) et ouvert, puis l'assistant se ferme.
    func finish() {
        var opened: (Space, URL?)?
        switch spaceChoice {
        case .create:
            let french = (language.isEmpty ? Bundle.main.preferredLocalizations.first : language) == "fr"
            if let (folder, page) = try? LibraryOperations.createStarterFolder(
                in: Self.documents, named: "SuperDown",
                pageTitle: french ? "Bien démarrer" : "Getting Started",
                text: french ? GettingStarted.french : GettingStarted.english) {
                opened = (SpaceStore.shared.space(forRoot: folder), page)
            }
        case .existing:
            if let folder = existingFolder { opened = (SpaceStore.shared.space(forRoot: folder), nil) }
        case .keep:
            break
        }
        markDone()
        if let (space, page) = opened {
            // Le document vide éventuellement ouvert au lancement n'a plus de raison d'être.
            for doc in NSDocumentController.shared.documents where doc.fileURL == nil && !doc.isDocumentEdited { doc.close() }
            SpaceWindows.shared.open(space, page: page)
        }
        WelcomeWindow.close()
    }

    func markDone() {
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        UserDefaults.standard.removeObject(forKey: Self.stepKey)
    }
}

/// La page de départ du dossier « SuperDown » : ce qu'il faut savoir pour commencer, à essayer sur place.
enum GettingStarted {
    static let english = """
    Welcome to SuperDown. Each page is a plain `.md` file in this folder: any app can open it, and it stays yours.

    ## Write

    Type as usual: the markdown symbols stay hidden. At the start of a line:

    - `- ` makes a list, `[] ` a to-do, `1. ` a numbered list
    - `# ` makes a heading, `> ` a toggle, `" ` a quote, `---` a divider
    - `/` opens a menu with every kind of block
    - Paste or drop an image, or type `/image`: it is kept in a folder next to the page

    - [ ] Try it: tick this box with ⌘↩

    ## Organize

    - ⌘N makes a new page. Its title is the file name.
    - Drag a page onto another one in the sidebar to make it a subpage.
    - ⇧⌘F searches every page of the Space.

    ## Make it yours

    Font, width and the rest are in SuperDown › Settings… (⌘,).
    """

    static let french = """
    Bienvenue dans SuperDown. Chaque page est un simple fichier `.md` dans ce dossier : n'importe quelle app peut l'ouvrir, et il reste à vous.

    ## Écrire

    Tapez comme d'habitude : les symboles markdown restent cachés. En début de ligne :

    - `- ` fait une liste, `[] ` une tâche, `1. ` une liste numérotée
    - `# ` fait un titre, `> ` un bloc repliable, `" ` une citation, `---` un séparateur
    - `/` ouvre un menu avec tous les types de blocs
    - Collez ou glissez une image, ou tapez `/image` : elle est rangée dans un dossier à côté de la page

    - [ ] Essayez : cochez cette case avec ⌘↩

    ## Organiser

    - ⌘N crée une nouvelle page. Son titre est le nom du fichier.
    - Glissez une page sur une autre dans la barre latérale pour en faire une sous-page.
    - ⇧⌘F cherche dans toutes les pages du Space.

    ## À votre goût

    La police, la largeur et le reste sont dans SuperDown › Réglages… (⌘,).
    """
}

// MARK: Vues

private struct WelcomeView: View {
    @Bindable private var model = WelcomeModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Welcome to SuperDown")).font(.title2.bold())
                    Text(String(format: L("Step %d of %d"), model.step.rawValue + 1, WelcomeModel.Step.allCases.count))
                        .foregroundStyle(.secondary)
                }
            }
            Divider().overlay(Color(nsColor: SettingsShellColors.border))
            Group {
                switch model.step {
                case .welcome: WelcomeStep(model: model)
                case .space: SpaceStep(model: model)
                case .editor: EditorStep()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().overlay(Color(nsColor: SettingsShellColors.border))
            HStack {
                Button(L("Skip Setup")) { WelcomeWindow.close() }
                Spacer()
                if model.step != .welcome {
                    Button(L("Back")) { model.go(-1) }
                }
                if model.step == .editor {
                    Button(L("Done")) { model.finish() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L("Continue")) { model.go(1) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.canContinue)
                }
            }
        }
        .padding(24)
        .frame(width: 580, height: 440)
        // L'espace de la barre de titre (transparente) est compté ici, une fois pour toutes (guide, chapitre 8).
        .padding(.top, 32)
        .ignoresSafeArea()
    }
}

private struct WelcomeStep: View {
    @Bindable var model: WelcomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("SuperDown is a markdown editor that hides the symbols while you write. Every page is a plain .md file."))
            Text(L("This assistant sets up the language, your first Space and how your pages look. You can change everything later in Settings."))
            SettingPicker(L("Language"), selection: Binding(get: { model.language }, set: { new in
                model.language = new
                AppLanguage.set(new)
            })) {
                Text(L("Same as macOS")).tag("")
                Text(verbatim: "English").tag("en")
                Text(verbatim: "Français").tag("fr")
            }
            .fixedSize()
            .padding(.top, 4)
            if model.language != model.languageAtLaunch {
                HStack {
                    Text(L("The new language applies the next time SuperDown opens."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(L("Relaunch Now")) { Relauncher.shared.relaunch() }
                        .controlSize(.small)
                }
            }
        }
    }
}

private struct SpaceStep: View {
    @Bindable var model: WelcomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("A Space is a folder of pages. Choose your first one."))
            SettingPicker(L("First Space"), selection: $model.spaceChoice) {
                if model.hasSpaces {
                    Text(L("Keep my current Spaces")).tag(WelcomeModel.SpaceChoice.keep)
                }
                Text(L("Create a “SuperDown” folder in Documents, with a Getting Started page"))
                    .tag(WelcomeModel.SpaceChoice.create)
                Text(L("Use a folder I already have (my notes, an Obsidian vault…)"))
                    .tag(WelcomeModel.SpaceChoice.existing)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            HStack {
                Button(L("Choose Folder…")) { model.chooseFolder() }
                if let folder = model.existingFolder {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 20)
            Text(L("SuperDown never moves your files. Other folders can join a Space later."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
    }
}

private struct EditorStep: View {
    @Bindable private var settings = SettingsModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("How should your pages look?"))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text(L("Font"))
                    SettingPicker(L("Font"), selection: $settings.font) {
                        Text(L("Default")).tag(EditorFont.default)
                        Text(L("Serif")).tag(EditorFont.serif)
                        Text(L("Mono")).tag(EditorFont.mono)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    Text(L("Width"))
                    SettingPicker(L("Width"), selection: $settings.fullWidth) {
                        Text(L("Normal")).tag(false)
                        Text(L("Full Width")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text(L("You're all set. Everything here can be changed later in Settings."))
                .padding(.top, 6)
        }
    }
}

import AppKit
import SuperDownEditor
import SuperDownSpace

/// La barre de menus, construite en code. Les titres sont en anglais (clés de traduction).
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(app()))
        main.addItem(submenu(file()))
        main.addItem(submenu(edit()))
        main.addItem(submenu(format()))
        main.addItem(submenu(view()))
        main.addItem(submenu(go()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = NSMenu(title: L("Help"))
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: L(title), action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = modifiers
        i.tag = tag
        return i
    }

    private static func app() -> NSMenu {
        let m = NSMenu(title: "SuperDown")
        m.addItem(item("About SuperDown", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        let updates = item("Check for Updates…", #selector(UpdateCenter.checkFromMenu(_:)))
        updates.target = UpdateCenter.self
        m.addItem(updates)
        m.addItem(.separator())
        let settings = item("Settings…", #selector(SettingsWindow.show(_:)), ",")
        settings.target = SettingsWindow.self
        m.addItem(settings)
        let welcome = item("Welcome to SuperDown…", #selector(WelcomeWindow.show(_:)))
        welcome.target = WelcomeWindow.self
        m.addItem(welcome)
        m.addItem(.separator())
        let services = NSMenu(title: L("Services"))
        let s = item("Services", nil)
        s.submenu = services
        NSApp.servicesMenu = services
        m.addItem(s)
        m.addItem(.separator())
        m.addItem(item("Hide SuperDown", #selector(NSApplication.hide(_:)), "h"))
        m.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        m.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        m.addItem(.separator())
        m.addItem(item("Quit SuperDown", #selector(NSApplication.terminate(_:)), "q"))
        return m
    }

    private static func file() -> NSMenu {
        let m = NSMenu(title: L("File"))
        m.delegate = FileMenuDelegate.shared
        m.addItem(item("New Page", #selector(SpaceWindowController.newPage(_:)), "n"))
        // Les onglets maison de la barre du haut (Q190) : ⌘W ferme l'onglet (File › Close, `FenetreOnglets`).
        m.addItem(item("New Tab", #selector(SpaceWindowController.newTab(_:)), "t"))
        let newSpace = item("New Space…", #selector(SpaceMenuTarget.newSpace(_:)), "n", [.command, .control])
        newSpace.target = SpaceMenuTarget.shared
        m.addItem(newSpace)
        let addFolder = item("Add Folder to Space…", #selector(SpaceMenuTarget.addFolder(_:)))
        addFolder.target = SpaceMenuTarget.shared
        m.addItem(addFolder)
        m.addItem(.separator())
        m.addItem(item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"))
        let recent = NSMenu(title: L("Open Recent"))
        recent.addItem(item("Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:))))
        let r = item("Open Recent", nil)
        r.submenu = recent
        m.addItem(r)
        m.addItem(.separator())
        m.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        m.addItem(item("Save…", #selector(NSDocument.save(_:)), "s"))
        m.addItem(item("Duplicate", #selector(NSDocument.duplicate(_:)), "s", [.command, .option, .shift]))
        m.addItem(item("Rename…", #selector(NSDocument.rename(_:))))
        m.addItem(item("Move To…", #selector(NSDocument.move(_:))))
        m.addItem(item("Revert to Saved", #selector(NSDocument.revertToSaved(_:))))
        // Les versions de la page d'un Space (Q152 10/11) ; un document seul a Revert To › Browse All Versions….
        m.addItem(item("Page History…", #selector(SpaceWindowController.showPageHistory(_:))))
        m.addItem(.separator())
        // Impression et export en PDF (Q109) : un document seul (`Document`) ou la page d'un Space
        // (`SpaceWindowController`, même sélecteurs).
        m.addItem(item("Export as PDF…", #selector(NSDocument.saveToPDF(_:))))
        m.addItem(.separator())
        m.addItem(item("Page Setup…", #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift]))
        m.addItem(item("Print…", #selector(NSDocument.printDocument(_:)), "p"))
        return m
    }

    private static func edit() -> NSMenu {
        let m = NSMenu(title: L("Edit"))
        m.addItem(item("Undo", Selector(("undo:")), "z"))
        m.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        m.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        m.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        m.addItem(item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .shift]))
        m.addItem(item("Delete", #selector(NSText.delete(_:))))
        m.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        m.addItem(.separator())
        let find = NSMenu(title: L("Find"))
        let action = #selector(NSTextView.performFindPanelAction(_:))
        find.addItem(item("Find…", action, "f", tag: Int(NSFindPanelAction.showFindPanel.rawValue)))
        find.addItem(item("Find and Replace…", action, "f", [.command, .option], tag: 12))
        find.addItem(item("Find Next", action, "g", tag: Int(NSFindPanelAction.next.rawValue)))
        find.addItem(item("Find Previous", action, "g", [.command, .shift], tag: Int(NSFindPanelAction.previous.rawValue)))
        let f = item("Find", nil)
        f.submenu = find
        m.addItem(f)
        return m
    }

    private static func format() -> NSMenu {
        let m = NSMenu(title: L("Format"))
        m.addItem(item("Bold", #selector(MarkdownTextView.toggleBoldMarkdown(_:)), "b"))
        m.addItem(item("Italic", #selector(MarkdownTextView.toggleItalicMarkdown(_:)), "i"))
        m.addItem(item("Underline", #selector(MarkdownTextView.toggleUnderlineMarkdown(_:)), "u"))
        m.addItem(item("Strikethrough", #selector(MarkdownTextView.toggleStrikethroughMarkdown(_:)), "s", [.command, .shift]))
        // `==texte==` (Q152 5/11) : ⇧⌘H, comme Notion et Bear.
        m.addItem(item("Highlight", #selector(MarkdownTextView.toggleHighlightMarkdown(_:)), "h", [.command, .shift]))
        m.addItem(item("Code", #selector(MarkdownTextView.toggleCodeMarkdown(_:)), "e"))
        m.addItem(item("Link…", #selector(MarkdownTextView.editLinkMarkdown(_:)), "k"))
        m.addItem(.separator())
        let titles = ["Text", "Heading 1", "Heading 2", "Heading 3", "To-do List", "Bulleted List", "Numbered List", "Toggle List", "Code Block"]
        let turn = NSMenu(title: L("Turn Into"))
        for (i, title) in titles.enumerated() {
            turn.addItem(item(title, #selector(MarkdownTextView.setBlockTypeMarkdown(_:)), "\(i)", [.command, .option], tag: i))
        }
        let t = item("Turn Into", nil)
        t.submenu = turn
        m.addItem(t)
        m.addItem(item("Duplicate Block", #selector(MarkdownTextView.duplicateBlock(_:)), "d"))
        m.addItem(item("Move Block Up", #selector(MarkdownTextView.moveBlockUp(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .shift]))
        m.addItem(item("Move Block Down", #selector(MarkdownTextView.moveBlockDown(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .shift]))
        m.addItem(item("Toggle All Folds", #selector(MarkdownTextView.toggleAllFolds(_:)), "t", [.command, .option]))
        return m
    }

    private static func view() -> NSMenu {
        let m = NSMenu(title: L("View"))
        m.addItem(item("Raw Markdown", #selector(SpaceWindowController.toggleRawMarkdown(_:)), "m", [.command, .control]))
        m.addItem(item("Full Width", #selector(AppDelegate.toggleFullWidth(_:)), ""))
        // Le nombre de mots en bas de la page (Q152) : caché d'office, retenu.
        m.addItem(item("Show Word Count", #selector(AppDelegate.toggleWordCount(_:)), ""))
        // Le plan du document au bord droit de la page (Q152, 6/11) : montré d'office, retenu.
        m.addItem(item("Show Outline", #selector(AppDelegate.toggleOutline(_:)), ""))
        // La barre de mise en forme au-dessus d'une sélection (Q152, 4/11) : montrée d'office, retenue.
        m.addItem(item("Show Formatting Bar", #selector(AppDelegate.toggleFormattingBar(_:)), ""))
        m.addItem(.separator())
        // Comme dans le Finder : ⇧⌘. montre les fichiers cachés. Les deux options sont retenues pour chaque Space.
        m.addItem(item("Show Other Files", #selector(SpaceWindowController.toggleShowOtherFiles(_:)), ""))
        m.addItem(item("Show Hidden Files", #selector(SpaceWindowController.toggleShowHiddenFiles(_:)), ".", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]))
        return m
    }

    private static func go() -> NSMenu {
        let m = NSMenu(title: L("Go"))
        m.addItem(item("Back", #selector(SpaceWindowController.goBack(_:)), "["))
        m.addItem(item("Forward", #selector(SpaceWindowController.goForward(_:)), "]"))
        m.addItem(.separator())
        // ⇧⌘F : chercher dans tout le Space (⌘F cherche dans la page ; ⌘P reste à l'impression). Décision du 2026-10-17.
        m.addItem(item("Search Pages…", #selector(SpaceWindowController.quickFind(_:)), "f", [.command, .shift]))
        // ⇧⌥⌘F : le champ de recherche de la barre latérale (issue #15, décision du 2026-10-31).
        m.addItem(item("Search in Space", #selector(SpaceWindowController.searchInSpace(_:)), "f", [.command, .shift, .option]))
        m.addItem(item("Add to Favorites", #selector(SpaceWindowController.toggleFavorite(_:))))
        m.addItem(.separator())
        let spaces = NSMenu(title: L("Spaces"))
        spaces.delegate = SpacesMenuDelegate.shared
        let s = item("Spaces", nil)
        s.submenu = spaces
        m.addItem(s)
        return m
    }

    private static func windowMenu() -> NSMenu {
        let m = NSMenu(title: L("Window"))
        m.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        m.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        m.addItem(.separator())
        m.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return m
    }
}

/// Le sous-menu Go › Spaces, refait à chaque ouverture (⌃⌘1 à ⌃⌘9).
final class SpacesMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = SpacesMenuDelegate()
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let current = NSApp.keyWindow?.windowController as? SpaceWindowController
        for item in SpaceCommands.spaceMenu(current: current).items {
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
    }
}

/// Le menu File : cache File › Page History… pour un document seul (Q161).
final class FileMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = FileMenuDelegate()
    func menuNeedsUpdate(_ menu: NSMenu) {
        let isSpace = PageHistoryVisibility.isVisible(for: NSApp.keyWindow?.windowController)
        if let item = menu.items.first(where: { $0.action == #selector(SpaceWindowController.showPageHistory(_:)) }) {
            PageHistoryVisibility.updateVisibility(of: item, isSpace: isSpace)
        }
    }
}

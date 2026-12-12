// Pilote des bancs de SuperDown, sur le second Mac (outils/distant.sh) : jamais sur l'ordinateur de travail.
// Coordonnées en points, origine en haut à gauche de l'écran principal.
//   pilote fenetres <propriétaire>          → « numéro x y l h » de ses fenêtres normales à l'écran
//   pilote clic <x> <y>                     → un clic
//   pilote clic-droit <x> <y>               → un clic droit (menu contextuel)
//   pilote survol <x> <y>                   → le pointeur passe au-dessus de ce point
//   pilote glisser <x1> <y1> <x2> <y2> [attente] → un glisser-déposer avec attente facultative en secondes avant de relâcher
//   pilote molette <dx> <dy> <x> <y> [maj] → le pointeur sur ce point, un défilement en pixels (comme un trackpad,
//                                             dx > 0 vers la gauche du contenu) ; « maj » : un cran de molette
//                                             vertical (dy lignes) avec ⇧ enfoncé
//   pilote taper <texte>                    → tape le texte (\n = Entrée), caractère par caractère
//   pilote touche <code> [cmd] [maj] [opt] [ctrl] [fois] → une touche (36 Entrée, 53 Échap, 123-126 flèches,
//                                             51 Retour arrière, 48 Tab, 121 Page suivante)
//   pilote texte <identifiant>              → le texte de la zone de texte qui a le focus (Accessibilité)
//   pilote place <identifiant> <x> <y> <l> <h> → place et dimensionne sa première fenêtre
//   pilote ax <identifiant> <rôle>          → titre (ou description, ou valeur) de chaque élément de ce rôle (AXRadioButton,
//                                             AXPopUpButton, AXCheckBox… ; « * » : tous) dans la fenêtre au premier plan, un par ligne
//   pilote presse <identifiant> <rôle> <titre> → appuie sur cet élément (AXPress)
//                                             (titre « #n » : le n-ième de ce rôle, à partir de 1)
//   pilote valeur <identifiant> <rôle> <titre> → la valeur de cet élément (case cochée : 1 ou 0)
//   pilote actif <identifiant> <rôle> <titre> → 1 si cet élément est actif (AXEnabled), 0 s'il est grisé
//   pilote ecris <identifiant> <rôle> <titre> <texte> → met le focus dans ce champ et remplace sa valeur
//   pilote clic-nom <identifiant> <rôle> <titre> [ms] → clique au centre de cet élément (une ligne de la barre latérale…) ;
//     avec [ms], clic réaliste : clickState 1 et bouton tenu ce nombre de ms
//   pilote double-clic-nom <identifiant> <rôle> <titre> [ms] → double-clique au centre de cet élément ([ms] : délai entre
//     les deux appuis, 40 par défaut ; les deux clics gardent clickState 1 puis 2)
//   pilote cadres <identifiant> <rôle>      → « rôle nom x y l h » de chaque élément de ce rôle (« * » : tous)
//   pilote titre <identifiant>              → le titre de sa fenêtre au premier plan
//   pilote menu <identifiant> <menu> <article> → choisit l'article dans la barre des menus ; rend sa coche avant
//                                             (« ✓ » ou rien)
//   pilote coche <identifiant> <menu> <article> → la coche de l'article, sans le choisir
//   pilote article <identifiant> <titre>    → choisit cet article du menu contextuel ouvert (sous la fenêtre) : par son nom,
//                                             pas par sa place (macOS 27.2 a ajouté « Ask Siri » en tête)
//   pilote articles <identifiant>           → les articles du menu contextuel ouvert (sous ses fenêtres), un par ligne
//   pilote pixel <image.png> <x> <y>         → couleur « RRGGBB » (sRGB) du point, x et y en fraction (0 à 1)
//   pilote copie-image <image.png>          → met l'image (octets PNG, sans nom) dans le presse-papiers
//   pilote onglets <identifiant>            → les onglets de la barre latérale des réglages (fenêtre au premier plan),
//                                             dans l'ordre, un par ligne ; les titres de groupe en « [titre] »
//   pilote onglet <identifiant> <nom>       → choisit cet onglet (clic au centre de sa ligne) et attend qu'il le soit
// Il faut l'Accessibilité et l'Enregistrement de l'écran pour /usr/libexec/sshd-keygen-wrapper.
import AppKit
import ApplicationServices

let a = CommandLine.arguments
func sortie(_ texte: String) -> Never {
    FileHandle.standardError.write(Data((texte + "\n").utf8))
    exit(1)
}
func poste(_ e: CGEvent?) {
    e?.post(tap: .cghidEventTap)
    usleep(12_000)
}
func touche(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    let d = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
    d?.flags = flags
    poste(d)
    let u = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
    u?.flags = flags
    poste(u)
}
func application(_ id: String) -> AXUIElement {
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
    guard let app = apps.first else { sortie("appli absente : \(id)") }
    let el = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(el, 2)
    return el
}
func attribut(_ el: AXUIElement, _ nom: String) -> AnyObject? {
    var v: AnyObject?
    AXUIElementCopyAttributeValue(el, nom as CFString, &v)
    return v
}

func nomDe(_ el: AXUIElement) -> String {
    for cle in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
        if let t = attribut(el, cle) as? String, !t.isEmpty { return t }
    }
    return ""
}
/// Les descendants de ce rôle, dans l'ordre de l'arbre.
func elements(_ el: AXUIElement, role: String) -> [AXUIElement] {
    var trouves: [AXUIElement] = []
    if role == "*" || attribut(el, kAXRoleAttribute) as? String == role { trouves.append(el) }
    for enfant in attribut(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] { trouves += elements(enfant, role: role) }
    return trouves
}

/// Un clic, modificateurs posés à vide : sinon il hérite d'un ⌃ resté collé d'un raccourci précédent.
func clic(_ p: CGPoint) {
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        e?.flags = []
        poste(e)
    }
}

/// La barre latérale des réglages (format commun, 2026-11-09) : la liste collée au bord gauche de la fenêtre.
func barreReglages(_ id: String) -> AXUIElement? {
    guard let w = attribut(application(id), kAXFocusedWindowAttribute) else { return nil }
    let fenetre = w as! AXUIElement
    let gauche = cadre(fenetre)?.minX ?? 0
    return (elements(fenetre, role: "AXOutline") + elements(fenetre, role: "AXTable")).first {
        guard let c = cadre($0) else { return false }
        return c.minX - gauche < 10 && c.width < 300
    }
}
func cadre(_ el: AXUIElement) -> CGRect? {
    guard let pv = attribut(el, kAXPositionAttribute), let sv = attribut(el, kAXSizeAttribute) else { return nil }
    var pos = CGPoint.zero, taille = CGSize.zero
    AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sv as! AXValue, .cgSize, &taille)
    return CGRect(origin: pos, size: taille)
}
/// Les lignes de la barre : nom (la ligne, sinon son premier descendant nommé), titre de groupe ou non, choisie ou non.
func lignesReglages(_ barre: AXUIElement) -> [(ligne: AXUIElement, nom: String, titre: Bool, choisie: Bool)] {
    (attribut(barre, kAXRowsAttribute) as? [AXUIElement] ?? []).map { ligne in
        let tous = elements(ligne, role: "*")
        let nom = tous.lazy.map(nomDe).first { !$0.isEmpty } ?? ""
        var reglable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(ligne, kAXSelectedAttribute as CFString, &reglable)
        let titre = tous.contains { attribut($0, kAXRoleAttribute) as? String == "AXHeading" } || !reglable.boolValue
        return (ligne, nom, titre, attribut(ligne, kAXSelectedAttribute) as? Bool == true)
    }
}

switch a.count > 1 ? a[1] : "" {
case "fenetres":
    let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in infos where (w[kCGWindowOwnerName as String] as? String) == a[2] && (w[kCGWindowLayer as String] as? Int) == 0 {
        let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
        print(w[kCGWindowNumber as String] as? Int ?? 0, Int(b["X"] ?? 0), Int(b["Y"] ?? 0), Int(b["Width"] ?? 0), Int(b["Height"] ?? 0))
    }
case "clic":
    clic(CGPoint(x: Double(a[2]) ?? 0, y: Double(a[3]) ?? 0))
case "survol":
    // Le pointeur passe au-dessus d'un point (les « + » d'un tableau apparaissent).
    let p = CGPoint(x: Double(a[2]) ?? 0, y: Double(a[3]) ?? 0)
    poste(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
case "clic-droit":
    let p = CGPoint(x: Double(a[2]) ?? 0, y: Double(a[3]) ?? 0)
    for type in [CGEventType.mouseMoved, .rightMouseDown, .rightMouseUp] {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .right)
        e?.flags = []
        poste(e)
    }
case "glisser":
    let p1 = CGPoint(x: Double(a[2]) ?? 0, y: Double(a[3]) ?? 0)
    let p2 = CGPoint(x: Double(a[4]) ?? 0, y: Double(a[5]) ?? 0)
    let attente = a.count > 6 ? (Double(a[6]) ?? 0) : 0
    let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p1, mouseButton: .left)
    down?.flags = []
    poste(down)
    let pas = 10
    for i in 1...pas {
        let t = Double(i) / Double(pas)
        let pt = CGPoint(x: p1.x + t * (p2.x - p1.x), y: p1.y + t * (p2.y - p1.y))
        let drag = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left)
        drag?.flags = []
        poste(drag)
        usleep(20_000)
    }
    if attente > 0 {
        Thread.sleep(forTimeInterval: attente)
    }
    let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p2, mouseButton: .left)
    up?.flags = []
    poste(up)
case "molette":
    let p = CGPoint(x: Double(a[4]) ?? 0, y: Double(a[5]) ?? 0)
    poste(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left))
    usleep(100_000)
    let dx = Int32(a[2]) ?? 0, dy = Int32(a[3]) ?? 0
    if a.count > 6, a[6] == "maj" {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)
        e?.flags = .maskShift
        poste(e)
    } else {
        // Par petits pas, comme un geste.
        for _ in 0..<10 {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy / 10, wheel2: dx / 10, wheel3: 0)
            e?.flags = []
            poste(e)
        }
    }
case "taper":
    for ch in a[2].replacingOccurrences(of: "\\n", with: "\n") {
        if ch == "\n" { touche(36); continue }
        let units = Array(String(ch).utf16)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
            e?.flags = []
            e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            poste(e)
        }
    }
case "touche":
    var flags: CGEventFlags = []
    var fois = 1
    for m in a.dropFirst(3) {
        switch m {
        case "cmd": flags.insert(.maskCommand)
        case "maj": flags.insert(.maskShift)
        case "opt": flags.insert(.maskAlternate)
        case "ctrl": flags.insert(.maskControl)
        default: fois = Int(m) ?? 1
        }
    }
    for _ in 0..<fois { touche(CGKeyCode(a[2]) ?? 0, flags) }
case "texte":
    let app = application(a[2])
    guard let focus = attribut(app, kAXFocusedUIElementAttribute) else { sortie("pas de focus") }
    print(attribut(focus as! AXUIElement, kAXValueAttribute) as? String ?? "", terminator: "")
case "place":
    let app = application(a[2])
    guard let fenetres = attribut(app, kAXWindowsAttribute) as? [AXUIElement], let w = fenetres.first else { sortie("pas de fenêtre") }
    var p = CGPoint(x: Double(a[3]) ?? 0, y: Double(a[4]) ?? 0)
    var s = CGSize(width: Double(a[5]) ?? 800, height: Double(a[6]) ?? 600)
    AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
    AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
case "ax", "presse", "valeur", "ecris", "actif":
    guard let w = attribut(application(a[2]), kAXFocusedWindowAttribute) else { sortie("pas de fenêtre") }
    for (i, el) in elements(w as! AXUIElement, role: a[3]).enumerated() {
        let nom = nomDe(el)
        if a[1] == "ax" { print(nom); continue }
        guard nom == a[4] || a[4] == "#\(i + 1)" else { continue }
        if a[1] == "presse" { AXUIElementPerformAction(el, kAXPressAction as CFString) }
        else if a[1] == "ecris" {
            AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(el, kAXValueAttribute as CFString, a[5] as CFString)
        } else if a[1] == "actif" { print((attribut(el, kAXEnabledAttribute) as? Bool ?? false) ? 1 : 0) }
        else { print(attribut(el, kAXValueAttribute).map { "\($0)" } ?? "") }
        exit(0)
    }
    if a[1] != "ax" { sortie("introuvable : \(a[4])") }
case "cadres":
    guard let w = attribut(application(a[2]), kAXFocusedWindowAttribute) else { sortie("pas de fenêtre") }
    for el in elements(w as! AXUIElement, role: a[3]) {
        var pos = CGPoint.zero, taille = CGSize.zero
        if let pv = attribut(el, kAXPositionAttribute) { AXValueGetValue(pv as! AXValue, .cgPoint, &pos) }
        if let sv = attribut(el, kAXSizeAttribute) { AXValueGetValue(sv as! AXValue, .cgSize, &taille) }
        print(attribut(el, kAXRoleAttribute) as? String ?? "?", nomDe(el), Int(pos.x), Int(pos.y), Int(taille.width), Int(taille.height))
    }
case "clic-nom":
    guard let w = attribut(application(a[2]), kAXFocusedWindowAttribute) else { sortie("pas de fenêtre") }
    guard let el = elements(w as! AXUIElement, role: a[3]).first(where: { nomDe($0) == a[4] }),
          let pv = attribut(el, kAXPositionAttribute), let sv = attribut(el, kAXSizeAttribute) else { sortie("introuvable : \(a[4])") }
    var pos = CGPoint.zero, taille = CGSize.zero
    AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sv as! AXValue, .cgSize, &taille)
    let p = CGPoint(x: pos.x + taille.width / 2, y: pos.y + taille.height / 2)
    // [ms] : clic réaliste (clickState 1, bouton tenu ce nombre de ms) ; sans [ms], clic bref sans clickState.
    let tenu: useconds_t? = a.count > 5 ? Int(a[5]).map { useconds_t($0) * 1000 } : nil
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        e?.flags = []
        if tenu != nil, type != .mouseMoved { e?.setIntegerValueField(.mouseEventClickState, value: 1) }
        poste(e)
        if let tenu, type == .leftMouseDown { usleep(tenu) }
    }
case "double-clic-nom":
    guard let w = attribut(application(a[2]), kAXFocusedWindowAttribute) else { sortie("pas de fenêtre") }
    guard let el = elements(w as! AXUIElement, role: a[3]).first(where: { nomDe($0) == a[4] }),
          let pv = attribut(el, kAXPositionAttribute), let sv = attribut(el, kAXSizeAttribute) else { sortie("introuvable : \(a[4])") }
    var pos = CGPoint.zero, taille = CGSize.zero
    AXValueGetValue(pv as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sv as! AXValue, .cgSize, &taille)
    let p = CGPoint(x: pos.x + taille.width / 2, y: pos.y + taille.height / 2)
    let delai = useconds_t((a.count > 5 ? Int(a[5]) : nil) ?? 40) * 1000
    for count in 1...2 {
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
            e?.flags = []
            if type != .mouseMoved {
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
            }
            poste(e)
        }
        if count == 1 { usleep(delai) }
    }
case "pixel":
    // Lu en sRGB à partir du profil de l'image (colorAt de NSBitmapImageRep ignore ce profil et fausse les gris).
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { sortie("image illisible") }
    let x = Int(Double(image.width - 1) * (Double(a[3]) ?? 0))
    let y = Int(Double(image.height - 1) * (Double(a[4]) ?? 0))
    var octets = [UInt8](repeating: 0, count: 4)
    guard let point = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
          let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let contexte = CGContext(data: &octets, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: srgb,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { sortie("pas de couleur") }
    contexte.draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    print(octets[0..<3].map { String(format: "%02X", $0) }.joined())
case "article":
    // Le menu contextuel ouvert est rangé sous la fenêtre (pas sous l'application ni sa barre des menus).
    let fenetres = attribut(application(a[2]), kAXWindowsAttribute) as? [AXUIElement] ?? []
    guard let article = fenetres.flatMap({ elements($0, role: "AXMenuItem") }).first(where: { nomDe($0) == a[3] }) else { sortie("introuvable : \(a[3])") }
    AXUIElementPerformAction(article, kAXPressAction as CFString)
case "articles":
    let fenetres = attribut(application(a[2]), kAXWindowsAttribute) as? [AXUIElement] ?? []
    for article in fenetres.flatMap({ elements($0, role: "AXMenuItem") }) { print(nomDe(article)) }
case "menu", "coche":
    guard let barre = attribut(application(a[2]), kAXMenuBarAttribute) else { sortie("pas de barre des menus") }
    let titres = (barre as! AXUIElement)
    guard let menu = elements(titres, role: "AXMenuBarItem").first(where: { nomDe($0) == a[3] }),
          let article = elements(menu, role: "AXMenuItem").first(where: { nomDe($0) == a[4] }) else { sortie("introuvable : \(a[3]) › \(a[4])") }
    print(attribut(article, kAXMenuItemMarkCharAttribute) as? String ?? "")
    if a[1] == "menu" { AXUIElementPerformAction(article, kAXPressAction as CFString) }
case "menu-actif":
    // Imprime 1 si l'article du menu est actif, 0 s'il est grisé : menu-actif <id> <menu> <article>
    guard let barre = attribut(application(a[2]), kAXMenuBarAttribute) else { sortie("pas de barre des menus") }
    guard let menu = elements(barre as! AXUIElement, role: "AXMenuBarItem").first(where: { nomDe($0) == a[3] }),
          let article = elements(menu, role: "AXMenuItem").first(where: { nomDe($0) == a[4] }) else { sortie("introuvable : \(a[3]) › \(a[4])") }
    print((attribut(article, kAXEnabledAttribute) as? Bool ?? true) ? 1 : 0)
case "ouvre-menu":
    // Ouvre un menu de la barre des menus (pour le capturer) : ouvre-menu <id> <menu>
    guard let barre = attribut(application(a[2]), kAXMenuBarAttribute) else { sortie("pas de barre des menus") }
    guard let menu = elements(barre as! AXUIElement, role: "AXMenuBarItem").first(where: { nomDe($0) == a[3] }) else { sortie("introuvable : \(a[3])") }
    AXUIElementPerformAction(menu, kAXPressAction as CFString)
case "copie-image":
    guard let data = FileManager.default.contents(atPath: a[2]) else { sortie("image illisible") }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(data, forType: .png)
case "titre":
    guard let w = attribut(application(a[2]), kAXFocusedWindowAttribute) else { sortie("pas de fenêtre") }
    print(attribut(w as! AXUIElement, kAXTitleAttribute) as? String ?? "")
case "onglets":
    guard let barre = barreReglages(a[2]) else { sortie("pas de barre latérale des réglages") }
    for l in lignesReglages(barre) where !l.nom.isEmpty { print(l.titre ? "[\(l.nom)]" : l.nom) }
case "onglet":
    guard let barre = barreReglages(a[2]) else { sortie("pas de barre latérale des réglages") }
    guard let l = lignesReglages(barre).first(where: { !$0.titre && $0.nom == a[3] }), let c = cadre(l.ligne) else {
        sortie("onglet introuvable : \(a[3])")
    }
    clic(CGPoint(x: c.midX, y: c.midY))
    for _ in 0..<20 {
        usleep(100_000)
        if let b = barreReglages(a[2]), lignesReglages(b).first(where: { !$0.titre && $0.nom == a[3] })?.choisie == true { exit(0) }
    }
    sortie("onglet « \(a[3]) » cliqué mais pas choisi")
default:
    sortie("commande inconnue")
}

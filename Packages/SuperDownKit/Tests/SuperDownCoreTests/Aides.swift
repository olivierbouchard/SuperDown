import Foundation
@testable import SuperDownCore

func analyse(_ s: String, open: Bool? = nil) -> Analysis {
    Analyzer.analyze(s as NSString, isToggleOpen: { _, t in open ?? t.hasOpenAttribute })
}

/// Le texte tel qu'il s'affiche en mode Notion : sans les passages cachés.
func visible(_ s: String, open: Bool? = nil) -> String {
    let a = analyse(s, open: open)
    let ns = a.string
    var out = [unichar]()
    for i in 0..<ns.length where !a.hidden.isHidden(i) { out.append(ns.character(at: i)) }
    return String(utf16CodeUnits: out, count: out.count)
}

import Foundation

/// Document candidat à la fermeture automatique à l'ouverture d'un Space.
public protocol UntitledDocumentCandidate: AnyObject {
    var hasFileURL: Bool { get }
    var isEmpty: Bool { get }
    var isEdited: Bool { get }
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    var hasEverBeenEdited: Bool { get }
    func closeDocument()
}

/// Règle pure : décide si une page « Untitled » doit être fermée automatiquement
/// à l'ouverture d'un Space (Go › Spaces, ⌃⌘1-9, File › New Space…, réouverture au lancement).
public enum DocumentCloser {
    /// Règle : fermer uniquement une page « Untitled » vide et jamais modifiée par l'utilisateur.
    /// Une page où l'on a tapé quoi que ce soit (même effacé ensuite) ou déjà enregistrée n'est jamais fermée.
    public static func shouldClose(
        hasFileURL: Bool,
        isEmpty: Bool,
        isEdited: Bool,
        canUndo: Bool = false,
        canRedo: Bool = false,
        hasEverBeenEdited: Bool = false
    ) -> Bool {
        if hasFileURL { return false }
        if !isEmpty { return false }
        if isEdited { return false }
        if canUndo { return false }
        if canRedo { return false }
        if hasEverBeenEdited { return false }
        return true
    }

    /// Applique la règle de fermeture à une liste de documents candidats.
    public static func closeCleanDocuments<T: UntitledDocumentCandidate>(_ documents: [T]) {
        for doc in documents {
            if shouldClose(
                hasFileURL: doc.hasFileURL,
                isEmpty: doc.isEmpty,
                isEdited: doc.isEdited,
                canUndo: doc.canUndo,
                canRedo: doc.canRedo,
                hasEverBeenEdited: doc.hasEverBeenEdited
            ) {
                doc.closeDocument()
            }
        }
    }
}

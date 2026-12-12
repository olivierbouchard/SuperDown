import SwiftUI

/// Un libellé de réglage avec sa description en dessous (comme dans une autre app).
struct Described: View {
    let title: String
    let detail: String

    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        Text(title)
        Text(detail)
    }
}

/// Case à cocher des réglages et de l'assistant, avec sa description éventuelle en dessous. Dans un `Form` groupé,
/// la case d'un `Toggle` n'a pas de nom (son libellé est un texte à part) : VoiceOver ne disait que « checkbox ».
/// Le libellé devient son nom, la description son aide (demande du propriétaire, 2026-10-27).
struct SettingToggle: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            if let detail { Described(title, detail) } else { Text(title) }
        }
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(detail ?? ""))
    }
}

/// Menu déroulant des réglages et de l'assistant, avec sa description éventuelle en dessous. Comme la case à cocher,
/// le menu d'un `Picker` n'a pas de nom, dans un `Form` ou non : VoiceOver ne disait que « pop-up button ». Le
/// libellé devient son nom, la description son aide (décision du propriétaire, 2026-10-27).
struct SettingPicker<Value: Hashable, Options: View>: View {
    let title: String
    let detail: String?
    @Binding var selection: Value
    let options: Options

    init(_ title: String, detail: String? = nil, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.detail = detail
        _selection = selection
        self.options = options()
    }

    var body: some View {
        Picker(selection: $selection) {
            options
        } label: {
            if let detail { Described(title, detail) } else { Text(title) }
        }
        .accessibilityLabel(Text(title))
        .accessibilityHint(Text(detail ?? ""))
    }
}

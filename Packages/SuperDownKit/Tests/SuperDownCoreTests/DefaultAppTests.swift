import Foundation
import SuperDownCore
import Testing
import UniformTypeIdentifiers

@Suite struct DefaultAppTests {
    @Test func typeMarkdown() {
        let type = DefaultApp.markdownContentType
        #expect(type.conforms(to: UTType.plainText) || type.conforms(to: UTType.text))
        #expect(type.preferredFilenameExtension == "md" || type.identifier == "net.daringfireball.markdown")
    }

    @Test func urlIdentiqueEstDefaut() {
        let url = URL(fileURLWithPath: "/Applications/SuperDown.app")
        let estDefaut = DefaultApp.isDefault(
            defaultAppURL: url,
            bundleURL: url,
            bundleIdentifier: "com.example.superdown"
        )
        #expect(estDefaut == true)
    }

    @Test func bundleIdentifierIdentiqueEstDefaut() {
        let app1 = URL(fileURLWithPath: "/Users/test/SuperDown.app")
        let app2 = URL(fileURLWithPath: "/Applications/SuperDown.app")
        let estDefaut = DefaultApp.isDefault(
            defaultAppURL: app1,
            bundleURL: app2,
            bundleIdentifier: "com.example.superdown",
            bundleIdentifierReader: { _ in "com.example.superdown" }
        )
        #expect(estDefaut == true)
    }

    @Test func bundleIdentifierDifferentNestPasDefaut() {
        let app1 = URL(fileURLWithPath: "/Applications/Xcode.app")
        let app2 = URL(fileURLWithPath: "/Applications/SuperDown.app")
        let estDefaut = DefaultApp.isDefault(
            defaultAppURL: app1,
            bundleURL: app2,
            bundleIdentifier: "com.example.superdown",
            bundleIdentifierReader: { _ in "com.apple.dt.Xcode" }
        )
        #expect(estDefaut == false)
    }

    @Test func aucunDefautNestPasDefaut() {
        let app2 = URL(fileURLWithPath: "/Applications/SuperDown.app")
        let estDefaut = DefaultApp.isDefault(
            defaultAppURL: nil,
            bundleURL: app2,
            bundleIdentifier: "com.example.superdown"
        )
        #expect(estDefaut == false)
    }
}

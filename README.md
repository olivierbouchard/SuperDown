<p align="center">
  <img src="SuperDown/Resources/Icons/AppIconLight.png" width="128" alt="The SuperDown icon">
</p>

<h1 align="center">SuperDown</h1>

A native Markdown editor for macOS, written in Swift, that feels like Notion. Your pages stay plain `.md` files,
on your Mac, right in your own folders: no account, no cloud, no database. Built with AppKit and TextKit 2
(SwiftUI for the settings).

<p align="center">
  <img src="docs/images/superdown-light.png" width="49%" alt="SuperDown in light mode: a Space named Notes in the sidebar and a page showing a heading, bold and italic text, a checklist, a table and a code block, with no Markdown symbols visible">
  <img src="docs/images/superdown-dark.png" width="49%" alt="The same SuperDown window and page in dark mode">
</p>

- **The symbols stay hidden.** You see headings, bold text, lists, tables and code blocks, never the `#`, `**` or
  `|` that make them, much like Notion. Type `/` for a menu of blocks and formats.
- **Every page is a plain `.md` file.** Nothing is locked in a database: open a page in any other editor, sync it
  with any service, keep it in git. A file opened and saved without changes stays byte for byte the same.
- **Spaces.** A Space is a folder of pages, with a sidebar to browse, pin, search and link them.
- **Light on memory.** Native code, no Electron. The only web view is the Mermaid diagram viewer, and only while
  it shows a diagram.

SuperDown requires **macOS 26** or later.

## The `/` menu

<p align="center">
  <img src="docs/images/slash-menu.png" width="75%" alt="The / menu open on an empty line, listing Text, Heading 1 to 3, Bulleted list, Numbered list and To-do list, each with its shortcut">
</p>

Type `/` anywhere in a page to open the menu, then keep typing to filter it (English and French names both work)
and press Return. Many blocks also have a shortcut: type it at the start of a line, then a space.

| Group | Item | What it adds | Shortcut | Saved in the file as |
| --- | --- | --- | --- | --- |
| Basic blocks | Text | A plain paragraph | | `Some text` |
| | Heading 1, 2, 3 | A big, medium or small section heading (Heading 4 to 6 when you search for them) | `#` `##` `###` (up to `######`) | `# Heading` |
| | Bulleted list | A simple bulleted list | `-` `*` or `+` | `- Item` |
| | Numbered list | A list with numbering | `1.` | `1. Item` |
| | To-do list | Tasks with checkboxes | `[]` (or `[x]` for a checked one) | `- [ ] Task` |
| | Toggle List | A summary line that hides or shows the content inside | `>` | `<details>` and `<summary>` |
| | Quote | A quote | `"` | `> Quote` |
| | Divider | A horizontal line between blocks | `---` | `---` |
| | Code | A code block, with a language and a Copy button | ```` ``` ```` | A fenced code block |
| | Table | A simple table | | `\| A \| B \|` |
| | Callout | A highlighted box: Note, Tip, Important, Warning or Caution | | `> [!NOTE]` |
| Media | Image | An image from a file, resizable in the page | | `![Alt text](image.png)` |
| Advanced | Block equation | A standalone LaTeX math equation | | `$$ … $$` |
| | Inline equation | A LaTeX math equation inside the text | | `$ … $` |
| | Footnote | A numbered note at the end of the page | | `[^1]` |
| Actions | Duplicate | Copies the current block below (also ⌘D) | | |
| | Delete | Removes the current block | | |
| Turn into | Turn into … | Type `/turn` and a block type to change the current block (for example `/turn quote`) | | |

Duplicate, Delete and the headings 4 to 6 only appear when you type their name.

## More screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/blocks.png" alt="A page with Note, Tip and Warning callouts, a numbered list, an open toggle with an inline and a block equation, and a footnote"><br><b>Callouts, toggles, math and footnotes</b>, all saved as plain Markdown.</td>
    <td width="50%"><img src="docs/images/search.png" alt="The sidebar search showing every line that contains the word beta, grouped by page"><br><b>Search a whole Space</b>: every matching line, grouped by page.</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/diagram.png" alt="A Mermaid flowchart file shown in the window, in dark mode"><br><b>Mermaid diagrams</b>: <code>.mmd</code> files, and a View Diagram button on Mermaid code blocks.</td>
    <td width="50%"><img src="docs/images/settings.png" alt="The General tab of the settings: language, appearance, app icon, open at login and Finder options"><br><b>Settings</b>: language, appearance, editor, Spaces and file viewers.</td>
  </tr>
</table>

## Building

1. Copy `Local.example.xcconfig` to `Local.xcconfig` (not tracked by git) and set your own bundle identifier and
   signing identity. `outils/creer-certificat.sh` creates a self-signed code-signing certificate named
   "SuperDown Dev" in your keychain. Leave `SUPERDOWN_UPDATE_URL` empty: a copy built without an update address
   never checks for updates.
2. Run `outils/compiler.sh` (Release by default, or `outils/compiler.sh Debug`). It downloads a pinned version of
   [XcodeGen](https://github.com/yonaskolb/XcodeGen), generates `SuperDown.xcodeproj` from `project.yml`, and builds
   `build.noindex/SuperDown.app` without installing or launching it.

The build needs a recent Xcode (the app targets the macOS 26 SDK); the Xcode project itself is generated and not
tracked.

## Testing

```sh
cd Packages/SuperDownKit
swift test
```

`outils/langues.sh` checks that every interface string has its French translation.

## Repository layout

| Path | Contents |
| --- | --- |
| `SuperDown/` | The Mac app: AppKit, `NSDocument`, settings in SwiftUI. |
| `SuperDownFinderSync/`, `SuperDownQuickLook/`, `SuperDownThumbnail/` | Finder, Quick Look and Finder thumbnail extensions. |
| `Packages/SuperDownKit/` | Swift package with the tested code: `SuperDownCore` (Markdown parsing, hiding the symbols, cursor and typing rules, the `/` menu; no UI), `SuperDownEditor` (the TextKit 2 editor) and `SuperDownSpace` (Spaces and the sidebar). |
| `Config/`, `project.yml` | Build settings and the XcodeGen project description. |
| `Distribution/` | Install notes, disk image background, release notes. |
| `outils/` | Scripts: build, translations check, certificate, packaging, test benches. |
| `docs/images/` | The screenshots of this README. |

The code comments are in French; the interface is in English and French.

## Third-party code

SuperDown uses [swift-markdown](https://github.com/swiftlang/swift-markdown) and
[swift-cmark](https://github.com/swiftlang/swift-cmark) (Apple), and
[SwiftMath](https://github.com/mgriebling/SwiftMath) for equations, through Swift Package Manager. The Mermaid diagram
viewer bundles [mermaid.js](https://github.com/mermaid-js/mermaid) 12.4.1 (MIT, `mermaid-LICENSE.txt` next to it in
`Packages/SuperDownKit/Sources/SuperDownSpace/Resources/`). Each keeps its own license.

## License

[MIT](LICENSE)

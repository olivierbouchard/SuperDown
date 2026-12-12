import Foundation

/// La page HTML de la visionneuse de diagrammes Mermaid (Q216). Le script de Mermaid n'y est pas : la visionneuse
/// l'ajoute à la page (`WKUserScript`, lu dans les ressources). Le texte du diagramme est posé en JSON dans un
/// `<script type="application/json">` (jamais exécuté) dont les `<`, `>` et `&` sont échappés : il ne peut ni fermer la
/// balise ni devenir du HTML. Mermaid tourne au plus strict (`securityLevel: 'strict'` : pas de HTML dans les libellés,
/// pas de clics ni de scripts). Une erreur de syntaxe est montrée en texte sous le diagramme absent.
public enum MermaidPage {
    public static func html(source: String, dark: Bool) -> String {
        let json = (try? String(data: JSONEncoder().encode(source), encoding: .utf8)) ?? "\"\""
        let safe = json.replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
        let background = dark ? "#1e1e1e" : "#ffffff"
        let ink = dark ? "#e6e6e6" : "#1d1d1f"
        return """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:">
        <style>
        html, body { margin: 0; background: \(background); color: \(ink); font: 13px -apple-system, sans-serif; }
        #diagram { padding: 24px; text-align: center; }
        #diagram svg { max-width: 100%; height: auto; }
        #error { display: none; margin: 24px; white-space: pre-wrap; font: 12px ui-monospace, monospace; color: \(ink); }
        </style></head>
        <body><div id="diagram"></div><pre id="error"></pre>
        <script type="application/json" id="source">\(safe)</script>
        <script>
        (async () => {
          const source = JSON.parse(document.getElementById('source').textContent);
          try {
            mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', theme: '\(dark ? "dark" : "default")' });
            const { svg } = await mermaid.render('superdown-diagram', source);
            document.getElementById('diagram').innerHTML = svg;
            window.webkit?.messageHandlers?.superdown?.postMessage('ok');
          } catch (e) {
            const box = document.getElementById('error');
            box.textContent = String(e && e.message ? e.message : e);
            box.style.display = 'block';
            window.webkit?.messageHandlers?.superdown?.postMessage('error');
          }
        })();
        </script></body></html>
        """
    }
}

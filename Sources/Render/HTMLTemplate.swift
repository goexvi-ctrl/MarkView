import Foundation

// Assembles the full HTML document from the rendered body and current settings.
// The template file (WebAssets/template.html) provides the static scaffold;
// this type injects the dynamic parts.
enum HTMLTemplate {

    @MainActor
    static func build(
        body: String,
        settings: SettingsStore,
        zoomFactor: Double,
        nonce: String,
        math: Bool = true,
        remoteImages: Bool
    ) -> String {
        // Load template from bundle (M3 wires the real path; stub inline for M1)
        let template = loadTemplate()
        let cssVars = buildCSSVars(settings: settings, zoomFactor: zoomFactor)
        // {{CSP}} first: it contains {{NONCE}}, filled in below. {{BODY}}
        // last, so placeholder text inside a document is left alone.
        return template
            .replacingOccurrences(of: "{{CSP}}", with: contentSecurityPolicy(remoteImages: remoteImages))
            .replacingOccurrences(of: "{{CSS_VARS}}", with: cssVars)
            .replacingOccurrences(of: "{{NONCE}}", with: nonce)
            .replacingOccurrences(of: "{{MATH}}", with: math ? "on" : "off")
            .replacingOccurrences(of: "{{BODY}}", with: body)
    }

    /// Content-Security-Policy for every page MarkView renders. The document
    /// is untrusted, so: scripts only from the bundle (asset:) or the one
    /// inline bridge script carrying the per-load nonce; no network
    /// connections of any kind (connect-src), which is what keeps a script
    /// that slips past the sanitizer from sending anything off the machine;
    /// images from the bundle, mvimg: (local, see LocalImagePolicy), data:
    /// and, with `remoteImages`, the web. Fetching one tells its server that
    /// the document was opened. Contains {{NONCE}}, replaced by the caller.
    static func contentSecurityPolicy(remoteImages: Bool) -> String {
        [
            "default-src 'none'",
            "script-src asset: 'nonce-{{NONCE}}'",
            "style-src asset: 'unsafe-inline'",
            "img-src asset: mvimg: data:" + (remoteImages ? " https: http:" : ""),
            "font-src asset: data:",
            "connect-src 'none'",
            "media-src 'none'",
            "object-src 'none'",
            "frame-src 'none'",
            "worker-src 'none'",
            "base-uri 'none'",
            "form-action 'none'",
        ].joined(separator: "; ")
    }

    private static func loadTemplate() -> String {
        if let url = Bundle.main.url(forResource: "template", withExtension: "html", subdirectory: "WebAssets"),
           let content = try? String(contentsOf: url, encoding: .utf8) {
            return content
        }
        return fallbackTemplate
    }

    @MainActor
    private static func buildCSSVars(settings: SettingsStore, zoomFactor: Double) -> String {
        let baseSize = settings.defaultFontSize
        return """
        :root {
          --body-font: \(settings.bodyFontCSS);
          --code-font: \(settings.codeFontCSS);
          --base-font-size: \(baseSize)px;
          --zoom: \(String(format: "%.2f", zoomFactor));
          --default-code-mode: \(settings.defaultCodeMode.rawValue);
        }
        """
    }

    // Minimal inline fallback used before WebAssets are bundled (M1 skeleton)
    private static let fallbackTemplate = """
    <!DOCTYPE html>
    <html>
    <head>
    <meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="{{CSP}}">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>{{CSS_VARS}}</style>
    <style>
    html { font-size: calc(var(--base-font-size) * var(--zoom)); }
    body { font-family: var(--body-font); margin: 2em auto; max-width: 860px; padding: 0 1em; }
    pre, code { font-family: var(--code-font); }
    </style>
    </head>
    <body>
    <script nonce="{{NONCE}}">const BRIDGE_NONCE = '{{NONCE}}';</script>
    {{BODY}}
    <script src="asset://shared.js"></script>
    <script src="asset://app.js"></script>
    </body>
    </html>
    """

    // MARK: - Comparison (H2 basic surface)

    /// Builds a self-contained side-by-side comparison document.
    /// The two bodies are already rendered via MarkdownRenderer (so they contain
    /// the full <h1>, <p>, <pre> etc. + sanitized HTML). We wrap them in panes.
    /// `nonce` is for the bridge, as for a single document.
    @MainActor
    static func buildComparison(
        leftBody: String,
        rightBody: String,
        leftLabel: String,
        rightLabel: String,
        stats: String,
        settings: SettingsStore,
        zoomFactor: Double,
        nonce: String,
        math: Bool,
        remoteImages: Bool
    ) -> String {
        let cssVars = buildCSSVars(settings: settings, zoomFactor: zoomFactor)
        let leftEsc = MarkdownRenderer.htmlEscape(leftLabel)
        let rightEsc = MarkdownRenderer.htmlEscape(rightLabel)
        let statsEsc = MarkdownRenderer.htmlEscape(stats)
        let csp = contentSecurityPolicy(remoteImages: remoteImages)
            .replacingOccurrences(of: "{{NONCE}}", with: nonce)

        return """
        <!DOCTYPE html>
        <html lang="en" data-math="\(math ? "on" : "off")" data-scroll="\(settings.scrollsSidesTogether ? "together" : "separately")">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>\(cssVars)</style>
        <link rel="stylesheet" href="asset://theme.css">
        <link rel="stylesheet" href="asset://vendor/katex.min.css">
        <link rel="stylesheet" href="asset://vendor/highlight-github.min.css">
        <style>
          /* Base comparison layout (full viewport, flex columns) */
          html, body {
            width: 100%;
            height: 100%;
            margin: 0;
            padding: 0;
            overflow: hidden;
            box-sizing: border-box;
          }
          body {
            font-family: var(--body-font);
            font-size: calc(var(--base-font-size) * var(--zoom));
            display: flex;
            flex-direction: column;
          }
          .compare-header {
            flex-shrink: 0;
            padding: 4px 10px;
            background: var(--color-canvas-subtle);
            border-bottom: 1px solid var(--color-border-default);
            font-family: var(--code-font);
            font-size: 10px;
            display: flex;
            align-items: center;
            gap: 8px;
            white-space: nowrap;
            box-sizing: border-box;
          }
          .compare-steps { display: flex; align-items: center; gap: 4px; flex-shrink: 0; margin-right: 8px; }
          .compare-steps[hidden] { display: none; }
          .compare-steps button {
            padding: 1px 8px;
            font: inherit;
            font-size: 11px;
            color: var(--color-fg-default);
            background: var(--color-canvas-default);
            border: 1px solid var(--color-border-default);
            border-radius: 4px;
          }
          .compare-steps button:active { background: var(--color-border-default); }
          .compare-panes {
            display: flex;
            flex: 1 1 0;
            min-height: 0;
            width: 100%;
            box-sizing: border-box;
          }
          .pane-wrapper {
            position: relative;
            flex: 1 1 0;
            min-height: 0;
            min-width: 0;
            display: flex;
          }
          .compare-pane {
            flex: 1 1 0;
            min-width: 0;
            overflow: auto;
            padding: 12px 16px;
            box-sizing: border-box;
            scrollbar-width: none; /* Firefox */
            outline: none;
          }
          .compare-pane::-webkit-scrollbar {
            display: none; /* Chrome/Safari/Edge */
          }
          .scrollbar-track {
            position: absolute;
            top: 0;
            right: 0;
            bottom: 0;
            width: 12px;
            background-color: var(--color-canvas-subtle);
            z-index: 10;
            cursor: pointer;
          }
          .scrollbar-thumb {
            position: absolute;
            left: 1px;
            right: 1px;
            background-color: var(--color-fg-muted);
            opacity: 0.45;
            border-radius: 6px;
            min-height: 20px;
            cursor: grab;
          }
          .diff-marker {
            position: absolute;
            left: 0;
            right: 0;
            border-radius: 2px;
            pointer-events: none;
            z-index: 11;
          }
          .left-track .diff-marker { background-color: #d73a49; }
          .right-track .diff-marker { background-color: #28a745; }
          .pane-with-gutter + .pane-with-gutter .compare-pane {
            border-left: 1px solid var(--color-border-default);
          }
          .pane-label {
            font-family: var(--code-font);
            font-size: 11px;
            font-weight: 600;
            margin: 0 0 8px 0;
            padding-bottom: 4px;
            border-bottom: 1px solid var(--color-border-muted);
            opacity: 0.85;
          }
        </style>
        <!-- Strong override after theme.css so comparison always uses full window width
             (no "page" max-width cap, and no auto side margins). This also ensures
             the flex panes can grow to 50% each when the window is widened. -->
        <style>
          body {
            max-width: none !important;
            margin: 0 !important;
            padding: 0 !important;
          }
          .compare-panes { width: 100% !important; display: flex !important; }
          .pane-with-gutter { flex: 1 1 0 !important; min-width: 0 !important; }
          /* On paper: both panes in full, side by side. */
          @media print {
            html, body { height: auto; overflow: visible; }
            body { display: block; font-size: 1rem; }
            .scrollbar-track, .compare-steps, #scroll-mode { display: none; }
            .pane-wrapper { display: block; }
            .compare-pane { overflow: visible; }
          }
        </style>
        </head>
        <body>
        <script nonce="\(nonce)">const BRIDGE_NONCE = '\(nonce)';</script>
        <div class="compare-header">
          <span class="compare-steps" hidden>
            <button id="previous-change" title="Previous change (p)" aria-label="Previous change">↑</button>
            <button id="next-change" title="Next change (n)" aria-label="Next change">↓</button>
            <span id="change-count" aria-live="polite"></span>
          </span>
          <span>Older: <strong>\(leftEsc)</strong></span>
          <span style="opacity:0.6">•</span>
          <span>\(statsEsc)</span>
          <span style="opacity:0.6">•</span>
          <span>Newer: <strong>\(rightEsc)</strong></span>
          <span id="scroll-mode" style="margin-left:auto;opacity:0.7"></span>
        </div>
        <div class="compare-panes">
          <div class="pane-wrapper">
            <div class="compare-pane" id="left-pane" tabindex="0">
              <div class="pane-label">\(leftEsc)</div>
              <div class="pane-content"><template>\(leftBody)</template></div>
            </div>
            <div class="scrollbar-track left-track" id="left-track">
              <div class="scrollbar-thumb" id="left-thumb"></div>
            </div>
          </div>
          <div class="pane-wrapper">
            <div class="compare-pane" id="right-pane" tabindex="0">
              <div class="pane-label">\(rightEsc)</div>
              <div class="pane-content"><template>\(rightBody)</template></div>
            </div>
            <div class="scrollbar-track right-track" id="right-track">
              <div class="scrollbar-thumb" id="right-thumb"></div>
            </div>
          </div>
        </div>
        <script src="asset://vendor/highlight.min.js"></script>
        <script src="asset://vendor/katex.min.js"></script>
        <script src="asset://vendor/katex-auto-render.min.js"></script>
        <script src="asset://vendor/mermaid.min.js"></script>
        <!-- Cmd-F find. find.js defines window.markviewFind/Step/ClearFind and, with
             no #content in this page, searches document.body (both diff panes). -->
        <script src="asset://find.js"></script>
        <script src="asset://math.js"></script>
        <script src="asset://diagrams.js"></script>
        <script src="asset://print.js"></script>
        <script src="asset://shared.js"></script>
        <script src="asset://compare.js"></script>
        </body>
        </html>
        """
    }
}

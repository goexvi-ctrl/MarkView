## Vendored Libraries

| Library | Version | Notes |
|---------|---------|-------|
| cmark-gfm | 0.29.0.gfm.13 | GitHub's Markdown parser; vendored C target at Vendor/CmarkGFM/ |
| highlight.js | 11.9.0 | Code syntax highlighting; highlight.min.js + github.min.css |
| KaTeX | 0.16.9 | LaTeX math; katex.min.js + katex-auto-render.min.js + katex.min.css + 20 woff2 fonts |
| Mermaid | 10.6.1 | Diagram rendering (client-side in WKWebView via mermaid.min.js + app.js) |

All web libraries are in Resources/WebAssets/vendor/ and are served via the asset:// scheme
handler. No CDN fetch occurs at runtime. Mermaid diagrams are rendered using the real
reference implementation (not a reimplementation) for full syntax support and fidelity.

cmark-gfm generated files (config.h, cmark-gfm_version.h, cmark-gfm_export.h) were created
manually from the cmake templates with values for 0.29.0.gfm.13.

The licenses of all of these, and of the packages compiled into mermaid.min.js, are in
THIRD_PARTY_LICENSES. Update that file when a library here changes.

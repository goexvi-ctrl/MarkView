/* MarkView print.js - gets a page ready for paper and PDF.
 *
 * Loaded by both the normal document template and the comparison page. Swift
 * waits for preparePrint() before it prints, and calls finishPrint() after.
 * The rest is the print part of theme.css. WebKit itself uses the light colors.
 */
'use strict';

let undoPrint = [];

async function preparePrint() {
  finishPrint();

  // Mermaid put the colors of the dark theme into its diagrams.
  if (typeof reRenderMermaid === 'function' && currentMermaidMode === 'dark') {
    undoPrint.push(() => reRenderMermaid('dark'));
    await reRenderMermaid('light');
  }

  // WebKit writes links into a PDF. A link to a local file would be of no use
  // there, and would tell whoever gets the PDF the path of this document.
  document.querySelectorAll('a').forEach(function(a) {
    ['href', 'xlink:href'].forEach(function(name) {
      const href = a.getAttribute(name);
      if (href === null || /^(https?|mailto|tel):/i.test(href)) return;
      undoPrint.push(() => a.setAttribute(name, href));
      const target = href.startsWith('#') && typeof findLinkTarget === 'function' && findLinkTarget(href.slice(1));
      if (target) {
        a.setAttribute(name, '#' + (target.id || target.getAttribute('name')));
      } else {
        a.removeAttribute(name);
      }
    });
  });
}

function finishPrint() {
  undoPrint.splice(0).forEach(undo => undo());
}

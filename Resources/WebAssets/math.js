/* MarkView math.js - typesets formulas with KaTeX.
 *
 * Loaded by both the normal document template and the comparison page.
 *
 * MarkdownRenderer has marked the formulas that use dollar signs; nothing else
 * with a dollar sign is math. \(...\) and \[...\] have no other meaning once
 * they reach the page (in Markdown their backslashes must be doubled), so those
 * are searched for here. A page with math turned off has data-math="off" on
 * <html> and shows what the author typed.
 */
'use strict';

function runKaTeX() {
  if (document.documentElement.dataset.math === 'off' || typeof katex === 'undefined') return;

  document.querySelectorAll('.math-inline, .math-display').forEach(function(el) {
    if (el.closest('pre, code')) return;
    const source = el.textContent;
    const delimiter = el.classList.contains('math-display') ? '$$' : '$';
    if (source.length <= 2 * delimiter.length ||
        !source.startsWith(delimiter) || !source.endsWith(delimiter)) return;
    katex.render(source.slice(delimiter.length, -delimiter.length), el,
                 { displayMode: delimiter === '$$', throwOnError: false });
  });

  if (typeof renderMathInElement === 'undefined') return;
  renderMathInElement(document.body, {
    delimiters: [
      { left: '\\[', right: '\\]', display: true  },
      { left: '\\(', right: '\\)', display: false },
    ],
    ignoredTags: ['script', 'noscript', 'style', 'textarea', 'pre', 'code', 'option'],
    ignoredClasses: ['mermaid', 'katex', 'katex-error'],
    throwOnError: false
  });
}

// Called from Swift, to offer the switch for math only where there is some.
function hasMath() {
  return document.querySelector('.katex, .katex-error') !== null;
}

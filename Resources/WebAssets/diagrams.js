/* MarkView diagrams.js - draws Mermaid diagrams.
 *
 * Loaded by both the normal document template and the comparison page.
 */
'use strict';

// Mermaid diagrams are rendered client-side using the vendored mermaid.js
// (see Design.md 5.4). We convert <pre><code class="language-mermaid"> blocks
// into <div class="mermaid"> containers and invoke mermaid to render them.
// Original source is stashed in data-mermaid-source to support theme switches
// without a full document reload.

function getMermaidConfig(mode) {
  const dark = (mode === 'dark');
  // 'base' + variables gives GitHub-like results and clean light/dark switching.
  return {
    startOnLoad: false,
    // The document is untrusted. 'loose' would let "click A href" link to
    // local files and apps.
    securityLevel: 'strict',
    theme: 'base',
    themeVariables: dark ? {
      primaryColor: '#21262d',
      primaryTextColor: '#e6edf3',
      primaryBorderColor: '#30363d',
      lineColor: '#8b949e',
      secondaryColor: '#161b22',
      tertiaryColor: '#0d1117',
      noteBkgColor: '#161b22',
      noteTextColor: '#8b949e',
      fontFamily: 'var(--code-font, ui-monospace, monospace)',
      fontSize: '16px'
    } : {
      primaryColor: '#eaeef2',
      primaryTextColor: '#1f2328',
      primaryBorderColor: '#d0d7de',
      lineColor: '#57606a',
      secondaryColor: '#f6f8fa',
      tertiaryColor: '#ffffff',
      noteBkgColor: '#f6f8fa',
      noteTextColor: '#57606a',
      fontFamily: 'var(--code-font, ui-monospace, monospace)',
      fontSize: '16px'
    }
  };
}

let currentMermaidMode = matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';

function initMermaid(mode) {
  if (typeof mermaid === 'undefined') return;
  currentMermaidMode = mode || 'light';
  try { mermaid.initialize(getMermaidConfig(currentMermaidMode)); } catch (e) { console.error(e); }
}

function escapeHtml(str) {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function callRender(id, source) {
  // Normalize the various render calling conventions across mermaid versions.
  // Some return a promise resolving to {svg, ...}, some may return the svg string directly,
  // and older builds used a callback as the 3rd argument.
  return new Promise((resolve, reject) => {
    try {
      const ret = mermaid.render(id, source);
      if (ret && typeof ret.then === 'function') {
        ret.then(resolve, reject);
      } else if (ret && typeof ret === 'string') {
        resolve({ svg: ret });
      } else {
        // Fallback to classic callback form if the library expects it
        mermaid.render(id, source, (svg) => resolve({ svg }), reject);
      }
    } catch (e) {
      reject(e);
    }
  });
}

async function renderMermaidDiagram(container, source) {
  // Use the explicit render API for maximum control and reliability.
  try {
    const id = container.id || ('mermaid-' + Math.random().toString(36).slice(2));
    container.id = id;
    // Make sure we are initialized before asking for a render.
    if (typeof mermaid.initialize === 'function') {
      try { mermaid.initialize(getMermaidConfig(currentMermaidMode)); } catch(_) {}
    }
    // Not the container's own id: mermaid removes the element that has it.
    const result = await callRender(id + '-svg', source);
    if (result && result.svg) {
      container.innerHTML = result.svg;
      return true;
    }
    throw new Error('no svg in render result');
  } catch (err) {
    console.error('Mermaid render failed:', err);
    const fb = document.createElement('pre');
    fb.className = container.className.replace('mermaid', 'mermaid-fallback');
    if (container.dataset.change) fb.dataset.change = container.dataset.change;
    fb.dataset.sameText = container.dataset.sameText;
    fb.innerHTML = '<div style="font-size:10px;opacity:0.6;margin-bottom:4px;">[mermaid source – render failed]</div><code>' + escapeHtml(source) + '</code>';
    container.replaceWith(fb);
    return false;
  }
}

function looksLikeMermaid(text) {
  const firstLine = (text || '').trim().split(/\r?\n/)[0].trim().toLowerCase();
  const starters = [
    'graph ', 'flowchart', 'sequencediagram', 'classdiagram',
    'erdiagram', 'statediagram', 'gantt', 'pie ', 'journey',
    'gitgraph', 'mindmap', 'quadrantchart', 'timeline'
  ];
  return starters.some(s => firstLine.startsWith(s));
}

function runMermaid() {
  if (typeof mermaid === 'undefined') {
    console.warn('[MarkView] mermaid.js not present; ```mermaid blocks will render as plain code.');
    return;
  }

  // Initialize FIRST so that renders that happen inside the async jobs see the config.
  initMermaid(currentMermaidMode);

  // Collect candidates: standard language-mermaid class, or blocks whose content
  // looks like a mermaid diagram (to be robust if cmark didn't emit the class).
  const candidates = [];
  document.querySelectorAll('pre code').forEach(code => {
    const cls = code.className || '';
    const text = code.textContent || '';
    if (cls.includes('language-mermaid') || looksLikeMermaid(text)) {
      candidates.push(code);
    }
  });
  if (candidates.length === 0) return;

  const jobs = [];
  candidates.forEach(function(codeEl, i) {
    const src = (codeEl.textContent || '').trim();
    const pre = codeEl.parentNode;
    if (!pre || !pre.parentNode) return;

    const container = document.createElement('div');
    container.className = 'mermaid';
    container.id = 'mermaid-' + i;
    container.dataset.mermaidSource = src;
    // In a comparison a diagram is marked as a whole.
    const mark = codeEl.querySelector('.diff-removed, .diff-added');
    if (mark) container.classList.add(mark.className);
    const changes = Array.from(codeEl.querySelectorAll('[data-change]'), el => el.dataset.change);
    if (changes.length) container.dataset.change = Array.from(new Set(changes)).join(' ');
    // How much of it is the same on both sides, for compare.js.
    codeEl.querySelectorAll('.diff-removed, .diff-added').forEach(el => el.remove());
    container.dataset.sameText = codeEl.textContent.replace(/[ \t-\r]/g, '').length;

    pre.parentNode.replaceChild(container, pre);

    // Kick off explicit render
    jobs.push(renderMermaidDiagram(container, src));
  });

  Promise.allSettled(jobs);
}

function reRenderMermaid(mode) {
  if (typeof mermaid === 'undefined' || mode === currentMermaidMode) return Promise.resolve();
  currentMermaidMode = mode;
  const diagrams = document.querySelectorAll('.mermaid[data-mermaid-source]');
  if (diagrams.length === 0) return Promise.resolve();

  initMermaid(mode);

  return Promise.allSettled(Array.from(diagrams, function(el) {
    const src = el.dataset.mermaidSource;
    if (!src) return null;
    el.innerHTML = '';
    return renderMermaidDiagram(el, src);
  }));
}

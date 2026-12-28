/* MarkView app.js - bridge, slug assignment, code controls, zoom, render pipeline */
'use strict';

// ---- Bridge helpers ----

function sendBridge(type, payload) {
  if (typeof window.webkit === 'undefined') return;
  window.webkit.messageHandlers.bridge.postMessage({
    nonce: BRIDGE_NONCE,
    type: type,
    payload: payload || {}
  });
}

// ---- Heading slug assignment (GitHub algorithm) ----
// Must run before Mermaid and highlight.js. HeadingSlugger.swift is the same
// algorithm; the tests compare the two.

function makeSlugger() {
  const used = new Map();  // slug -> last number appended to it
  return function(text) {
    const base = text.toLowerCase()
      .replace(/\s/g, ' ')
      .replace(/[^\p{L}\p{M}\p{N}\p{Pc} -]/gu, '')
      .replace(/ /g, '-');
    let slug = base;
    while (used.has(slug)) {
      used.set(base, used.get(base) + 1);
      slug = base + '-' + used.get(base);
    }
    used.set(slug, 0);
    return slug;
  };
}

function assignHeadingSlugs() {
  const slug = makeSlugger();
  headings = [];
  document.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(function(h) {
    const text = (h.textContent || '').trim();
    h.id = slug(text);
    // Taken now: KaTeX will add its own text to formulas.
    const image = h.querySelector('img[alt]');
    const title = text || (image && image.alt.trim());
    if (title) headings.push({ element: h, level: Number(h.tagName[1]), title: title.replace(/\s+/g, ' ') });
  });
}

// ---- Outline ----
// Swift shows the headings in a list, asks for them with outline(), and is told
// which one the reader is at. Headings are known by their index.

let headings = [];         // {element, level, title}
let reportedHeading = -1;
let chosenHeading = -1;    // picked in the list; stays current until the reader scrolls
let settleTimer = 0;       // nonzero while the page still scrolls to it

function outline() {
  reportedHeading = currentHeading();
  return { headings: headings.map(h => ({ level: h.level, title: h.title })), current: reportedHeading };
}

function currentHeading() {
  if (chosenHeading >= 0) return chosenHeading;
  const page = document.documentElement;
  // The last sections may be too short to reach the top.
  if (scrollY > 0 && scrollY + innerHeight >= page.scrollHeight - 2) return headings.length - 1;
  const line = (parseFloat(getComputedStyle(page).scrollPaddingTop) || 0) + 80;
  let current = -1;
  for (let i = 0; i < headings.length; i++) {
    const el = headings[i].element;
    if (el.getClientRects().length === 0) continue;  // in a closed <details>
    if (el.getBoundingClientRect().top > line) break;
    current = i;
  }
  return current;
}

function reportHeading() {
  const current = currentHeading();
  if (current === reportedHeading) return;
  reportedHeading = current;
  sendBridge('currentHeading', { index: current });
}

function settle() {
  clearTimeout(settleTimer);
  settleTimer = setTimeout(function() { settleTimer = 0; }, 250);
}

function scrollToHeading(index) {
  const heading = headings[index];
  if (!heading) return;
  for (let d = heading.element.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
  chosenHeading = index;
  settle();
  heading.element.scrollIntoView({ behavior: 'smooth' });
  reportHeading();
}

// Called on initial DOMContentLoaded and also from Swift on content-only reloads
// (Cmd-R / FileWatcher). This keeps the <head> + script shell stable so the
// Web Inspector and custom asset:// scheme don't get into the duplicated-head
// mess that full loadHTMLString re-parses can cause.
function initializeDocumentContent() {
  try { assignHeadingSlugs(); } catch(e) { console.error(e); }
  try { runMermaid();         } catch(e) { console.error(e); }
  try { runHighlightJS();     } catch(e) { console.error(e); }
  try { runKaTeX();           } catch(e) { console.error(e); }
  try { attachCodeToolbars(); } catch(e) { console.error(e); }
}

function replaceDocumentContent(newBody, math) {
  document.documentElement.dataset.math = math ? 'on' : 'off';
  chosenHeading = -1;
  const article = document.getElementById('content');
  if (article) {
    article.innerHTML = newBody || '';
  }
  // Re-run the full post-processing pipeline on the new content.
  initializeDocumentContent();
}

// Diagrams (runMermaid, reRenderMermaid) are in diagrams.js.

// ---- Syntax highlighting (runs after Mermaid, excludes language-mermaid) ----

function runHighlightJS() {
  if (typeof hljs === 'undefined') return;
  document.querySelectorAll('pre code[class*="language-"]').forEach(function(block) {
    if (block.classList.contains('language-mermaid')) return;
    hljs.highlightElement(block);
  });
}

// Math (runKaTeX) is in math.js. It runs last.

// ---- Code block controls (M7) ----

// index -> 'scroll' | 'shrink', for the blocks where the user chose one. The
// others follow the setting, which HTMLTemplate puts in the page's <style>.
var codeBlockModes = {};
var defaultCodeMode =
  getComputedStyle(document.documentElement).getPropertyValue('--default-code-mode').trim() || 'scroll';

function codeModeLabel(mode) {
  return mode === 'shrink' ? 'Scroll' : 'Shrink';
}

function setDefaultCodeMode(mode) {
  if (mode === defaultCodeMode) return;
  defaultCodeMode = mode;
  document.querySelectorAll('.code-mode-btn').forEach(function(btn) {
    if (codeBlockModes[btn.dataset.block]) return;
    applyCodeMode(btn.closest('pre'), mode);
    btn.textContent = codeModeLabel(mode);
  });
}

function attachCodeToolbars() {
  document.querySelectorAll('pre').forEach(function(pre, idx) {
    if (pre.querySelector('.mermaid') || pre.classList.contains('plain-text')) return;
    const code = pre.querySelector('code');
    if (!code) return;

    const mode = codeBlockModes[idx] || defaultCodeMode;
    applyCodeMode(pre, mode);

    const toolbar = document.createElement('div');
    toolbar.className = 'code-toolbar';

    // Copy button
    const copyBtn = document.createElement('button');
    copyBtn.className = 'toolbar-btn';
    copyBtn.title = 'Copy';
    copyBtn.textContent = 'Copy';
    copyBtn.addEventListener('click', function() {
      sendBridge('copyCode', { text: code.textContent });
      copyBtn.textContent = 'Copied!';
      setTimeout(function() { copyBtn.textContent = 'Copy'; }, 1500);
    });

    // Mode toggle button
    const modeBtn = document.createElement('button');
    modeBtn.className = 'toolbar-btn code-mode-btn';
    modeBtn.dataset.block = idx;
    modeBtn.title = 'Toggle view mode';
    modeBtn.textContent = codeModeLabel(mode);
    modeBtn.addEventListener('click', function() {
      const current = codeBlockModes[idx] || defaultCodeMode;
      const next = current === 'scroll' ? 'shrink' : 'scroll';
      codeBlockModes[idx] = next;
      applyCodeMode(pre, next);
      modeBtn.textContent = codeModeLabel(next);
    });

    toolbar.appendChild(copyBtn);
    toolbar.appendChild(modeBtn);
    pre.appendChild(toolbar);
  });
}

function applyCodeMode(pre, mode) {
  if (mode === 'shrink') {
    pre.classList.add('shrink-mode');
    applyShrinkFit(pre);
  } else {
    pre.classList.remove('shrink-mode');
    pre.style.fontSize = '';
  }
}

function applyShrinkFit(pre) {
  const code = pre.querySelector('code') || pre;
  pre.style.fontSize = '';  // reset first
  const baseSize = parseFloat(getComputedStyle(pre).fontSize) || 14;
  let size = baseSize;
  const floor = 7;
  // Reduce font size until scrollWidth <= clientWidth or floor
  for (let i = 0; i < 20 && pre.scrollWidth > pre.clientWidth && size > floor; i++) {
    size = Math.floor(size * pre.clientWidth / pre.scrollWidth);
    pre.style.fontSize = size + 'px';
  }
  if (pre.scrollWidth > pre.clientWidth) {
    // Still overflows at floor; fall back to scroll
    pre.classList.remove('shrink-mode');
    pre.style.fontSize = '';
  }
}

// Recompute shrink blocks on resize
var resizeObserver = new ResizeObserver(function() {
  document.querySelectorAll('pre.shrink-mode').forEach(function(pre, idx) {
    applyShrinkFit(pre);
  });
});
resizeObserver.observe(document.body);

// ---- Zoom ----

function setZoom(factor) {
  document.documentElement.style.setProperty('--zoom', factor);
  // Recompute shrink-fit blocks after zoom
  document.querySelectorAll('pre.shrink-mode').forEach(applyShrinkFit);
}

// ---- Scroll helpers ----

function restoreScroll(y) {
  window.scrollTo(0, y);
}

// An anchor the document defines (<a id="x"> or <a name="x">) has a prefix from
// HTMLSanitizer; it comes first, so that "x" is not taken for an id of the page.
// The other ids are those of headings and footnotes.
function findAnchor(slug) {
  const own = 'user-content-' + slug;
  return document.getElementById(own) || document.getElementsByName(own)[0] ||
         document.getElementById(slug);
}

function findLinkTarget(slug) {
  const el = findAnchor(slug);
  if (el) return el;
  // cmark percent-encodes the link: "#é" arrives as "#%C3%A9".
  try { return findAnchor(decodeURIComponent(slug)); } catch (e) { return null; }
}

function scrollToAnchor(slug) {
  const el = findLinkTarget(slug);
  if (el) el.scrollIntoView({ behavior: 'smooth' });
}

// ---- Settings update ----

function applySettings(json) {
  const s = (typeof json === 'string') ? JSON.parse(json) : json;
  const root = document.documentElement.style;
  if (s.bodyFont)     root.setProperty('--body-font', s.bodyFont);
  if (s.codeFont)     root.setProperty('--code-font', s.codeFont);
  if (s.baseFontSize) root.setProperty('--base-font-size', s.baseFontSize);
  if (s.defaultCodeMode) setDefaultCodeMode(s.defaultCodeMode);
}

// ---- Appearance (dark/light) ----

function setAppearance(mode) {
  document.documentElement.setAttribute('data-color-scheme', mode);
  // Re-render mermaid diagrams with a theme matching the new mode.
  // This avoids a costly full document reload.
  try { reRenderMermaid(mode); } catch (e) { console.error(e); }
}

// ---- Link interception ----
// All <a> clicks are sent over the bridge so Swift can classify them.

document.addEventListener('click', function(e) {
  const a = e.target.closest('a');
  if (!a) return;
  const href = a.getAttribute('href');
  if (!href) return;
  // Let the navigation delegate handle it; send href to Swift
  e.preventDefault();
  sendBridge('openLink', { href: href });
}, true);

// ---- Scroll position reporting ----

window.addEventListener('scroll', function() {
  sendBridge('scrollPosition', { y: window.scrollY });
  if (settleTimer) settle(); else chosenHeading = -1;
  reportHeading();
}, { passive: true });

// ---- History stepping (while reviewing git versions) ----
// Supports arrow keys and the < > keys (and their unshifted , . equivalents).
// Shift + the key opens the adjacent revision in a new window instead of
// replacing the current view. This is active for both live and historical views
// so you can start browsing history directly from a normal document view.

// Swift turns this on for documents that have a git history; elsewhere the keys
// keep their usual meaning.
let historyKeys = false;
function setHistoryKeys(on) { historyKeys = on; }

// The arrow keys scroll wide code or a wide table after a click in it.
let clicked = null;
document.addEventListener('mousedown', function(e) { clicked = e.target; }, true);

function scrollsSideways(el) {
  for (; el && el !== document.body && el.nodeType === 1; el = el.parentElement) {
    if (el.scrollWidth > el.clientWidth && /auto|scroll/.test(getComputedStyle(el).overflowX)) return true;
  }
  return false;
}

document.addEventListener('keydown', function(e) {
  if (!historyKeys || e.metaKey || e.ctrlKey || e.altKey) return;
  // Ignore if focus is in an editable control (future-proofing; viewer has none today).
  const target = e.target;
  if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA' || target.isContentEditable)) return;

  if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
    if (scrollsSideways(clicked)) return;
    if (e.shiftKey && !getSelection().isCollapsed) return;  // extends the selection
  }

  let delta = 0;
  let newWindow = !!e.shiftKey;

  if (e.key === 'ArrowLeft' || e.key === ',') {
    delta = -1; // older revision (earlier in time)
  } else if (e.key === 'ArrowRight' || e.key === '.') {
    delta = +1; // newer revision (later, toward live / working tree)
  } else if (e.key === '<') {
    delta = -1;
    newWindow = true;
  } else if (e.key === '>') {
    delta = +1;
    newWindow = true;
  }

  if (delta !== 0) {
    sendBridge('historyStep', { delta: delta, newWindow: newWindow });
    e.preventDefault();
  }
}, true);

// ---- Find in page (Cmd-F) ----
// The find implementation lives in find.js (loaded separately by both the normal
// template and the comparison/diff page), so it is shared rather than duplicated.

// ---- Initialization pipeline ----
// Order is critical: slugger -> runMermaid -> highlight.js -> KaTeX

document.addEventListener('DOMContentLoaded', function() {
  initializeDocumentContent();
  sendBridge('domReady', { height: document.body.scrollHeight });
});

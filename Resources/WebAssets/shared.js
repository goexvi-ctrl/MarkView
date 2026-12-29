/* MarkView shared.js - links and messages to Swift.
 *
 * Loaded by both the normal document template and the comparison page. Both set
 * BRIDGE_NONCE; Swift ignores messages without it.
 */
'use strict';

function sendBridge(type, payload) {
  if (typeof window.webkit === 'undefined') return;
  window.webkit.messageHandlers.bridge.postMessage({
    nonce: BRIDGE_NONCE,
    type: type,
    payload: payload || {}
  });
}

// The id of a heading (GitHub algorithm). HeadingSlugger.swift is the same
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

// What find returns for the slug as it is or, as cmark percent-encodes links
// ("#é" arrives as "#%C3%A9"), decoded.
function findDecoded(slug, find) {
  const el = find(slug);
  if (el) return el;
  try { return find(decodeURIComponent(slug)); } catch (e) { return null; }
}

// Opens the collapsed sections (<details>) that an element is in.
function openAround(el) {
  for (let d = el.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
}

/* MarkView compare.js - the page that shows two documents side by side.
 *
 * HTMLTemplate.buildComparison makes the page, and DiffAnnotator has marked the
 * differences in it with the classes diff-removed (left) and diff-added (right).
 * This typesets the documents as app.js does for a single one, and runs the
 * scrollbars of the two panes, which show where the marks are.
 */
'use strict';

// ---- Code ----

// highlight.js starts from the plain text, so the marks are taken out before
// and put back after, by their position in the text.
function highlightKeepingMarks(code) {
  const marks = [];
  let position = 0;
  textNodes(code).forEach(function(node) {
    const end = position + node.nodeValue.length;
    const mark = node.parentNode.closest('.diff-removed, .diff-added');
    if (mark) marks.push({ start: position, end: end, like: mark });
    position = end;
  });
  if (marks.length) code.textContent = code.textContent;
  hljs.highlightElement(code);
  if (marks.length) putMarks(code, marks);
}

function textNodes(el) {
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  const nodes = [];
  while (walker.nextNode()) nodes.push(walker.currentNode);
  return nodes;
}

function putMarks(code, marks) {
  let position = 0, m = 0;
  textNodes(code).forEach(function(node) {
    const text = node.nodeValue, start = position, end = start + text.length;
    position = end;
    while (m < marks.length && marks[m].end <= start) m++;
    if (m === marks.length || marks[m].start >= end) return;

    const pieces = document.createDocumentFragment();
    let done = start;
    for (let k = m; k < marks.length && marks[k].start < end; k++) {
      const from = Math.max(marks[k].start, start), to = Math.min(marks[k].end, end);
      if (from > done) pieces.append(text.slice(done - start, from - start));
      const mark = marks[k].like.cloneNode(false);
      mark.textContent = text.slice(from - start, to - start);
      pieces.append(mark);
      done = to;
    }
    if (done < end) pieces.append(text.slice(done - start));
    node.replaceWith(pieces);
  });
}

// ---- Scrollbars ----

function setUpPane(side, markSelector) {
  const pane = document.getElementById(side + '-pane');
  const track = document.getElementById(side + '-track');
  const thumb = document.getElementById(side + '-thumb');

  function updateThumb() {
    const range = pane.scrollHeight - pane.clientHeight;
    thumb.style.display = range > 0 ? 'block' : 'none';
    if (range <= 0) return;
    const height = Math.max(20, track.clientHeight * pane.clientHeight / pane.scrollHeight);
    thumb.style.height = height + 'px';
    thumb.style.top = (track.clientHeight - height) * pane.scrollTop / range + 'px';
  }

  function placeMarkers() {
    track.querySelectorAll('.diff-marker').forEach(m => m.remove());
    const top = pane.getBoundingClientRect().top - pane.scrollTop;
    const scale = track.clientHeight / pane.scrollHeight;
    const places = [];
    pane.querySelectorAll(markSelector).forEach(function(el) {
      if (el.getClientRects().length === 0) return;  // in a closed <details>
      const box = el.getBoundingClientRect();
      const start = Math.round((box.top - top) * scale);
      places.push([start, Math.max(start + 4, Math.round((box.bottom - top) * scale))]);
    });
    // Those that touch become one, so there are never more than the track has room for.
    places.sort((a, b) => a[0] - b[0]);
    const joined = [];
    places.forEach(function(place) {
      const last = joined[joined.length - 1];
      if (last && place[0] <= last[1]) last[1] = Math.max(last[1], place[1]); else joined.push(place);
    });
    joined.forEach(function(place) {
      const marker = document.createElement('div');
      marker.className = 'diff-marker';
      marker.style.top = place[0] + 'px';
      marker.style.height = place[1] - place[0] + 'px';
      track.append(marker);
    });
  }

  pane.addEventListener('scroll', updateThumb);

  // A click beside the thumb goes there.
  track.addEventListener('click', function(e) {
    if (e.target === thumb) return;
    const box = track.getBoundingClientRect();
    pane.scrollTo({ top: (e.clientY - box.top) / box.height * (pane.scrollHeight - pane.clientHeight),
                    behavior: 'smooth' });
  });

  let drag = null;
  thumb.addEventListener('mousedown', function(e) {
    drag = { y: e.clientY, scroll: pane.scrollTop };
    document.body.style.userSelect = 'none';
    e.preventDefault();
  });
  document.addEventListener('mousemove', function(e) {
    if (!drag) return;
    pane.scrollTop = drag.scroll + (e.clientY - drag.y) * (pane.scrollHeight - pane.clientHeight)
      / (track.clientHeight - thumb.clientHeight);
  });
  document.addEventListener('mouseup', function() {
    if (!drag) return;
    drag = null;
    document.body.style.userSelect = '';
  });

  // Also when an image or a diagram gets its size, a <details> is opened, ...
  const observer = new ResizeObserver(function() { updateThumb(); placeMarkers(); });
  observer.observe(pane);
  observer.observe(pane.querySelector('.pane-content'));
}

// ---- Called from Swift, as for a single document ----

function setAppearance(mode) {
  reRenderMermaid(mode);
}

// ---- Start ----
// The order matters: diagrams, code, math.

document.addEventListener('DOMContentLoaded', function() {
  // Each document was parsed on its own, in a <template>: a tag it does not
  // close, or closes once too often, cannot reach the rest of the page.
  document.querySelectorAll('.pane-content > template').forEach(t => t.replaceWith(t.content));

  try { runMermaid(); } catch (e) { console.error(e); }
  try {
    document.querySelectorAll('pre code[class*="language-"]').forEach(highlightKeepingMarks);
  } catch (e) { console.error(e); }
  try { runKaTeX(); } catch (e) { console.error(e); }
  setUpPane('left', '.diff-removed');
  setUpPane('right', '.diff-added');
});

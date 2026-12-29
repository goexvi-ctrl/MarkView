/* MarkView compare.js - the page that shows two documents side by side.
 *
 * HTMLTemplate.buildComparison makes the page, and DiffAnnotator has marked the
 * differences in it with the classes diff-removed (left) and diff-added (right).
 * This typesets the documents as app.js does for a single one, runs the
 * scrollbars of the two panes, which show where the marks are, and steps from
 * change to change.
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
  const places = placesIn(code);
  if (marks.length || places.length) code.textContent = code.textContent;
  hljs.highlightElement(code);
  if (marks.length) putMarks(code, marks);
  if (places.length) putPlaces(code, places);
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

// The empty elements that say where a change of the other side would be.
function placesIn(code) {
  const places = [];
  const walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
  let position = 0;
  while (walker.nextNode()) {
    const node = walker.currentNode;
    if (node.nodeType === Node.TEXT_NODE) position += node.nodeValue.length;
    else if (node.classList.contains('diff-place')) places.push({ at: position, el: node });
  }
  return places;
}

function putPlaces(code, places) {
  let position = 0, p = 0;
  textNodes(code).forEach(function(node) {
    const start = position;
    position += node.nodeValue.length;
    // Cut off from the end, so that the offsets before stay right.
    const first = p;
    while (p < places.length && places[p].at < position) p++;
    for (let k = p - 1; k >= first; k--) node.splitText(places[k].at - start).before(places[k].el);
  });
  places.slice(p).forEach(place => code.append(place.el));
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

// ---- Previous and next change ----
// Marks have the number of their change in data-change, a diagram those of all
// changes in it. Every change has an element on both sides: where one side has
// nothing marked, it has an empty .diff-place.

let changes = [];       // of each, its numbers
let currentChange = -1;
let shownAt = [0, 0];   // where the panes were scrolled to for it

const panes = () => ['left-pane', 'right-pane'].map(id => document.getElementById(id));

function findChanges() {
  const last = new Map();  // number -> the change it is in
  document.querySelectorAll('.compare-pane [data-change]').forEach(function(el) {
    const joined = new Set();
    el.dataset.change.split(' ').forEach(function(number) {
      (last.get(number) || [number]).forEach(n => joined.add(n));
    });
    const change = Array.from(joined);
    change.forEach(number => last.set(number, change));
  });
  changes = Array.from(new Set(last.values()));
  changes.forEach(change => change.sort((a, b) => a - b));
  changes.sort((a, b) => a[0] - b[0]);
}

function elementsOf(change, pane) {
  return Array.from(pane.querySelectorAll(change.map(number => '[data-change~="' + number + '"]').join()));
}

// From where to where a change reaches, as scroll positions of the pane.
function extentOf(change, pane) {
  const zero = pane.getBoundingClientRect().top - pane.scrollTop;
  let top = Infinity, bottom = -Infinity;
  elementsOf(change, pane).forEach(function(el) {
    // What is not laid out: in a closed <details>, or a place between blocks.
    if (el.getClientRects().length === 0 && el.nextElementSibling) el = el.nextElementSibling;
    while (el !== pane && el.getClientRects().length === 0) el = el.parentElement;
    const box = el.getBoundingClientRect();
    top = Math.min(top, box.top - zero);
    bottom = Math.max(bottom, box.bottom - zero);
  });
  return top <= bottom ? { top: top, bottom: bottom } : { top: 0, bottom: 0 };
}

// Where in the window a change is put.
const changeLine = () => panes()[0].clientHeight / 4;

function showChange(index) {
  currentChange = index;
  document.querySelectorAll('.diff-current').forEach(el => el.classList.remove('diff-current'));
  const both = panes();
  both.forEach(function(pane) {
    elementsOf(changes[index], pane).forEach(function(el) {
      el.classList.add('diff-current');
      for (let d = el.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
    });
  });

  // At the same height on both sides if they can be scrolled that far, and
  // higher up if there is much of it.
  const height = both[0].clientHeight;
  const extents = both.map(pane => extentOf(changes[index], pane));
  const lowest = height - 16 - Math.max(...extents.map(e => e.bottom - e.top));  // to show all of it
  let line = Math.max(Math.min(changeLine(), lowest), 16);
  line = Math.min(line, ...extents.map(e => e.top));
  line = Math.max(line, ...both.map((pane, i) => extents[i].top - (pane.scrollHeight - pane.clientHeight)));
  line = Math.min(line, Math.max(lowest, height / 2));
  both.forEach(function(pane, i) {
    pane.scrollTop = extents[i].top - line;
    showSideways(elementsOf(changes[index], pane)[0], pane);
  });
  shownAt = both.map(pane => pane.scrollTop);
  showCount();
}

// Scrolls wide code or a wide table to where the change is.
function showSideways(el, pane) {
  if (!el) return;
  for (let box = el.parentElement; pane.contains(box); box = box.parentElement) {
    if (box.scrollWidth <= box.clientWidth) continue;
    const inner = el.getBoundingClientRect(), outer = box.getBoundingClientRect();
    if (inner.left < outer.left || Math.min(inner.right, inner.left + 80) > outer.right) {
      box.scrollLeft += inner.left - outer.left - box.clientWidth / 4;
    }
  }
}

// From the change shown last or, if the reader has scrolled since, from there.
function stepChange(delta) {
  const moved = panes().findLast((pane, i) => Math.abs(pane.scrollTop - shownAt[i]) > 2);
  let next = currentChange < 0 && delta < 0 ? -1 : currentChange + delta;
  if (moved) {
    const y = moved.scrollTop, end = moved.scrollHeight - moved.clientHeight;
    if (y <= 0) next = delta > 0 ? 0 : -1;
    else if (y >= end - 1) next = delta > 0 ? changes.length : changes.length - 1;
    else {
      const tops = changes.map(change => extentOf(change, moved).top - changeLine());
      next = delta > 0 ? tops.findIndex(top => top > y + 2) : tops.findLastIndex(top => top < y - 2);
    }
  }
  if (changes[next]) showChange(next);
}

function showCount() {
  const n = changes.length;
  document.querySelector('.compare-steps').hidden = n === 0;
  document.getElementById('change-count').textContent =
    currentChange < 0 ? n + (n === 1 ? ' change' : ' changes') : (currentChange + 1) + ' of ' + n;
}

function setUpSteps() {
  findChanges();
  showCount();
  document.getElementById('previous-change').addEventListener('click', () => stepChange(-1));
  document.getElementById('next-change').addEventListener('click', () => stepChange(1));
  document.addEventListener('keydown', function(e) {
    if (e.metaKey || e.ctrlKey || e.altKey || e.target.closest('input, textarea, select')) return;
    if (e.key !== 'n' && e.key !== 'p') return;
    e.preventDefault();  // a key that is not used beeps
    stepChange(e.key === 'n' ? 1 : -1);
  });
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
  setUpSteps();
  // The page itself does not scroll, so without this space and the arrow keys
  // would do nothing until a click in a pane. Not done before there is a key, as
  // it would take the keyboard from the find bar.
  document.addEventListener('keydown', function() {
    if (document.activeElement === document.body) document.getElementById('right-pane').focus({ preventScroll: true });
  }, true);
});

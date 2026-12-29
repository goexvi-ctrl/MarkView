/* MarkView compare.js - the page that shows two documents side by side.
 *
 * HTMLTemplate.buildComparison makes the page, and DiffAnnotator has marked the
 * differences in it with the classes diff-removed (left) and diff-added (right).
 * This typesets the documents as app.js does for a single one, runs the
 * scrollbars of the two panes, which show where the marks are, keeps the panes
 * together when one is scrolled, steps from change to change, and follows links
 * within a document.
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
  const observer = new ResizeObserver(function() { updateThumb(); placeMarkers(); layoutChanged(); });
  observer.observe(pane);
  observer.observe(pane.querySelector('.pane-content'));
}

// ---- Scrolling together ----
// What is not marked is the same text on both sides, in the same order. So the
// number of its characters before a point says which points belong together.
// Between two such points the panes go at the same rate as far as there is as
// much on both sides, and in proportion where there is not: while the reader
// goes through a paragraph that only one side has, the other side waits.

const panes = () => ['left-pane', 'right-pane'].map(id => document.getElementById(id));

let scrollsTogether = document.documentElement.dataset.scroll === 'together';
let meetings = null;         // [[y left, y right], ...], both ascending; null: not measured
let lastScrolled = null;     // 0 or 1, the pane the reader scrolled
let setHere = [NaN, NaN];    // where this script scrolled the panes to
let linked = null;           // {el, side, y}: what a link led to, until the reader is away from it

const BLOCKS = 'p, h1, h2, h3, h4, h5, h6, li, td, th, dt, dd, pre, blockquote, summary, figcaption, caption, div';
// No text of the document, or not the same for the same source.
const NO_TEXT = '.mermaid, .mermaid-fallback, .katex, .footnote-backref, svg, math, script, style, select, textarea, ' +
  'title, noscript, iframe, template';

// Where blocks, lines of code and what follows a change start, by the number of
// unchanged characters before, and the first element of each change.
function landmarksOf(pane) {
  const texts = new Map(), marks = new Map();
  let count = 0, block = null, isStart = true, isAfterChange = false;
  const walker = document.createTreeWalker(pane.querySelector('.pane-content'),
    NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, function(node) {
      if (node.nodeType === Node.TEXT_NODE) return NodeFilter.FILTER_ACCEPT;
      if (node.dataset?.change) {
        node.dataset.change.split(' ').forEach(function(n) { if (!marks.has(n)) marks.set(n, node); });
        isStart = isAfterChange = true;
      }
      count += Number(node.dataset?.sameText || 0);  // of a diagram
      return node.matches('.diff-removed, .diff-added, ' + NO_TEXT) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP;
    });
  while (walker.nextNode()) {
    const node = walker.currentNode, text = node.nodeValue;
    const itsBlock = node.parentElement.closest(BLOCKS);
    if (itsBlock !== block) isStart = true;
    block = itsBlock;
    for (let i = 0; i < text.length; i++) {
      const c = text.charCodeAt(i);
      if (c === 32 || (c >= 9 && c <= 13)) {
        if (c === 10 && block.tagName === 'PRE') isStart = true;
        continue;
      }
      if (isStart) texts.set(count, { node: node, at: i, isAfterChange: isAfterChange });
      isStart = isAfterChange = false;
      count++;
    }
  }
  return { texts: texts, marks: marks, count: count };
}

function measureMeetings() {
  const both = panes();
  const [left, right] = both.map(landmarksOf);
  const zero = both.map(pane => pane.getBoundingClientRect().top - pane.scrollTop);
  const range = document.createRange();
  function topOfText(point, side) {
    range.setStart(point.node, point.at);
    range.setEnd(point.node, point.at + 1);
    const box = range.getClientRects()[0];  // none in a closed <details>
    return box ? box.top - zero[side] : NaN;
  }

  // Those that both sides have. Of very many lines some will do.
  let shared = left.count === right.count ? Array.from(left.texts.keys()).filter(n => right.texts.has(n)) : [];
  const step = Math.ceil(shared.length / 4000);
  if (step > 1) {
    shared = shared.filter((n, i) => i % step === 0 || left.texts.get(n).isAfterChange || right.texts.get(n).isAfterChange);
  }
  const found = shared.map(n => [topOfText(left.texts.get(n), 0), topOfText(right.texts.get(n), 1)]);
  left.marks.forEach(function(el, number) {
    const other = right.marks.get(number);
    if (other) found.push([boxOf(el, both[0]).top - zero[0], boxOf(other, both[1]).top - zero[1]]);
  });

  // By the sum, as tops of one line differ by fractions of a pixel.
  const sorted = found.filter(m => m[0] >= 0 && m[1] >= 0).sort((a, b) => a[0] + a[1] - b[0] - b[1]);
  meetings = [[0, 0]];
  sorted.concat([both.map(pane => pane.scrollHeight)]).forEach(function(m) {
    const last = meetings[meetings.length - 1];
    meetings.push([Math.max(last[0], m[0]), Math.max(last[1], m[1])]);
  });
  if (linked) linked.y = topOfAnchor(linked.el, both[linked.side]);
}

// The place in the other pane that belongs to y in pane `from`.
function across(from, y) {
  const to = 1 - from;
  let low = 0, high = meetings.length - 1;  // the last one at or above y
  while (low < high) {
    const middle = Math.ceil((low + high) / 2);
    if (meetings[middle][from] <= y) low = middle; else high = middle - 1;
  }
  const a = meetings[low], b = meetings[low + 1] || a;
  let there = b[from] > a[from] ? a[to] + (y - a[from]) / (b[from] - a[from]) * (b[to] - a[to]) : a[to];

  // Where this pane has nothing of what the other one has, that would jump past
  // it. Let it pass by instead, while the reader scrolls on by up to half a window.
  // Right before what a link led to it has passed by when the reader gets there.
  const most = panes()[from].clientHeight / 2, end = meetings[meetings.length - 1][from];
  function missingAt(k) {
    const missing = meetings[k][to] - meetings[k - 1][to];
    return meetings[k][from] - meetings[k - 1][from] <= 2 && missing > 2 ? missing : 0;
  }
  const isBeforeLinked = k => linked?.side === from && Math.abs(meetings[k][from] - linked.y) <= 2;
  for (let k = low; k > 0 && y - meetings[k][from] < most; k--) {
    const missing = missingAt(k);
    if (!missing || isBeforeLinked(k)) continue;
    const distance = Math.min(missing, most, end - meetings[k][from]);
    there -= missing * Math.max(0, 1 - (y - meetings[k][from]) / distance);
  }
  for (let k = low + 1; k < meetings.length && meetings[k][from] - y < most; k++) {
    const missing = missingAt(k);
    if (!missing || !isBeforeLinked(k)) continue;
    const distance = Math.min(missing, most, meetings[k][from]);
    there += missing * Math.max(0, 1 - (meetings[k][from] - y) / distance);
  }
  return there;
}

// Scrolls the other pane to where pane `from` is.
function bringAlong(from) {
  if (!scrollsTogether) return;
  if (!meetings) measureMeetings();
  const pane = panes()[from], other = panes()[1 - from];
  const height = pane.clientHeight, end = pane.scrollHeight - height;
  if (end <= 0) return;
  const y = Math.min(Math.max(pane.scrollTop, 0), end);  // it can bounce beyond

  // The line in the window at which the panes agree: that of showChange, but the
  // top edge at the start and the bottom edge at the end, so that both sides
  // get there together.
  const line = end < height ? height * y / end : Math.max(Math.min(changeLine(), y), height - (end - y));
  // Half a window away it makes no difference any more.
  if (linked?.side === from && Math.abs(y + line - linked.y) > height / 2 + 2) linked = null;
  other.scrollTop = across(from, y + line) - line;
  setHere[1 - from] = other.scrollTop;
}

function scrollPanes(left, right) {
  panes().forEach(function(pane, i) {
    pane.scrollTop = [left, right][i];
    setHere[i] = pane.scrollTop;
  });
  lastScrolled = null;
}

function layoutChanged() {
  meetings = null;
  if (lastScrolled !== null) bringAlong(lastScrolled);
}

function setScrollsTogether(on) {
  scrollsTogether = on;
  document.getElementById('scroll-mode').textContent = (on ? 'sides scroll together' : 'sides scroll separately') + ' (s)';
  if (lastScrolled !== null) bringAlong(lastScrolled);
}

function setUpScrolling() {
  panes().forEach(function(pane, i) {
    pane.addEventListener('scroll', function() {
      if (Math.abs(pane.scrollTop - setHere[i]) <= 1) return;  // not the reader
      setHere[i] = NaN;
      lastScrolled = i;
      bringAlong(i);
    });
  });
  setScrollsTogether(scrollsTogether);
}

// ---- Previous and next change ----
// Marks have the number of their change in data-change, a diagram those of all
// changes in it. Every change has an element on both sides: where one side has
// nothing marked, it has an empty .diff-place.

let changes = [];       // of each, its numbers
let currentChange = -1;
let shownAt = [0, 0];   // where the panes were scrolled to for it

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

function boxOf(el, pane) {
  // What is not laid out: in a closed <details>, or a place between blocks.
  if (el.getClientRects().length === 0 && el.nextElementSibling) el = el.nextElementSibling;
  while (el !== pane && el.getClientRects().length === 0) el = el.parentElement;
  return el.getBoundingClientRect();
}

// From where to where a change reaches, as scroll positions of the pane.
function extentOf(change, pane) {
  const zero = pane.getBoundingClientRect().top - pane.scrollTop;
  let top = Infinity, bottom = -Infinity;
  elementsOf(change, pane).forEach(function(el) {
    const box = boxOf(el, pane);
    top = Math.min(top, box.top - zero);
    bottom = Math.max(bottom, box.bottom - zero);
  });
  return top <= bottom ? { top: top, bottom: bottom } : { top: 0, bottom: 0 };
}

// Where in the window a change is put.
const changeLine = () => panes()[0].clientHeight / 4;

function showChange(index) {
  currentChange = index;
  linked = null;
  document.querySelectorAll('.diff-current').forEach(el => el.classList.remove('diff-current'));
  const both = panes();
  both.forEach(function(pane) {
    elementsOf(changes[index], pane).forEach(function(el) {
      el.classList.add('diff-current');
      openAround(el);
    });
  });

  // At the same height on both sides if they can be scrolled that far.
  const height = both[0].clientHeight;
  const extents = both.map(pane => extentOf(changes[index], pane));
  const lowest = height - 16 - Math.max(...extents.map(e => e.bottom - e.top));  // to show all of it
  let line = Math.min(changeLine(), ...extents.map(e => e.top));
  line = Math.max(line, ...both.map((pane, i) => extents[i].top - (pane.scrollHeight - pane.clientHeight)));
  line = Math.min(line, Math.max(lowest, height / 2));
  scrollPanes(extents[0].top - line, extents[1].top - line);
  both.forEach(pane => showSideways(elementsOf(changes[index], pane)[0], pane));
  shownAt = both.map(pane => pane.scrollTop);
  showCount();
}

function openAround(el) {
  for (let d = el.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
}

// Scrolls wide code or a wide table to where the element is.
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

// ---- Links within a document ----
// Both documents can have the same headings and footnotes, so a link leads to
// the one in its own pane. Headings get no id here: "Right pane" would get that
// of the pane.

let anchors = [];      // for each pane, slug -> element
let clickedPane = 1;

// To be called before the documents are in the page.
function findAnchors(content) {
  const found = new Map(), slug = makeSlugger();
  function add(name, el) { if (name && !found.has(name)) found.set(name, el); }
  content.querySelectorAll('[id], h1, h2, h3, h4, h5, h6').forEach(function(el) {
    add(/^H[1-6]$/.test(el.tagName) ? slug(el.textContent.trim()) : el.id, el);
    if (document.getElementById(el.id)) el.removeAttribute('id');  // the page's own
  });
  content.querySelectorAll('a[name]').forEach(el => add(el.name, el));
  return found;
}

// Also called from Swift, for a link that names the file it is in: doc.md#slug.
function scrollToAnchor(slug) {
  for (const side of [clickedPane, 1 - clickedPane]) {
    const el = findDecoded(slug, s => anchors[side].get('user-content-' + s) || anchors[side].get(s));
    if (el) return showAnchor(el, side);
  }
}

// Puts it where a step puts a change, so that both panes show the same there.
function showAnchor(el, side) {
  const pane = panes()[side];
  openAround(el);
  meetings = null;
  linked = { el: el, side: side };
  // Rounded up: a little above it, the other pane is not there yet.
  pane.scrollTop = Math.ceil(topOfAnchor(el, pane) - changeLine());
  setHere[side] = pane.scrollTop;
  lastScrolled = side;
  bringAlong(side);
  showSideways(el, pane);
}

// Of its text, as that is what the panes agree by, unless an image comes first.
function topOfAnchor(el, pane) {
  const zero = pane.getBoundingClientRect().top - pane.scrollTop, top = boxOf(el, pane).top;
  const walker = document.createTreeWalker(pane, NodeFilter.SHOW_TEXT);
  walker.currentNode = el;
  while (walker.nextNode()) {
    const at = walker.currentNode.nodeValue.search(/\S/);
    if (at < 0) continue;
    const range = document.createRange();
    range.setStart(walker.currentNode, at);
    range.setEnd(walker.currentNode, at + 1);
    const box = range.getClientRects()[0];
    if (box && Math.abs(box.top - top) < 20) return box.top - zero;
    break;
  }
  return top - zero;
}

function setUpLinks() {
  document.addEventListener('click', function(e) {
    const side = panes().findIndex(pane => pane.contains(e.target));
    if (side < 0) return;
    clickedPane = side;
    const href = e.target.closest('a')?.getAttribute('href');
    if (!href) return;
    e.preventDefault();
    if (href.startsWith('#')) scrollToAnchor(href.slice(1));
    else sendBridge('openLink', { href: href });  // WebKit itself follows none out of the left folder
  }, true);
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
  const documents = Array.from(document.querySelectorAll('.pane-content > template'));
  anchors = documents.map(t => findAnchors(t.content));
  documents.forEach(t => t.replaceWith(t.content));

  try { runMermaid(); } catch (e) { console.error(e); }
  try {
    document.querySelectorAll('pre code[class*="language-"]').forEach(highlightKeepingMarks);
  } catch (e) { console.error(e); }
  try { runKaTeX(); } catch (e) { console.error(e); }
  setUpPane('left', '.diff-removed');
  setUpPane('right', '.diff-added');
  setUpScrolling();
  setUpSteps();
  setUpLinks();
  // The page itself does not scroll, so without this space and the arrow keys
  // would do nothing until a click in a pane. Not done before there is a key, as
  // it would take the keyboard from the find bar.
  document.addEventListener('keydown', function() {
    if (document.activeElement === document.body) document.getElementById('right-pane').focus({ preventScroll: true });
  }, true);
});

<img src="icon.png" alt="MarkView" width="120" align="right">

# MarkView

MarkView is a Markdown reader for macOS. You point it at a `.md` file and it
shows you the rendered document — close to how it would look on GitHub — in an
ordinary native window. It doesn't edit, it doesn't sync, and it never asks you
to sign in. It just reads. Oh, and it diffs, too.

The reason it exists is that most Markdown never reaches GitHub. Notes, design
docs, the READMEs and scratch files that command-line tools (Claude among them)
scatter across your disk — opening those in a browser tab or firing up a full
editor is more fuss than a text file is worth. MarkView is the in-between: a
window that renders the file and gets out of the way.

## Opening a file

Double-click a `.md` in Finder, drop it on the app icon, or use **File ▸ Open**
(`⌘O`). Recently opened files live under **File ▸ Open Recent**.

Each document gets its own window. Open the same file again and MarkView brings
the existing window forward instead of making a second copy — so the path you're
reading and the window you're looking at stay one and the same.

## Live reload

Leave a document open while something else writes to it and the rendered view
updates on its own. Your scroll position is kept, so watching a file change —
a build log, a doc you're editing in another app, output a tool is still
producing — doesn't bounce you back to the top every time.

## Comparing versions

This is the part MarkView leans on. **View ▸ Compare with File…** (`⇧⌘D`) puts
the current document next to another one and marks what changed between the two
— a paragraph added here, a line dropped there. Both sides stay formatted, with
their tables, code, formulas and pictures, and the changed words are colored in
place; marks beside the scrollbars show where to look. **View ▸ Next Change**
(`⌃⌘↓`, or just `n`) and **Previous Change** (`⌃⌘↑` or `p`) go from one to the
next and bring both sides to the same spot. When you scroll one side the other
comes along, so the same text stays at the same height; press `s` to scroll them
separately, and again to bring them back together. Good for an earlier draft
against a later one, or two copies of the same generated file that should be
almost-but-not-quite identical. Both sides keep live-reloading, so if either
file changes on disk the diff redraws itself. MarkView also remembers the
comparisons you had open and offers to bring them back next time.

For a `.md` file that lives in a git repository, it goes further. A revision
menu appears in the title bar listing the working copy and every commit that
touched the file — short hash and subject line. Pick one and the window shows
the file as it stood at that commit; the arrow keys walk backward and forward
through its history. Switch into comparison and you get two of those menus,
labelled **L** and **R**, so you can diff any version against any other: last
week's commit against today's working copy, or two old revisions against each
other — all without leaving the reader or dropping to the command line.

## Links that behave

Links do what a documentation reader should:

- A heading link (`#some-heading`) scrolls you there, and opens a collapsed
  section if the heading is in one. In a comparison it goes to the heading on the
  side you clicked, and the other side follows.
- A link to another local Markdown file opens that file in its own MarkView
  window.
- Anything else — a web URL, a PDF, an image — is handed to whatever app
  normally opens it. Scripts and programs are shown in Finder instead, so one
  click cannot run them.
- In a document that `ropend` received from another computer, links to files on
  this one are not opened.

Images work too, including ones referenced by a relative path next to the
document. Remote images load over the network; local ones are read straight off
disk. In a document from `ropend`, remote images wait until you click **Load
Images**, because fetching them could tell the sender that you opened it.

## What it renders

GitHub Flavored Markdown, including tables, task lists, strikethrough,
autolinks, footnotes, and emoji. On top of that:

- **Code blocks** are syntax-highlighted, and each one has a button to copy its
  contents and a toggle between wrapping to the window and scrolling sideways.
- **Math** written in LaTeX renders inline (`$x + 1$`) and as display blocks
  (`$$`). Prices and shell variables such as `$5` and `$HOME` are left alone.
  Nothing in Markdown says for certain which is which, so when a document has
  something that looks like a formula, an **ƒ(x)** button at the right of the
  title bar (**View ▸ Typeset Formulas**, `⇧⌘M`) switches math off and on for
  that document, and MarkView remembers it. To write a single dollar sign that
  might be mistaken for math, use `\$`.
- **Mermaid** fenced blocks turn into diagrams.

The whole thing follows your system appearance, so it's light in the day and
dark at night without you touching anything.

## Outline

**View ▸ Show Outline** (`⌃⌘S`), or the button at the left of the title bar,
opens a sidebar with the document's headings. Click one to go there. The heading
you are at stays marked as you scroll, and long parts can be folded away. New
windows open with or without the outline, as you last left it.

## Print and PDF

**File ▸ Print…** (`⌘P`) prints what the window shows, and **File ▸ Export as
PDF…** saves it as pages. Both use the light colors, wrap long lines of code, and
ignore the window's zoom. Links to the web and within the document work in the
PDF; links to files on your Mac are left out, as they would only reveal where
the document is.

## Finding text

`⌘F` opens a find bar. `⌘G` and `⇧⌘G` step forward and backward through the
matches.

## Sizing the text

There are two independent ways to make things bigger:

- **Font size** (`⌘=` / `⌘-` / `⌘0`) scales the text the way you'd bump up a
  document's base size.
- **Zoom** (`⇧⌘=` / `⇧⌘-` / `⇧⌘0`) scales the entire page, images and all.

Both are live, and your choice sticks with the window.

## Settings

**MarkView ▸ Settings** (`⌘,`) lets you pick the body font, the code font, the
default text size, the theme, and more. Open windows follow at once.

Not sure what syntax MarkView understands? **Help ▸ Markdown Cheat Sheet**
(`⌘/`) opens a reference document — itself rendered in MarkView.

## Keyboard shortcuts

Press `?` in any document to see all of them in a small window that floats over
it, so you can try a key while you read. `?` or `Esc` closes it. It is also
under **Help ▸ Keyboard Shortcuts**.

| Action | Shortcut |
| --- | --- |
| Open | `⌘O` |
| Reload | `⌘R` |
| Print | `⌘P` |
| Show / hide outline | `⌃⌘S` |
| Find | `⌘F` |
| Find next / previous | `⌘G` / `⇧⌘G` |
| Font size up / down / reset | `⌘=` / `⌘-` / `⌘0` |
| Zoom in / out / reset | `⇧⌘=` / `⇧⌘-` / `⇧⌘0` |
| Typeset formulas on / off | `⇧⌘M` |
| Compare with file | `⇧⌘D` |
| Next / previous change | `⌃⌘↓` / `⌃⌘↑` or `n` / `p` |
| Scroll both sides of a comparison together or not | `s` |
| Older / newer version in git | `←` / `→` or `,` / `.` |
| The same in a new window | `⇧←` / `⇧→` or `<` / `>` |
| List of all shortcuts | `?` or `⌥⌘/` |
| Markdown cheat sheet | `⌘/` |
| Settings | `⌘,` |

## MarkView on iPad and iPhone

The same project builds a companion app for iPad and iPhone, **MarkViewPad**
(target `MarkViewPad` in `MarkView.xcodeproj`). It shares the entire rendering
pipeline with the Mac app — cmark-gfm, the GitHub-like theme, KaTeX math,
Mermaid diagrams, syntax highlighting, and the HTML sanitizer — wrapped in a
single-window tabbed viewer.

- All open documents live in **tabs of a single window**, so it's easy to see
  what you have open. Open files with the folder button, from the Files app
  (documents open in place; MarkView also appears in other apps' share sheets
  and "Open in" menus for Markdown files), or via internal links between
  documents. Reopening a file you already have open selects its tab.
- **Share a link** from Safari (or any app) to MarkView to read what it leads
  to: the text is downloaded and shown as a tab, and the copy is deleted when
  the tab closes. A file's page on GitHub gives the file itself. Markdown is
  rendered; other text, such as HTML, shows as it is. The download does not
  use Safari's logins, and relative images are not fetched.
- The **ƒ(x)** button, there when a document has formulas, shows them as
  typed instead (remembered per document).
- The list button shows the document's **outline**; tap a heading to go there.
  The printer button (or `⌘P`) prints, and its sheet can share a PDF.
- Pinch to zoom, or use the toolbar to change the font size (remembered
  per document), search the page (or press `⌘F` on a keyboard), and adjust
  settings. Web links open in
  Safari. Each tab remembers its scroll position.
- On an iPhone, and in a narrow iPad window, the outline and search have buttons
  and the rest is in the **…** menu.
- Other apps can hand content over programmatically with the `markview://`
  URL scheme (this launches MarkView if needed and shows the content as a
  tab):

      markview://view?text=<percent-encoded markdown>[&name=Title.md]
      markview://view?b64=<base64 markdown>[&name=Title.md]
      markview://view?file=<absolute path or file:// URL>[&deleteonclose=1]

  Sending inline content with the same `name` again updates that tab, so a
  producing app can refresh what's shown. `file=` works for paths MarkView
  can read (iOS sandboxing applies); for arbitrary files use the share
  sheet instead. With `deleteonclose=1` the handoff file is treated as
  temporary and deleted when the user closes its tab.

  Integrating from your own app? See **DeveloperGuide.md** for the full
  reference (all routes, parameters, sandbox rules, testing recipes).
- Viewer only, like the Mac app — and intentionally without the Mac app's
  git history and comparison features.

Build it with:

    xcodebuild -scheme MarkViewPad -destination 'generic/platform=iOS Simulator' build

## License

MarkView is distributed under the 3-clause BSD license; see [`LICENSE`](LICENSE).

It bundles cmark-gfm, highlight.js, KaTeX and Mermaid. Their licenses, and those
of the packages compiled into Mermaid, are in
[`THIRD_PARTY_LICENSES`](THIRD_PARTY_LICENSES). Both files are in the apps; the
iPad and iPhone app shows them under **Settings ▸ Licenses**.

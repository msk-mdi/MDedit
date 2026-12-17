# Changelog

Versions follow the milestones in [ROADMAP.md](ROADMAP.md). The release
workflow publishes the section for a version as its release notes.

## [Unreleased]

## [2.4.0] - 2026-12-17

### Added
- View modes: Default (rendered, with the markdown shown on the line
  being edited), Write (every marker visible; images, tables and math
  left as source) and Read (fully rendered everywhere). Pick one from
  the View menu or the status bar, or press ⌥⌘1, ⌥⌘2 or ⌥⌘3, or ⌘/ to cycle through them.
  Settings chooses the mode new tabs start in.
- Read mode can be locked read-only from the status bar or the View menu.

### Fixed
- Inline code in a table whose cells wrap gets a background as wide as
  its text: it ran to the edge of the cell, or into the next one.
- Formulas double-escaped by other tools or chatbots, such as
  `$100\\,\\%$`, display as meant instead of broken lines with the
  `%` missing, in the editor and in exports.
- PDF export fits wide tables to the page, keeps a table row on one page
  where it fits, does not leave a header row alone at the bottom of a
  page, and no longer prints the file name at the top of each page.

## [2.3.0] - 2026-12-08

### Added
- Proofread: right-click a selection and choose Proofread to have Apple's
  on-device model correct its spelling, grammar and punctuation. A popover
  shows the corrections, struck out and highlighted, before Replace applies
  them as one step to undo; the markdown is kept as it is. Needs Apple
  Intelligence turned on.
- Proofread takes a selection of any length: it goes to the model a
  paragraph or so at a time, with progress shown, leaving code blocks,
  math and front matter alone. A part the model cannot do is kept as it
  was, and the popover says so.

## [2.2.0] - 2026-11-26

### Added
- Other text formats open too, each as code in its own language: JSON,
  YAML, TOML, XML, property lists, configuration profiles
  (`.mobileconfig`), shell scripts, source code. The whole file is
  monospaced and coloured, with no markdown read into it and no spell
  checking; markdown and plain text open as before. Binary files, such
  as a signed profile or a binary property list, are refused rather than
  opened as garbled text.

### Fixed
- In a table whose cells wrap, the caret sits where it is put: at the
  end of a word it was drawn inside the word's last letter, and before
  some letters at the start of the cell or the end of the row above.
- Clicking in such a table puts the caret where the click was: after a
  word rather than a letter early or at the start of the cell's next
  line, before the closing `|` of the row rather than after it, and in
  the header rather than the row below when clicking its second line.
- A `\` ending a line inside a paragraph, which is how a line break
  pasted from a web page or a chat is written, is hidden like other
  markup instead of showing at the end of the line, as after a bold
  title; it shows while the caret is on its line.

## [2.1.2] - 2026-11-12

### Changed
- An image is fetched once its address is typed, when the caret leaves
  the line, not at every keystroke of it. One that could not be loaded is
  tried again (a web image after half a minute, a file once it changes),
  and an image edited on disk shows as it now is.
- The history of earlier versions is kept to its size while the app runs,
  not only when it next starts.
- Undoing an edit made at carets far apart is as quick as making it
  (seven seconds to under one, at the top and bottom of 20,000 lines).
- A build, an install or a checkout in the open folder, which reports
  thousands of changes at a time, no longer holds up typing.
- Moving the caret onto a very long line, such as an image written into
  the page, and typing in one, no longer take a long moment.

### Fixed
- Exporting, printing, copying as HTML or previewing in Quick Look a
  document where a table directly follows a link definition no longer
  hangs.
- A document with many `[TOC]` lines no longer exports a page that grows
  with the square of its length: the first becomes the contents, and
  later ones stay as written.
- A file changed by another app while it was being opened (a sync, a
  pull, most likely as a session is restored) is no longer saved over
  unasked: the tab shows the file as it now is.
- Formulas and diagrams are typeset again after the process drawing them
  dies, and one that never finishes gives way to the next instead of
  stopping them all until the app is restarted.
- A web image larger than the limit, or one that never ends, is given up
  on as it arrives rather than once it has all been written to disk.
- Unsaved text recovered after a crash shows in each window as soon as
  that window's files are read, instead of waiting for every window: one
  file on a stalled volume kept all of it from showing.
- When unsaved changes cannot be backed up for recovery (a full disk),
  MdEdit says so and keeps trying, instead of going on with no copy.
- Return at the end of a code block no longer hides its closing line,
  with the card stopping short of it, until the next keystroke.

## [2.1.0] - 2026-11-04

### Added
- Emphasis closes itself as you type: `*` gives `*|*`, `**` gives
  `**|**`, `~~` and `==` close too, and typing the closer steps over it.
  A space right after the opener takes the closer away, so lists, rules
  and `2 * 3` type as before; nothing pairs inside a word or inline code.
- Code blocks type like a code editor: brackets and quotes close
  themselves, Return after `{`, `(` or `[` (or `:` in Python) indents a
  level and splits a pair onto its own lines, `}` on an empty line
  outdents, Tab and Shift-Tab indent and outdent selected lines, and
  Backspace in indentation removes a level.
- The `/` menu has inline styles: Bold, Italic, Bold Italic,
  Strikethrough, Highlight, Inline Code, Inline Math, Subscript and
  Superscript type an empty pair with the caret inside.
- Coloured text and highlights: Format ▸ Text Color and Highlight Color,
  or `/red`, `/blue highlight` and the like, in eight colours. They are
  written as HTML (`<span style="color: …">`, `<mark style="background:
  …">`), so exports keep them; the editor hides the tags and shows the
  colour, and reads any CSS colour written by hand.

### Changed
- Saving, Export as HTML and Copy as Rich Text work in the background, so
  a slow disk or a long document no longer holds the app still.
- Typing stays quick in long quotes and tables (35 ms to 20 ms a keystroke
  in a 300-row table), and in documents with many nested brackets (a
  hundred nests: 1.4 s to 0.1 s), long pastes, numbered headings and
  front matter.
- The file list keeps up with notes created, removed or renamed without
  walking the folder again, and Find in Folder reads files side by side.

### Fixed
- A word too long for its table column, such as a long path or a line of
  JSON, breaks inside its cell instead of showing the whole table as
  source.
- The text after a wrapping table no longer draws over its last row as
  the caret moves.
- Typing below hidden link definitions no longer shifts the lines after
  them.

## [2.0.1] - 2026-11-01

### Fixed
- In a document opening with front matter, the caret no longer sits half
  a line above the text it marks, and the text, its code backgrounds and
  the caret no longer drift apart as the front matter's `---` shows and
  hides.
- Moving the caret past a line that starts with inline code no longer
  pushes that line down and leaves its code backgrounds behind.
- When showing a line's markdown moves the text, the caret moves with it
  instead of staying between lines.

## [2.0.0] - 2026-10-30

### Security
- The app runs with the hardened runtime, though ad-hoc signed.
- Each release's disk images carry a build provenance attestation:
  `gh attestation verify MdEdit-<version>.dmg --repo msk-mdi/MDedit`.

## [1.3.6] - 2026-10-30

### Fixed
- Resizing the window no longer leaves the caret where the text was before
  the column moved.

## [1.3.5] - 2026-10-28

### Fixed
- With scroll bars that take room, as with a mouse attached, zooming a
  large document past the window no longer wraps it again.
- 1.3.4 was not published; its changes are in this release.

## [1.3.4] - 2026-10-28

### Changed
- Zoom magnifies the whole page, margins included, rather than enlarging
  the font, and changing it no longer restyles the document. A pinch
  follows the fingers smoothly instead of stepping between sizes; the text
  wraps to the new width once they lift, keeping the line under them in
  place.
- A document over a million characters keeps its line width at any zoom,
  so zooming it is instant; zoomed in past the window, it scrolls sideways.
- Opening a large document is about three times faster: a 4.5 MB file
  with tables is styled in 2 s instead of 5.7, and switching between light
  and dark restyles it in 2 s instead of 6.
- Unsaved edits recovered at launch restyle only the lines they change.

## [1.3.3] - 2026-10-28

### Added
- Code pasted on a line of its own with a four-space indent, as copied from
  a terminal or a chat, becomes a fenced block. An indented code block has
  the language menu too; choosing a language fences it.

### Changed
- A large document takes less memory: a 4.5 MB file's text takes 88 MB
  rather than 151, and laying it out is a little quicker.

### Fixed
- MdEdit runs on Intel Macs. Each release has an Intel disk image,
  `MdEdit-<version>-intel.dmg`, beside the Apple silicon one.
- MdEdit builds with Xcode 26.3.
- Two fenced blocks one blank line apart showed as a single code card.
- Showing or hiding a fence could leave a code card's old edge drawn, or its
  new one missing, until something else redrew it.
- A code card opening the document lost the top of its padding and its
  rounded corners.

## [1.3.2] - 2026-10-23

### Changed
- Typing in a large document is about five times faster: a keystroke in a
  4.5 MB file takes 2 ms instead of 11. Typing a code block's language, a
  link definition's destination, or at carets far apart no longer restyles
  the rest of the document.
- Fold All Sections is quick in documents with many headings.
- Switching between light and dark, or changing a setting, restyles only the
  tab on screen; the others catch up when shown. The line height and spacing
  sliders restyle once they stop moving, not at every step of a drag.
- The word count is worked out in the background.
- Find in Folder and Quick Open list the folder once, and list it again only
  when files change where they look: not for changes in `.git`,
  `node_modules` or build folders.
- Typeset formulas and diagrams are let go once they take too much memory,
  not only past a thousand of them.

### Fixed
- A crash when deleting or typing over a very large selection just after
  making it.
- macOS could quit MdEdit while it was hidden without asking about unsaved
  changes.
- Saving keeps a file's Finder tags, other extended attributes, creation date
  and permissions.
- Closing the last window while Preferences was open, then opening a
  document, brought the closed window back with its tabs.
- Files over 32 MB, and named pipes, are refused instead of hanging MdEdit;
  Find in Folder skips pipes too, and shows only part of a very long
  matching line.
- A line of thousands of `>`, thousands of nested images, or a table row of
  thousands of `|` no longer stall MdEdit or run it out of memory.

## [1.3.1] - 2026-10-23

### Changed
- Showing or hiding the sidebar slides the text along with it, on the
  sidebar's own curve, instead of jumping it to its new place.

## [1.3.0] - 2026-10-23

### Added
- Pinch the trackpad to zoom in and out, through the same sizes as ⌘+ and
  ⌘-; a two-finger double tap goes back to Actual Size.
- Tables too wide for the text column stay a grid: their cells wrap onto
  several lines, columns sharing the room by how much text each holds. ↑ and
  ↓ move from line to line in a cell and on to the rows around it. Only a
  table whose words cannot fit even then still shows as source.

### Changed
- Pasting from Notion, Coda, Google Docs and other web editors keeps more of
  the formatting: Notion's one-list-per-item bullets paste as one list, to-dos
  keep their boxes however the page draws them, lists Google Docs nests
  straight inside lists stay nested, side-by-side runs of the same style
  become one, headings marked up by role are headings, code broken with
  `<br>` keeps its lines and language, and paragraphs in table cells stay in
  their row.

### Fixed
- Pasted empty lines no longer leave a stray `\`, and pasted text that starts
  with `#`, `-`, `1.` or `>`, or holds `<tag>`, `~~` or `==`, pastes as
  written instead of turning into markup.

## [1.2.4] - 2026-10-22

### Changed
- KaTeX 0.19.0 and Mermaid 11.17.2, which fix the cross-site scripting
  advisories published for the versions before (CVE-2025-23207,
  CVE-2025-54880, CVE-2025-54881).
- The hidden page that typesets math and diagrams, and Finder's Quick Look
  preview, carry a Content Security Policy: nothing a document brings along
  can reach the network or run there.

### Fixed
- Closing a tab no longer waits for a recovery snapshot still being written.
- Check for Updates… asked GitHub once per click; clicks while it is still
  answering now join the same check.
- A formula or diagram too large to draw (past 8192 points) says so instead
  of being drawn into an enormous image.
- Find in Folder skips files larger than 8 MB rather than reading them whole.
- Pasted HTML is parsed without ever loading external entities.

## [1.2.3] - 2026-10-20

### Fixed
- Typing on a line that holds an emoji or CJK text no longer sometimes
  throws the caret forward, past text it should stay before: typing
  `- [ ]` could end up as `- [ ]]`.

## [1.2.2] - 2026-10-19

### Added
- A sidebar button beside the window's traffic lights, and View ▸ Show
  Sidebar (⌃⌘S), show or hide the sidebar on the pane it last showed.

### Changed
- Clicking a folder's name in Files opens or closes it with the same
  animation as its disclosure triangle.

## [1.2.1] - 2026-10-18

### Fixed
- Work is harder to lose. Unsaved text is snapshotted for recovery at least
  every ten seconds while you type, not only once you pause. Saving over a
  file another app changed since it was read now asks first, and a file that
  can no longer be read says so instead of passing off the old text as its
  own. Revert to Saved leaves the tab saved.
- A file renamed or moved in Finder takes its tab along, instead of showing
  as missing and being saved again under its old name.
- Typing stays fast in long documents: in tables, huge code blocks and long
  hard-wrapped paragraphs, a keystroke no longer does work in proportion to
  their size, and moving the caret far up or down no longer restyles every
  line in between. Images and formulas arriving restyle only their own lines.
- Find in Folder lists the folder once rather than on every pause in typing,
  stops searches it no longer needs, and never shows stale results.
- Emoji and CJK text no longer turn invisible while typing next to them.
- Tab and Shift-Tab over several list items keep all of them selected.
- Composing with an input method keeps its highlight, and extra carets
  survive it.
- The editor agrees with export on tab-indented fences and quotes, front
  matter (only when it reads as YAML), table rows without pipes and `<?>`.
  Quick Look hides front matter in files with Windows line endings, and Lua
  block comments are highlighted.
- Selecting a whole line no longer reveals the markdown of the next one.
- Launch no longer waits on a server or disk that is no longer connected,
  and Word and RTF export no longer fetch remote images while the app waits.

## [1.2.0] - 2026-10-17

### Changed
- A quieter, warmer look. The Default theme uses ink-coloured text on a paper
  canvas, red inline code, a dark quote bar and soft yellow highlights, in
  light and dark.
- The sidebar sits on its own tinted surface behind a hairline, with a
  capsule switcher for Files, Outline and Search and rounded hover and
  selection rows. Showing or hiding it slides instead of jumping.
- The slash menu fades in and shows each block on an icon tile, with a soft
  highlight for the chosen one. Tabs light up under the pointer.
- Code blocks are a single rounded card around their code.
- Moving onto a line no longer snaps it: words glide aside as its markdown
  appears, new markers fade in, and the lines below glide if it rewraps. A
  quote's `>` appears in the margin beside its bar. Reduce Motion turns the
  movement off.

### Fixed
- Lines below a heading no longer drop a few points when the caret reaches
  it.

## [1.1.4] - 2026-10-16

### Changed
- Tables in the editor are drawn as a grid, as in the preview: cells in the
  body font with lines between them and a shaded header, aligned as the
  delimiter row says. The source is unchanged and editable in place; tables
  too wide for the column, or longer than 300 rows, show as aligned source.

## [1.1.2] - 2026-10-16

### Added
- Slash commands: typing `/` at the start of a line or after a space opens a
  menu of blocks to make — headings, lists, quotes, code, Mermaid and math
  blocks, tables, dividers, links, images, footnotes and a table of contents.
  Typing narrows it, ↑↓ and Return choose, Escape leaves the `/` as typed, and
  one undo brings the typed command back.

### Fixed
- Four crashes: undo after a reload from disk, pasting an enormous list
  start number, a Pandoc that exits early, and an attribute lookup on an
  empty document.
- Edits are safer. Recovered text no longer overwrites a file changed since
  (by a sync or a pull); a file that is not valid UTF-8 is no longer saved
  over with lossy stand-ins; saving through a symlink or a hard link writes
  the file itself; a slow checkout no longer leaves a file unwatched; text
  typed while a file reloads is kept; text a legacy encoding cannot hold can
  be saved as UTF-8.
- Files are read and folders listed in the background, so a file still in
  iCloud or on a slow volume no longer freezes the app.
- The editor agrees with export on classic Mac line endings, mismatched
  table rows, multi-line setext headings and reference definitions.
- Faster parsing of long runs of table rows, `$` and backticks; math and
  Mermaid blocks no longer queue a render per keystroke.
- Version history is pruned at launch (90 days, 200 MB); the workspace
  folder's bookmark can no longer be evicted.
- Smaller fixes: dead keys and IME input are no longer paired, closing a
  background tab keeps the front tab, Select All Occurrences stops at
  10,000, and the update check handles being offline or rate-limited.

## [1.0.2] - 2026-10-14

### Fixed
- The caret on an empty document is the same height as on a line of text.
  It was sized from the typing attributes, which carried no line height.

## [1.0.1] - 2026-10-13

### Fixed
- The disk image installs with Homebrew on macOS 27. The 1.0.0 image had a
  flaw that macOS 27's `hdiutil` rejects as corrupt; the app inside is
  unchanged.

## [1.0.0] - 2026-10-13

The App Sandbox, and a round of security fixes.

### Breaking
- MdEdit now runs in the App Sandbox, which keeps its data in
  `~/Library/Containers/com.mdedit.MdEdit`. Settings, custom themes, version
  history and the last session from 0.9 are not carried over. To keep your
  themes, copy them from `~/Library/Application Support/MdEdit/Themes` to
  `~/Library/Containers/com.mdedit.MdEdit/Data/Library/Application Support/MdEdit/Themes`.
- `mdedit --render` can no longer `--embed-images`: the sandboxed app cannot
  read the images.

### Security
- Release builds run in the App Sandbox. The `mdedit` command is now a small
  script, `MdEdit.app/Contents/Helpers/mdedit`, that opens the files it is
  given and passes them to the sandboxed app, so markdown from the command
  line is rendered inside the sandbox too. `mdedit file.md` opens the file in
  the app. `--embed-images` needs an unsandboxed build.
- ⌘-clicking a link no longer runs programs or scripts: apps, `.command`,
  shell scripts and other executables are shown in Finder instead. Links with
  schemes other than `http`, `https` and `mailto` ask before opening.
- KaTeX and Mermaid are checked against pinned SHA-256 hashes when bundled,
  and exported pages load them from the CDN with Subresource Integrity.
- Exported HTML drops `javascript:`, `vbscript:` and non-image `data:` URLs.
- Web images over 50 MB are not loaded; the math and diagram web view cannot
  navigate away from its page; the update checker only opens GitHub pages.

## [0.9.3] - 2026-10-12

Tab shortcuts and animations.

### Added
- ⌘1…⌘8 go to a tab by position and ⌘9 to the last (View ▸ Go to Tab);
  ⌃Tab and ⌃⇧Tab cycle tabs; File ▸ Reopen Closed Tab (⇧⌘T) brings back
  closed files.
- Tabs animate: a new tab opens out as its neighbours make room, a closed one
  folds away, reordered tabs slide into place, and switching fades the page in
  as the thumb slides. Reduce Motion turns it all off.

## [0.9.2] - 2026-10-11

Performance, from an audit of the whole app.

### Changed
- Large documents are fast to open and work in. At 4.5 MB: opening takes 1.6 s
  (over a minute before), a theme, appearance or settings change 1.6 s (42 s),
  select all 0.6 s (32 s), the first scroll to the middle 2.0 s (4.4 s), and a
  keystroke 2.0 ms (2.9 ms).
- A loaded image or rendered formula restyles only its own lines, not the whole
  document; so does resizing the window.
- Images are decoded in the background at the size the column needs and dropped
  when no open document shows them: a 12 MP photo redraws in 3.5 ms (20 ms).
- Malformed markdown no longer stalls export or Quick Look: 68 KB of unclosed
  `<!--` rendered in 17.7 s, now 9 ms; long runs of emphasis, brackets and `$`
  are linear too.
- The Files sidebar follows changes folder by folder, ignores `.git`,
  `node_modules` and build output, and waits while hidden: a checkout or an
  install no longer makes the app stutter.
- Quick Look previews the first 1 MB of a larger file, and says so.
- Crash recovery rewrites only documents changed since their last snapshot;
  focus mode redraws only the lines entering and leaving focus; export reads
  KaTeX and Mermaid once.
- Homebrew installs MdEdit as a cask: the release's app goes into /Applications,
  ready to open, with the `mdedit` command; no Xcode or build needed.

### Fixed
- Emphasis could be dropped after an earlier match in the same paragraph:
  `_a*_*a*` rendered as `<em>a*</em>*a*`.
- Photos taken sideways show upright.

## [0.9.1] - 2026-10-09

### Fixed
- Building with Xcode 26 and its Command Line Tools, as the Homebrew formula and
  GitHub's macOS 26 runners do: a macOS 27 glass API is now guarded at compile time.
  0.9.0 built only with Xcode 27, so its release was never published.

### Changed
- CI reports compiler errors and test failures as annotations, readable without
  signing in to GitHub.

## [0.9.0] - 2026-10-09

Quality, accessibility and distribution (roadmap P3).

### Added
- VoiceOver reads the editor as it is drawn: hidden markers are skipped, bullets
  and task boxes read as such, emoji shortcodes as their emoji, formulas and
  diagrams as their source, and image lines announce themselves. The tab strip
  is a tab group with the unsaved state in each tab's name and a Close action.
- Quick Look previews of markdown files in Finder.
- MdEdit registers as the default editor for markdown, with its own document icon.
- Help ▸ Welcome to MdEdit (shown on first launch) and Help ▸ Markdown Cheat Sheet,
  both opened as editable copies.
- Check for Updates… in the app menu, and an optional daily check (Settings ▸ Editor).
- Localization: every user-facing string is localizable, collected into
  `Resources/Localizable.xcstrings` by `Scripts/update-strings.sh`.
- Distribution without a paid Apple account: a Homebrew formula that builds MdEdit
  from source (so Gatekeeper never stops it), and a DMG on GitHub Releases with
  first-launch instructions, built by a tag-triggered workflow. Developer ID signing,
  notarization and an App Sandbox build (`--sandbox`, with security-scoped bookmarks
  for the session and workspace folders) are scripted for if that changes.
- CI on macOS 26: build, test, lint (`Scripts/lint.sh`, swift-format) and app assembly.
- Tests for the Format commands, undo, window flows (closing and quitting with
  unsaved tabs, tab tear-off), typing through real key events, and large files.

### Changed
- Each document keeps its own undo history; Format, table, paste and revert edits
  are undo steps of their own, named for the command.
- Typing in large documents: two whole-document walks per keystroke are gone
  (2 MB: 6.8 → 2.0 ms a keystroke), and fonts are built once instead of per line.
- Session restore follows files renamed or moved since the last run.

### Fixed
- Undo in one tab could undo an edit in another tab of the same window.
- Undoing a list continuation, auto-paired bracket, indent or fence close threw an
  exception: each was recorded twice.
- `- ` right after a list item was read as a heading underline, turning the item
  above into a heading and stopping Return from ending the list.

## [0.6.0] - 2026-10-08

Workspaces and power features (roadmap P1–P2): file tree, outline, Quick Open,
Find in Folder, multiple windows and tab tear-off; settings, themes and theme
files; export options, paginated PDF and print, Word/RTF/text, Pandoc and the
`--render` command line; statistics and word goals, folding, several carets,
table of contents and version history; math and Mermaid typeset in the editor.

## [0.5.0]

Tables and math: table editing, inline and display math, Mermaid in export.

## [0.4.0]

Rich editing: inline images, clickable tasks and links, image paste and drop,
rich-text paste, source mode, code block language picker.

## [0.3.0]

Complete syntax: reference links, footnotes, front matter, HTML blocks, bare
autolinks, highlights, sub/superscript, emoji, and the CommonMark spec suite.

## [0.2.0]

Safe: unsaved-change review on quit and close, autosave and crash recovery,
session restore, encoding and line-ending fidelity.

## [0.1.0]

The in-place WYSIWYG editor: incremental parsing, concealed markers, tabs, find
and replace, formatting commands, typewriter and focus modes, HTML and PDF export.

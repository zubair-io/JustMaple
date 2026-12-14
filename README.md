# Just Maple

A notes app for iPhone, iPad and Mac. Notebooks are plain folders of Markdown
files in iCloud Drive, so they stay editable in any Markdown editor.

- `apple/`: the Just Maple app (`app.justmaple.JustMaple`)
- `Packages/Notebook`: the part of the notebook shared with Japanese Maple, with no
  dependencies (Japanese Maple takes it as the `vendor/justmaple` submodule)
  - `NotebookKit`: notebooks as plain folders of `.md` pages (the same layout as
    Japanese Maple's notebooks share), the page stack, saves that never lose an edit
    made elsewhere, and a watcher for changes from other apps and devices
  - `NotebookEditor`: the TipTap page in a web view (`PageBridge`). Each app subclasses
    it to read and write pages where it keeps them
- `Packages/NotebookUI`: Just Maple's own screens (notebooks as paper stacks, a
  notebook open on its page), on `Notebook` and Maple's design system
- `vendor/maple`: Maple, for its design system (MapleUI)

Notebooks live in the app's iCloud container (`iCloud.app.justmaple.justmaple`),
shown in iCloud Drive as "Just Maple". Without iCloud they stay on the device.

```bash
git submodule update --init
(cd Packages/Notebook && swift test)
(cd Packages/NotebookUI && swift build)
```

The editor bundle in `Packages/Notebook/Sources/NotebookEditor/Resources/NotebookEditor`
is copied from Japanese Maple's, which its CI builds from its web editor
(`scripts/build-apple-notebook.ts`). Japanese Maple ships its own copy: each app's
bridge subclass names the bundle it serves (`editorBundle`).

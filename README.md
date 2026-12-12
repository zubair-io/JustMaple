# Just Maple

A notes app for iPhone, iPad and Mac. Notebooks are plain folders of Markdown
files in iCloud Drive, so they stay editable in any Markdown editor.

- `apple/`: the Just Maple app (`app.justmaple.JustMaple`)
- `Packages/Notebook`: the notebook as a Swift package, shared with Japanese Maple
  - `NotebookKit`: notebooks as plain folders of `.md` pages (the same layout as
    Japanese Maple's notebooks share), the page stack, saves that never lose an edit
    made elsewhere, and a watcher for changes from other apps and devices
  - `NotebookUI`: the notebook list, page list and the TipTap page editor
- `vendor/maple`: Maple, for its design system (MapleUI)

Notebooks live in the app's iCloud container (`iCloud.app.justmaple.justmaple`),
shown in iCloud Drive as "Just Maple". Without iCloud they stay on the device.

```bash
git submodule update --init
cd Packages/Notebook && swift test
```

The editor bundle in `Sources/NotebookUI/Resources/NotebookEditor` is built from
Japanese Maple's web editor (`scripts/build-apple-notebook.ts`).

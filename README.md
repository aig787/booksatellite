# BookOrbit Edge

This is a modified version of BookOrbit and is not an official BookOrbit release.

## Changes from Official Plugin

- **Device preference.** Turn on **Prefer plain EPUBs** in **Settings → Downloads**, in the single-book download dialog, or under **EPUB first** in the bulk download format picker. The setting is off by default and is saved on the device.
- **Single downloads.** When the default download is an EPUB, the book’s Download button and download dialog prefer the plain edition when one is available. You can still pick a different edition for that download.
- **Bulk downloads.** With **EPUB first** selected, the plugin picks a plain EPUB when available. It can still download a read-aloud EPUB or another supported format when there’s no plain EPUB. A running batch keeps the preference it started with.
- **Books already on the device.** Bulk downloads can fetch a plain EPUB even when a read-aloud copy is already on the device. If the plain edition is already present, the plugin skips that file.

## Install

Copy `koreader-plugin/bookorbit-edge.koplugin/` from this checkout into `koreader/plugins/` on your device and restart KOReader. You can enable both the official plugin and Edge. Open Edge from **Tools → BookOrbit Edge**. Each build keeps its own login, preferences, sync state, and queued work. [Plugin setup and usage](koreader-plugin/README.md#install)

If you used an earlier Edge build that stored its data under `bookorbit`, sign in again and recreate any Edge gestures you want. Edge starts with fresh settings and rebuilds its sync state. The existing shared settings and queue stay with the official plugin.

Update Edge by reinstalling from this repository or through the plugin store that installed it. The BookOrbit server’s preconfigured download installs the official plugin under `bookorbit.koplugin`.

For a store release, name the ZIP `bookorbit-edge.koplugin.zip` and put `bookorbit-edge.koplugin/` at its root, with `main.lua` and `_meta.lua` directly inside the plugin folder.

## Track upstream

`origin` is the fork’s GitHub repository. `upstream/main` is the original BookOrbit repository’s main branch. `upstream-plugin` is a local branch generated from its `koreader-plugin/` directory with `git subtree split`. The split preserves plugin commit history, and `main` merges that history under the original directory path.

Set up upstream once per clone. These commands require Git with `git subtree` installed.

```sh
git remote add -t main upstream https://github.com/bookorbit/bookorbit.git
git config remote.upstream.tagOpt --no-tags
```

From a clean `main`, fetch and review incoming plugin commits before merging them.

```sh
git fetch upstream
git subtree split --prefix=koreader-plugin --branch upstream-plugin upstream/main
git log --oneline HEAD..upstream-plugin
git subtree merge --prefix=koreader-plugin upstream-plugin
```

If the merge has conflicts, resolve the source files first. If the generated translation template also conflicts, start with the incoming copy before regenerating it from the merged Lua files.

```sh
git checkout --theirs -- koreader-plugin/l10n/bookorbit.pot
bash koreader-plugin/l10n/extract.sh
git add koreader-plugin/l10n/bookorbit.pot
```

Stage any remaining resolutions and run `git merge --continue`. Check for updates to the upstream license and attribution files when syncing.

Use `git log --first-parent --oneline main` to see fork commits and upstream imports. To see the fork’s plugin changes since the last merged upstream snapshot, run `git diff "$(git merge-base main upstream-plugin)" main:koreader-plugin`.

## Run the plugin checks

From the repository root with LuaJIT and GNU gettext installed, run each spec in its own Lua process.

```sh
(
  set -e
  for spec in koreader-plugin/spec/*_test.lua; do
    luajit "$spec"
  done
  luajit koreader-plugin/l10n/check.lua
)
```

## Attribution

[Powered by BookOrbit](https://github.com/bookorbit/bookorbit)

Copyright (C) 2025-2026 neon. Additional copyright is held by the respective BookOrbit contributors. Licensed under the GNU Affero General Public License, version 3 only, with additional terms. This software is provided without warranty. You may redistribute and modify it under those terms. [License](LICENSE) · [Additional terms](ADDITIONAL_TERMS.md) · [Attribution notice](NOTICE)

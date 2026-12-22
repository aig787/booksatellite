# BookSatellite

BookSatellite is an unofficial fork of the BookOrbit plugin for KOReader. It downloads books from your BookOrbit library and synchronizes reading progress and highlights both ways.

This is a modified version of BookOrbit and is not an official BookOrbit release.

## Installation

### AppStore

Once a release is published, open **Tools → App Store → Plugins** and search for `booksatellite`. Select the entry from `aig787`, choose `booksatellite.koplugin.zip` from the install options, and restart KOReader. [AppStore installation and usage](https://github.com/omer-faruq/appstore.koplugin#installation)

You can also use **Settings → Install plugin from URL** in AppStore. Enter `aig787` as the repository owner and `booksatellite` as the repository name, then choose the release ZIP. Use **Check plugin updates** in AppStore for later releases. [AppStore plugin browser](https://github.com/omer-faruq/appstore.koplugin#navigating-the-four-appstore-sections)

### Storefront

Once BookSatellite appears in Storefront’s catalog, open **Tools → Storefront → Plugins** and search for `booksatellite` or `bookorbit`. Select `booksatellite` from `aig787`, tap **Install**, and restart KOReader. Use the **Updates** tab for later releases. [Storefront installation](https://github.com/ultimatejimmy/storefront.koplugin/wiki/1.-Installation) · [Storefront usage](https://github.com/ultimatejimmy/storefront.koplugin/wiki/2.-Usage)

If a recent release has yet to appear, use **Settings → Refresh catalog** in Storefront and search again. [Storefront catalog refresh](https://github.com/ultimatejimmy/storefront.koplugin/wiki/6.-Settings#top-level-action-refresh-catalog)

### ZenPM custom source

Once the source is deployed, open **ZenPM → Sources → Add Source** and enter `https://aig787.github.io/booksatellite/`. Find **BookSatellite** in that source, install it, and restart KOReader.

### Manual installation

1. Extract `booksatellite.koplugin/` from the release ZIP, or copy it from `koreader-plugin/` in this repository.
2. Place the folder in `koreader/plugins/` on your device and restart KOReader.

### Set up and update

Open **Tools → BookSatellite** and enter your BookOrbit server address and KOReader credentials. To copy an existing official plugin setup, open **Settings → Account → Import from BookOrbit**. [Plugin setup and usage](koreader-plugin/README.md#install) · [Import details](koreader-plugin/README.md#import-an-existing-bookorbit-setup)

You can enable BookSatellite and the official plugin together. Each keeps its own login, preferences, sync state, and queued work.

Update BookSatellite through the store that installed it or replace its plugin folder with a newer release. The BookOrbit server’s preconfigured download installs the official plugin under `bookorbit.koplugin`.

## Changes from the official plugin

- **Device preference.** Turn on **Prefer plain EPUBs** in **Settings → Downloads**, in the single-book download dialog, or under **EPUB first** in the bulk download format picker. The setting is off by default and is saved on the device.
- **Single downloads.** When the default download is an EPUB, the book’s Download button and download dialog prefer the plain edition when one is available. You can still pick a different edition for that download.
- **Bulk downloads.** With **EPUB first** selected, the plugin picks a plain EPUB when available. It can still download a read-aloud EPUB or another supported format when there’s no plain EPUB. A running batch keeps the preference it started with.
- **Books already on the device.** Bulk downloads can fetch a plain EPUB even when a read-aloud copy is already on the device. If the plain edition is already present, the plugin skips that file.

## Development

### Run the plugin checks

From the repository root with LuaJIT, GNU gettext, and Node.js installed, run the same checks as **KOReader CI**.

```sh
(
  set -e
  for spec in koreader-plugin/spec/*_test.lua; do
    luajit "$spec"
  done
  luajit koreader-plugin/l10n/check.lua
  node --test scripts/koreader/*.test.mjs
)
```

For contribution and on-device testing guidance, see [CONTRIBUTING.md](CONTRIBUTING.md).

### Build the store package

```sh
python3 koreader-plugin/tools/package_plugin.py HEAD
```

The builder reads committed files and writes `dist/booksatellite.koplugin.zip`. The archive contains a single `booksatellite.koplugin/` folder with the plugin and its notices. **About & updates** links to the exact Git revision used for the build.

### Publish a release

1. Set the release version in `main.lua` and `_meta.lua`, then push a matching `vX.Y.Z` tag. **KOReader CI** runs the checks and verifies that plugin changes since the previous stable tag have a higher version.
2. Download the CI run’s `koreader-plugin` artifact and attach the `booksatellite.koplugin.zip` inside it to the GitHub release. To build the same ZIP locally, pass the tag to `package_plugin.py` in place of `HEAD`.

The upstream terms cover the public name, branding, and attribution. [Additional terms](ADDITIONAL_TERMS.md)

### List the release in AppStore and Storefront

Set the GitHub repository description to “An unofficial fork of the BookOrbit plugin for KOReader” so Storefront users can find BookSatellite by searching for BookOrbit. Add the `koreader-plugin` topic and publish the release with `booksatellite.koplugin.zip` attached. AppStore discovers the repository through GitHub search, and Storefront picks it up when its hosted catalog refreshes. ZenPM uses the same ZIP through the custom source. [AppStore discovery](https://github.com/omer-faruq/appstore.koplugin) · [Storefront search](https://github.com/ultimatejimmy/storefront.koplugin/blob/26.12.18/storefront.koplugin/main.lua#L6067-L6108)

### Deploy the ZenPM source

Select **GitHub Actions** under the repository’s **Settings → Pages → Build and deployment → Source**. The **Publish ZenPM source** workflow indexes published stable `vX.Y.Z` releases that include `booksatellite.koplugin.zip`. Attach the ZIP before publishing the release. Run the workflow manually after changing an already-published release or its assets.

### Track upstream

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

## Attribution

[Powered by BookOrbit](https://github.com/bookorbit/bookorbit)

Copyright (C) 2025-2026 neon. Additional copyright is held by the respective BookOrbit contributors. Licensed under the GNU Affero General Public License, version 3 only, with additional terms. This software is provided without warranty. You may redistribute and modify it under those terms. [License](LICENSE) · [Additional terms](ADDITIONAL_TERMS.md) · [Attribution notice](NOTICE)

# BookSatellite

BookSatellite is an unofficial fork of the BookOrbit plugin for KOReader. It downloads books from your BookOrbit library and synchronizes reading progress and highlights both ways.

This is a modified version of BookOrbit and is not an official BookOrbit release.

## Changes from the official plugin

- **Reading data on download.** Single and bulk downloads automatically bring over your place, read status, rating, review, highlights and bookmarks. Books marked Read in BookOrbit appear as Finished in KOReader before you open them. [How download sync works](koreader-plugin/README.md#reading-data-on-download)
- **[Synced collections](koreader-plugin/README.md#synced-collections).** Choose BookOrbit collections and SmartScopes under **Settings → Sync → Synced collections**. BookSatellite keeps matching KOReader collections up to date and downloads missing books. When a book leaves the last synced collection, its file is removed unless another KOReader collection keeps it.
- **Shared icon.** On first launch, BookSatellite makes its satellite icon available to other KOReader plugins. In ZenOS, add a navbar action for **BookSatellite: open** and choose `booksatellite` in the icon picker. If the icon is missing, restart KOReader. [Shared icon and removal](koreader-plugin/README.md#shared-icon)
- **Plain EPUBs.** Turn on **Prefer plain EPUBs** to choose a plain edition over a read-aloud edition when both are available.
  This device setting is off by default and is available in **Settings → Downloads**, the single-book download dialog, and under **EPUB first** in the bulk format picker.
  For bulk downloads, **EPUB first** gives EPUBs priority and prefers the plain edition only when the toggle is on.
  A read-aloud EPUB is still eligible when it’s the only EPUB edition, and you can choose a different edition for an individual download.
  With the preference enabled, bulk downloads can fetch a plain EPUB even if a read-aloud copy is already on the device.

- **Update if changed.** In the bulk download dialog, choose **Files already there → Update if changed** to download missing books and replace copies that differ from BookOrbit.
  BookSatellite checks the selected format and edition in the download folder using file size and KOReader’s partial hash. If the server omits the hash and there’s no saved fingerprint for that version, BookSatellite downloads a temporary copy to compare before replacing the file.
  Replacing a book can affect reading positions and highlights. **Skip existing** remains the default.

## Installation

### AppStore

Open **Tools → App Store → Plugins** and search for `booksatellite`. Select the entry from `aig787`, choose `booksatellite.koplugin.zip` from the install options, and restart KOReader. [AppStore installation and usage](https://github.com/omer-faruq/appstore.koplugin#installation)

You can also use **Settings → Install plugin from URL** in AppStore. Enter `aig787` as the repository owner and `booksatellite` as the repository name, then choose the release ZIP. Use **Check plugin updates** in AppStore for later releases. [AppStore plugin browser](https://github.com/omer-faruq/appstore.koplugin#navigating-the-four-appstore-sections)

### Storefront

Once BookSatellite appears in Storefront’s catalog, open **Tools → Storefront → Plugins** and search for `booksatellite` or `bookorbit`. Select `booksatellite` from `aig787`, tap **Install**, and restart KOReader. Use the **Updates** tab for later releases. [Storefront installation](https://github.com/ultimatejimmy/storefront.koplugin/wiki/1.-Installation) · [Storefront usage](https://github.com/ultimatejimmy/storefront.koplugin/wiki/2.-Usage)

If a recent release has yet to appear, use **Settings → Refresh catalog** in Storefront and search again. [Storefront catalog refresh](https://github.com/ultimatejimmy/storefront.koplugin/wiki/6.-Settings#top-level-action-refresh-catalog)

### ZenPM custom source

Open **ZenPM → Sources → Add Source** and enter `https://aig787.github.io/booksatellite/`. Find **BookSatellite** in that source, install it, and restart KOReader.

### Manual installation

1. Extract `booksatellite.koplugin/` from the [latest release ZIP](https://github.com/aig787/booksatellite/releases/latest/download/booksatellite.koplugin.zip), or copy it from `koreader-plugin/` in this repository.
2. Place the folder in `koreader/plugins/` on your device and restart KOReader.

If you installed a development build of **BookSatellite** marked 2.6.1, replace its plugin folder manually once. Its updater treats 1.0.0 as older. Leave your KOReader settings and the official `bookorbit.koplugin/` folder in place.

### Set up and update

Open **Tools → BookSatellite**. On the sign-in page, choose **Import from BookOrbit** to copy an existing official plugin setup, or enter your BookOrbit server address and KOReader credentials. [Plugin setup and usage](koreader-plugin/README.md#install) · [Import details](koreader-plugin/README.md#import-an-existing-bookorbit-setup)

You can enable BookSatellite and the official plugin together. Each keeps its own login, preferences, sync state, and queued work.

BookSatellite checks [GitHub Releases](https://github.com/aig787/booksatellite/releases) once a day when connected. It asks before downloading and installing an update. Restart KOReader to use the new version.

Open **Settings → About & updates** to check manually or turn off **Check for updates automatically** if you prefer to update through a plugin store. Update checks work without a BookOrbit login and send no BookOrbit credentials or device ID to GitHub.

You can also replace the plugin folder with a newer release. The BookOrbit server’s preconfigured download installs the official plugin under `bookorbit.koplugin`.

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

### Versioning

BookSatellite uses its own semantic version starting at 1.0.0. Bump the patch for fixes, the minor for compatible features and the major for breaking changes. Apply the same rules to changes imported from BookOrbit. Only the BookSatellite version determines update order.

**Settings → About & updates** shows the BookSatellite version and the BookOrbit plugin version and commit it is based on. BookSatellite reports the upstream plugin version to the BookOrbit server for compatibility checks.

### Publish a release

1. Set the release version in `main.lua` and `_meta.lua`, then push a matching `vX.Y.Z` tag. **KOReader CI** runs the checks and verifies that plugin changes since the previous stable tag have a higher version.
2. Download the CI run’s `koreader-plugin` artifact and attach the `booksatellite.koplugin.zip` inside it to the GitHub release. To build the same ZIP locally, pass the tag to `package_plugin.py` in place of `HEAD`.
3. Title the release `BookSatellite vX.Y.Z`. Start the body with the BookOrbit plugin version and a link to its full upstream commit, then describe the user-facing changes. Publish with the ZIP attached so the ZenPM workflow includes the release.

The upstream terms cover the public name, branding, and attribution. [Additional terms](ADDITIONAL_TERMS.md)

### List the release in AppStore and Storefront

Set the GitHub repository description to “An unofficial fork of the BookOrbit plugin for KOReader” so Storefront users can find BookSatellite by searching for BookOrbit. Add the `koreader-plugin` topic and publish the release with `booksatellite.koplugin.zip` attached. AppStore discovers the repository through GitHub search, and Storefront picks it up when its hosted catalog refreshes. [AppStore discovery](https://github.com/omer-faruq/appstore.koplugin) · [Storefront search](https://github.com/ultimatejimmy/storefront.koplugin/blob/26.12.18/storefront.koplugin/main.lua#L6067-L6108)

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

After each import, update `UPSTREAM_VERSION` and `UPSTREAM_COMMIT` in BookSatellite’s `main.lua`. Use the plugin’s `PLUGIN_VERSION` from `git show upstream/main:koreader-plugin/bookorbit.koplugin/main.lua` and the full BookOrbit revision from `git rev-parse upstream/main`. Keep BookSatellite’s `PLUGIN_VERSION` independent.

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

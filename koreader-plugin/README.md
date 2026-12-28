# BookSatellite

BookSatellite is an unofficial fork of the BookOrbit plugin for KOReader. It syncs your KOReader reading activity with BookOrbit.

- **Catalog browsing**: a reading-first dashboard on the device with libraries, collections, SmartScopes, authors, series and search, built from four configurable sections you choose the sources of. Mosaic or list view, read-status/format filters, downloads and bulk downloads, "On device" indicators, and a "Read" action for books already on the device.
- **Progress sync**: pulls progress on book open (with a conflict prompt), pushes periodically and on close/suspend.
- **Reading statistics**: uploads KOReader's per-page time events; BookOrbit turns them into reading sessions and daily stats.
- **Two-way highlights**: device highlights appear as native highlights on the web reader; highlights, edits and deletions made on the web come back to the device.
- **Status & ratings**: Reading/On hold/Finished status and star ratings sync both ways, newest-change-wins.

Only books BookOrbit already knows about are synced, matched by the same partial-MD5 file hash KOReader uses internally. Unmatched books on the device are re-checked automatically as your library changes.

## Install

1. Copy `booksatellite.koplugin/` from this repository into `koreader/plugins/` on your device and restart KOReader.
2. If you need credentials, create them in the BookOrbit web settings under **KOReader**. Your account needs permission to use KOReader sync.
3. In KOReader, open **Tools → BookSatellite**. Enter your server address and KOReader credentials or choose **Import from BookOrbit** on the sign-in page.

BookSatellite and the official plugin can both be enabled. Their logins, settings, download folders, caches, and queues are separate. Both still use KOReader's reading position, annotations, and statistics for the same local book. If you use different servers and want to keep their reading data separate, use separate copies of the book or enable auto-sync for only one of them.

## Shared icon

On startup, BookSatellite copies its menu icon to `icons/booksatellite.svg` in KOReader’s data directory if neither `booksatellite.svg` nor `booksatellite.png` exists there. Other plugins can use `icon = "booksatellite"` even when you hide BookSatellite’s menu tab. Restart KOReader if it hasn’t picked up the new icon directory yet.

In ZenOS, go to **Zen Settings → Interface → Navbar → Tabs → Add → Action**, choose **BookSatellite: open**, then select `booksatellite` under **Icon**.

Deleting an active plugin through KOReader removes the shared copy only if BookSatellite created it and its contents are unchanged. Disabling alone keeps it. ZenPM runs cleanup when you choose **Remove plugin settings**, which also clears your BookSatellite preferences, login, and any pending import. If you remove the plugin manually or skip cleanup, you can delete `icons/booksatellite.svg` yourself.

## Import an existing BookOrbit setup

Choose **Import from BookOrbit** on the sign-in page or under **Settings → Account** in BookSatellite. Confirm with **Import and restart**. BookSatellite copies the saved BookOrbit preferences, sign-in, and sync state for that account from this reader.

The import replaces the corresponding BookSatellite preferences and same-account sync state. If BookOrbit is signed out, BookSatellite imports preferences and keeps its current login. Gestures, KOReader settings, gateway credentials, and queued uploads and downloads stay with their original installation. If your server requires a gateway, [configure its headers in BookSatellite](#behind-an-access-gateway).

## Setup

Inside BookSatellite, the menu button (or a swipe down from the top edge, on any BookSatellite page) opens the BookSatellite menu: Sync now, Customize or Home, Files (close BookSatellite), every place in your library, Settings, Sync status and Help & about. In a book, the BookSatellite icon opens This book instead: this device's position beside BookOrbit's, Sync now, Open BookSatellite, and Jump or Stay when BookOrbit is further ahead. Sync now, Test connection and Recheck all books run in place: the sheet or page stays open and shows the progress, then how it went.

1. Settings > Sync > Auto-sync to sync books automatically. Leave the stock "Progress sync" plugin unconfigured to avoid double syncing.
2. Optional: Settings > Sync > Push while reading (default every 3 page turns, 0 disables mid-session pushes).
3. Optional: Settings > Opening BookSatellite: show the file browser, open BookSatellite when KOReader starts, or make BookSatellite home (at startup and whenever you close a book). The same page sets a one-tap gesture shortcut (it names anything a gesture already does before replacing it) and controls the menu bar icon. Icon changes take effect when KOReader restarts.
4. Optional: customize Home. It is a board of widgets over four pages (Home, Insights, Library, Decor): the first time it opens, pick a starting layout (Reader, Stats or Library), which only changes which of the first three comes first. Hold any widget, or use Customize in the BookSatellite menu, to move, resize, remove and add widgets; changes are kept per screen layout, so portrait and landscape can differ. Settings > Home also changes the starting layout, tile style and BookSatellite interface size (1.0x to 1.2x in 0.05x steps), or resets the board. Interface size scales text, controls, spacing and tap targets together; every screen keeps its device's layout (columns, margins, one or two column pages) at each size. A Home page that runs out of room hides its last widgets until a smaller size, and Edit Home says how many. Want to read and Up next in series need a server that advertises the dashboard-section capability, and A year ago needs a server that sends it; against an older server they show as empty, and Year in reading counts only this device's reading. "Tap Continue reading" (on by default) resumes an on-device book in one tap; hold for its actions. The Decor page holds the picture widgets: a reading buddy that reacts to your reading, the Chapter line (your current book as a metro line, with the time to each chapter; it appears after the book has been opened and closed once on this device), Next badge (needs a server that sends achievements, and achievements turned on), Gathering dust (one never-opened book on this device a day), Pages turned, Tree rings, Glyph of the day, an analog clock and the moon.
5. Optional: assign one of the **BookSatellite** actions to a gesture.

Interface size defaults to 1.05x when no preference is saved. Existing scale choices are preserved.

To add a companion, choose Customize > Add widget > Decor: Reading dog, Reading rabbit, Reading owl, Reading penguin, Reading robot, Reading vampire, Reading dragon, Reading ghost, Reading mimic, Reading mummy, Reading witch, Reading skeleton, Reading candle or Reading alien. The original Reading buddy is the cat. Each companion reacts to reading, idle time, streak milestones, finishing a book and late-night sessions, with six distinct pixel-art poses, in colour on a colour screen and in shades of grey on any other. All support small, medium and large tiles; each widget keeps its selected character when the dashboard is saved.

The plugin extends KOReader's live menu order to keep its Tools entry below Calibre and its icon just before the main menu without replacing tabs or tools added by other plugins. BookSatellite leaves the official plugin’s generated menu files alone and preserves other entries in hand-maintained menu files.

Settings > About & updates shows the installed BookSatellite version, the upstream BookOrbit plugin version and its commit. You can check for a new release without signing in. By default, BookSatellite checks GitHub once a day when connected. Choose Update now to install the offered version, then restart KOReader. Turn off Check for updates automatically if you prefer to manage updates through a plugin store.

Under **Release channel**, **Stable** offers final releases only. **Beta** also offers release candidates. Both manual and automatic checks use this setting. Stable is the default, even when you install an RC manually. Installing an update preserves your channel, and switching to Stable never rolls back an installed RC. When its final release is available, both channels offer it as an upgrade.

Sync status shows recent sync activity and includes Technical details for bug reports.

### Behind an access gateway

If your BookOrbit server is behind Cloudflare Access, Pangolin or another zero-trust gateway, open Settings > Account > Custom headers. Pick a preset and fill in its fields, or add your own header names and values. Switching to another server or API path in Account signs you out and clears the previous server’s custom headers. Host names are case-insensitive and HTTPS port 443 can be omitted. The API path is case-sensitive. Headers are only sent over HTTPS, so the server address must start with `https://`. For requests with custom headers, the certificate must match the server name and be trusted by KOReader's CA bundle, including when using an HTTP proxy. Connections without custom headers keep the usual KOReader TLS settings.

To avoid typing tokens on the device, put a `booksatellite_headers.txt` file in KOReader's settings folder. The file must contain one `Name: Value` header pair per line and exactly one `# Server:` line naming the final HTTPS server address. Other lines starting with `#` are ignored. The following example configures Cloudflare Access.

```text
# Server: https://books.example.com
CF-Access-Client-Id: your-client-id
CF-Access-Client-Secret: your-client-secret
```

Keep the file within 16 KiB and 32 headers. Include both fields of each Cloudflare or Pangolin token, even when updating a saved token. Duplicate names, invalid lines and incomplete tokens leave the entire file in place and the saved headers unchanged.

The file is imported when the plugin starts, or at sign-in when no server is set yet. It replaces any saved headers with the same names, then is deleted after import. If the `# Server:` line is missing, or multiple are present, the file is ignored and left in place. Files for another server are also ignored.

The plugin rejects redirects outside the configured API path, even on the same host. Redirect paths with encoded characters, repeated slashes or dot segments are also rejected. Use the final HTTPS address to avoid redirects.

If the gateway rejects the headers, sign-in says that something in front of BookOrbit refused the request: check the header names and values. Some gateways redirect to their own login page instead, which shows as the server redirecting to an unsafe address. If you see that, the server is probably behind a gateway that needs a service token: create one in the gateway and add its headers as above.

## Offline browsing

With Wi-Fi off, you can browse and search books on this device. BookSatellite caches their details, shelves and covers while connected. You can change a rating or reading status offline and send it at the next sync. Choose **Download when online** to queue a book. BookSatellite asks before downloading queued books when you reconnect.

In **This book**, choose **Check now** to ask BookOrbit for your latest position. When a sync turns on Wi-Fi, BookSatellite follows KOReader’s **Action when done with Wi-Fi** setting afterward. A connection that was already on stays on.

## Reading data on download

When you download a new copy, BookSatellite pulls your reading position, status, star rating and review from BookOrbit. It also brings over highlights, notes and bookmarks when **Two-way highlights & bookmarks** is enabled and the server supports them. This works for single and bulk downloads, even with **Auto-sync** off.

Read and skimmed books show as **Finished** in KOReader. On-hold and abandoned books show as **On hold**. Reading and rereading books show as **Reading**. Unread books with no other reading data stay **New**. The first time you open a book, BookSatellite restores your place from the download, even offline. If the exact position is unavailable, it uses the percentage.

Downloading never uploads local reading changes. Replacing a file leaves existing KOReader reading data intact for normal sync to reconcile. If only part of the reading data arrives, the book stays downloaded. Open it and choose **Sync now** to retry.

## Synced collections

Open **Settings → Sync → Synced collections** and select the BookOrbit collections and SmartScopes you want on this device. Each becomes a native KOReader collection. If the name is already taken, BookSatellite appends ` (BookOrbit)`. Renaming a collection in BookOrbit updates its name in KOReader.

Selecting a collection starts a sync when connected. With **Auto-sync** on, BookSatellite checks again at startup, on Wi-Fi connection, when you open a book or resume reading, and after a closed book's changes upload. Nearby checks are combined. With Auto-sync off, use **Sync now** in the BookSatellite menu. Syncing just the open book leaves collections alone.

The picker shows which collection or book is being checked. **Sync now** also shows collection progress before it reports the final result. Automatic checks run quietly while you read.

Open **Sync status → Collections** to see the selected collections and SmartScopes, including their last sync and how many books are on the device. Use the arrows or swipe to see more. If a sync fails, the last successful counts stay visible. **Recent activity** shows downloads, removals and any removals still waiting. A book shared by two collections counts in both rows and only once in the download summary.

- BookOrbit controls membership. Edits made inside a synced KOReader collection are replaced on the next sync. A book in several selected collections needs only one local copy. Downloads use the existing bulk download preferences.
- If a series edit changes the suggested filename or folder, sync keeps the existing path for the same file and edition. **Skip existing** keeps your copy. **Update if changed** and **Overwrite existing** apply updates in place within the download folder.
- **To keep a book permanently, add it to Favorites or another local KOReader collection.** When it leaves its last synced collection, BookSatellite removes the file if no other collection contains it. This includes books you downloaded manually before syncing. Reading data stays on the device.
- Turning a selection off lets you keep the collection and books locally or remove the collection and its exclusive books. Neither choice changes BookOrbit.
- An unavailable collection or incomplete listing postpones removals. If a collection was deleted on the server, turn it off under **Unavailable**. Open books and books with queued reading changes wait for a later sync.

## How syncing works

- With auto sync on: progress pulls on open (with conflict prompts), pushes every N page turns (debounced, skipped offline), and the whole book state (progress, highlights, status, rating, reading time) uploads from live memory on close and suspend.
- Sync now on This book: checks BookOrbit for newer progress first, then does the same snapshot on demand.
- Sync now in the BookSatellite menu (manual only): a full-library sweep - matches new books, then uploads reading time, highlights, statuses and progress for everything.
- Everything is incremental and resumable: watermarks, modification-time checks and change detection mean an interrupted sync just resumes, and resends are server-side no-ops.
- BookSatellite keeps its sync state in `settings/booksatellite_sync_state.lua` and account-specific files with the same prefix.

A first sync on a device with years of history uploads in batches of 500 events (roughly 400 requests per 200k events, a few minutes of background work), and is safe to interrupt.

Status, rating and review conflicts use calendar dates: a same-day tie keeps the server value, except that Finished or On hold set on the device wins over Reading. Manual sync and sweeps return canonical state to open and closed books. KOReader has three status labels: read/skimmed map to Finished, on-hold/abandoned to On hold, and unread/want-to-read/reading/rereading to Reading. On hold set on the device arrives as On hold (KOReader stores it as `abandoned`), and only reading done after the hold resumes the book. This coarser mapping clears stale completion after a reset without changing the richer BookOrbit status.

Reading sessions use the complete device identity, so devices sharing a name prefix remain independent. Older session IDs remain readable; affected legacy sessions are rebuilt from stored page events as fresh reading extends them. Historical deletion markers remain authoritative. Copying a statistics database while keeping its device ID deduplicates its events; assigning the copy a new ID counts that historical reading separately. Progress-only KOSync requests do not create reading-time sessions.

## Two-way highlight and bookmark sync

Requires server 0.4+; against an older server the plugin falls back to upload-only automatically. Bookmark sync additionally requires a server that advertises the `bookmarkSync` capability; on an older one the bookmark paths stay dormant and highlights sync exactly as before.

- Device to web: highlight positions (crengine xpointers) convert to reader CFIs, verified against the highlighted text, so they render as native, editable highlights on the web.
- Web to device: applied on download, on book open (with auto sync on), on manual sync, and during the full sweep for closed books, with positions re-verified/re-anchored against the text.
- Deletions go both ways through a trash/restore flow, so nothing is lost outright.
- Identity is the highlight's creation datetime plus position, so extending a highlight on the device is recognized as a move, not a delete-and-recreate.
- Styles map across formats (e.g. squiggly <-> underline, invert, named colors <-> hex).
- Toggle via Settings > Sync > "Two-way highlights & bookmarks" (uploads keep working either way).

Original and text-only copies keep separate exchange acknowledgements, even on the same device. The web reader projects highlight positions into the selected EPUB and verifies the quote before drawing. Closed-book updates remain unverified until the live reader checks them; interrupted acknowledgements and failed live applies remain eligible for retry. Repeated text without a reliable location hint is left unresolved rather than placed arbitrarily.

For identical local copies with separate sidecars, the sweep selects the most recently opened file. Missing highlights and bookmarks on one copy do not delete server entries while another known copy exists. Delete in BookOrbit to propagate a deletion across identical copies. Closed-book highlights missing on reopen are retried as complete additions for live verification.

Position-only bookmarks (dogears) sync the same way:

- Device to web: the dogear xpointer converts to a reader CFI and shows up in the web reader's bookmark list. Its title is the note you attached, else the chapter, else the page.
- Web to device: applied on download, on book open, on manual sync, and during the full sweep for closed books. The position is only placed when it resolves; an entry that does not is retried on the next exchange.
- Deletions and device-side renames propagate; the web has no rename surface yet, so edits flow device to web only.
- A dogear has no highlighted text to re-anchor against, so a converted position can sit slightly off where a highlight would have been repaired exactly.

New bookmarks retain their source file. Mapping into a structurally different sibling requires equivalent chapter text; otherwise the bookmark remains unresolved. Legacy bookmarks without source-file provenance remain listed, but the selected-file web reader and delivery to another device withhold their position until a source-device sync or a new bookmark request establishes it. Device-side renames update BookOrbit; an already-linked second device keeps its existing title because bookmark exchange has no edit operation.

## Translations

The plugin follows KOReader's interface language. Its translations live in this repository as one gettext catalog per language under `booksatellite.koplugin/l10n/`, contributed by pull request; Spanish and Russian ship today. Text a catalog lacks falls back to KOReader's own translation, then to English. To translate the plugin or add a language, see the [translator guide](l10n/README.md).

## Limitations

- Web highlight changes reach a closed book only via a manual sweep or its next open.
- Web-created PDF highlights aren't supported (device PDF highlights sync up but aren't drawn over the PDF).
- Books with reading stats but no sidecar path sync reading time only, until the full sweep covers them.
- PDF bookmarks don't sync in either direction (the web has no PDF bookmark surface).
- A device clock far in the past can delay edit detection for web-modified highlights.
- The full sweep is manual-only; books you never reopen only sync when you run it.
- A cloned device with a different KOReader `device_id` double-counts reading time; clones keeping the same `device_id` deduplicate naturally.

### EPUB delivery defaults

With plugin 1.7.0 and a supported server, set the default in BookOrbit web Settings > KOReader > Sync Settings > KOReader EPUB delivery. Devices can override the credential default. In KOReader, BookSatellite > Download > Settings > Read-aloud EPUB delivery edits the same server device setting. The single-download dialog offers Use BookOrbit default and an override to the other EPUB variant. Existing local preferences are imported once when the server has no configured default, and interrupted transfers keep their captured variant.

# shelfhand

Automatic media intake for Plex libraries with **Chinese titles** — parses whatever your download named the file, resolves it against TMDB, and files it into a Plex‑compliant layout.

Windows · Linux · macOS · four front‑ends (desktop GUI, web UI, terminal UI, CLI) · zero third‑party runtime dependencies except an optional terminal‑UI library.

> Documentation is Chinese‑first — see **[README.zh-CN.md](README.zh-CN.md)** for the full guide. This page is the summary.

![Web UI](docs/screenshot-web.jpg)

## What problem this solves

Plex matches poorly when filenames are messy or titles are non‑English. Two concrete failures this tool fixes:

- `1b.mp4 … 13b.mp4` in a folder called `Fate SF` — no episode pattern, no real show name. Plex silently skips the whole folder.
- `霸王别姬.mkv` with no year — Plex fuzzy‑searches the Chinese title and picks the wrong film.

The fix is Plex's own **explicit ID hint**: a folder named

```
霸王别姬 Farewell My Concubine (1993) {tmdb-10997}
```

matches by ID, so the readable part can be anything you like — including Chinese you actually recognise. This tool produces that layout for you.

## Two non-obvious design decisions

These are the parts worth knowing about even if you only read the code:

**1. The year is never a TMDB search filter — only a ranking hint.**
Release years in filenames routinely disagree with TMDB's primary release year. Real case: `Obsession 2025 ...mkv` is `tmdb-1339713`, whose TMDB release date is **2026-05-15**. Passing `primary_release_year=2025` *excluded the correct answer entirely* and left 8 wrong ones — so the "retry without year if zero results" fallback never triggered either. Without the year filter, the right entry ranks #1.

**2. Never re-rank candidates by "title matches exactly".**
Japanese anime on TMDB has a Chinese localized name plus a Japanese original name; a romanized search term matches neither. Promoting literal title matches pushed the 2021 *live-action* Cowboy Bebop above the 1998 anime. TMDB's own relevance ordering was right both times. Name collisions are detected by **popularity gap** instead (anime: 1982 votes / 23.6 popularity vs live-action: 482 / 7.3).

## Front-ends

| | Windows | Linux | macOS | Notes |
|---|---|---|---|---|
| `intake-web.ps1` — web UI | ✅ | ✅ | ✅ | Posters, overviews, click-to-configure. Reachable from another machine on a NAS |
| `intake-gui.ps1` — WinForms | ✅ | — | — | Native desktop window |
| `intake-tui.ps1` — Terminal.Gui | PS7 only | ✅ | ✅ | Full-screen TUI, good over SSH. Needs `assets/get-terminal-gui.ps1` |
| `intake-cli.ps1` — menu CLI | ✅ | ✅ | ✅ | Zero dependencies, also scriptable for unattended runs |

All four are thin shells over `src/intake-core.ps1`, which holds every piece of business logic and touches no UI.

## Requirements

- **Windows** — the bundled PowerShell 5.1 is enough (nothing to install). PowerShell 7 also works.
- **Linux / macOS** — PowerShell 7+.
- A free **TMDB API key** (see below).

## Download

Each platform ships in two shapes on the [Releases](https://github.com/Notes-Hub-Sharing/shelfhand/releases) page. Pick by how you want to use it.

**Convenient — single file**

| File | Platform | How |
|---|---|---|
| `shelfhand-<ver>.exe` | Windows | Double-click for the GUI. `--web` / `--cli` / `--tui` pick another front-end; `--help` lists everything |
| `shelfhand-<ver>.sh` | Linux / macOS | `chmod +x`, then run — web UI by default. Same `--cli` / `--tui` / `--help` flags |

**Transparent — source archive**

| File | Platform | Contents |
|---|---|---|
| `shelfhand-<ver>-windows.zip` | Windows | Full source + `start-*.vbs` / `start-*.cmd` (CRLF) + `tests/` |
| `shelfhand-<ver>-linux-macos.tar.gz` | Linux / macOS | Full source + `start-*.sh` (LF, **executable bit already set** — `./start-web.sh` works straight out of the tarball) + `tests/` |

Apart from the launchers the two source archives are byte-for-byte identical. Verify with:

```bash
sha256sum -c SHA256SUMS.txt                                   # Linux / macOS
Get-FileHash shelfhand-0.1.0-windows.zip -Algorithm SHA256    # Windows
```

### What the single file actually is

**It is not a compiled native program.** PowerShell scripts cannot be — a genuinely standalone binary would have to embed the whole .NET runtime (100 MB+), which is absurd for a script project.

The single file is a **self-extracting bundle**: the complete source is appended inside it, unpacked on first run into a cache directory (`%LOCALAPPDATA%\shelfhand\app\<ver>\` on Windows, `${XDG_CACHE_HOME:-~/.cache}/shelfhand/` elsewhere), and the scripts are launched from there. Subsequent runs skip extraction.

You can always take that source back out — which is also what the GPL requires:

```
shelfhand-0.1.0.exe --extract          # Windows
./shelfhand-0.1.0.sh --extract         # Linux / macOS
```

**Two real costs, so you can choose knowingly:**

- **The unsigned `.exe` trips SmartScreen** ("Windows protected your PC" → More info → Run anyway), and antivirus heuristics flag self-extractors more readily than plain zips. The source archive has neither problem.
- The single file **omits `tests/`** — it is the "just run it" path. Download a source archive if you want to verify the tool yourself.

Requirements are unchanged: Windows uses the bundled PowerShell 5.1 (nothing to install); Linux/macOS need PowerShell 7; the terminal UI needs PS7 either way.

### Or just clone

Pure-script project, no build step, so a clone and a source archive are equivalent (the archive merely omits a few development-only files).

To build everything yourself: `pwsh ./build-release.ps1` — four artifacts land in `dist/`. Add `-NoSingleFile` for source archives only.

## Quick start

```bash
git clone https://github.com/Notes-Hub-Sharing/shelfhand
cd shelfhand
```

Then just **double-click a launcher in the repository root** — no commands to remember, no "Run with PowerShell" right-click:

| Double-click | Starts | Console window? |
|---|---|---|
| `start-web.vbs` | web UI | no |
| `start-gui.vbs` | WinForms GUI | no |
| `start-tui.cmd` | full-screen TUI | yes (it *is* a terminal UI) |
| `start-cli.cmd` | menu CLI | yes |
| `./start-web.sh` `./start-tui.sh` `./start-cli.sh` | same, on Linux / macOS | depends on the UI |

The launchers derive the repository path from their own location, so you can move or clone the repo anywhere without editing anything.

Running the scripts directly still works:

```bash
# Windows
powershell -ExecutionPolicy Bypass -File src/intake-web.ps1
# Linux / macOS
pwsh src/intake-web.ps1
```

The browser opens on `http://127.0.0.1:8770/`. On first run it lands on **Settings** — pick your media root, paste your TMDB key, save. Nothing else to edit by hand.

Then: drop files into `<media root>/_入库/`, click **扫描投放区**, review, click **执行入库**.

## Shortcuts (optional)

To pin to the Start Menu or drop an icon on the Desktop:

```bash
powershell -ExecutionPolicy Bypass -File setup.ps1   # Windows
pwsh ./setup.ps1                                     # Linux / macOS
```

`setup.ps1` is **optional** — the launchers above work without it. It reports which front-ends this machine can run, checks the launchers are present, and finally asks once about shortcuts.

**No shortcut is created by default.** Every *front-end × location* pair is listed as its own numbered item; you get exactly the ones you pick, and pressing Enter creates nothing:

```
       Location = Start Menu          Location = Desktop
   [1] Web UI                     [5] Web UI
   [2] WinForms GUI               [6] WinForms GUI
       Terminal UI (unavailable: PowerShell 7 not found)
   [4] Menu CLI                   [8] Menu CLI
```

Non-interactive:

```bash
pwsh ./setup.ps1 -Shortcuts web:start,gui:desktop   # create just these
pwsh ./setup.ps1 -Shortcuts none                    # check only, create nothing
pwsh ./setup.ps1 -Uninstall                         # remove only what this tool created
pwsh ./setup.ps1 -NoWsh                             # alternate launchers if WSH is disabled by policy
```

Each front-end gets its own icon (distinguished by accent colour plus a small corner badge) so they are easy to tell apart in a menu.

> **Known trade-off**: script files (`.vbs` / `.cmd` / `.sh`) cannot embed an icon, so double-clicking them shows the generic system script icon. The custom icons apply to the shortcuts `setup.ps1` creates.

## Inbox layout

Both layouts work under a TV library:

```
_入库/动画/<show folder>/ep01.mkv ...     one folder per show
_入库/动画/<show folder>/Season 01/...    season folders are fine too
_入库/动画/Some Show - 04.mkv             loose files, no folder needed
```

Loose files are grouped by the show name inferred from the filename, so several episodes of one show cost a single TMDB lookup. Episode markers (`- 04`, `[04]`, `E04`, `第04话`, `S02E03`) and release-group tags are stripped first, and titles that legitimately contain digits survive — `Gundam 00 - 01.mkv` infers `Gundam 00`, not `Gundam`.

> Any video file in the inbox that produces neither a plan row nor a skip message is reported individually with the reason. **"Scan found nothing new" while files are sitting there is not a state this tool can end up in.**

Existing library folders named with `{tvdb-…}` or `{imdb-tt…}` are recognised too: the external ID is bridged to a TMDB ID via TMDB's `/find` endpoint, so new episodes land in the folder you already have and **you never need to rename it**. That request only fires when the `{tmdb-…}` lookup misses, so the normal path costs nothing extra.

## TMDB API key

Get one free at <https://www.themoviedb.org/settings/api>. Paste it into the Settings tab, or write it to `<config dir>/tmdb.key`.

**Keys are per-user and are never bundled with this repo** — TMDB's terms don't allow distributing them.

Why the API and not HTML scraping: with `language=zh-CN` the API returns the localized title *and* the original title in one response, which is exactly the two fields the naming convention needs.

## Naming convention

```
TV:     <lib>/中文名 Original Title (Year) {tmdb-ID}/Season 01/中文名 - S01E01.mkv
Movies: 电影/<category>/中文名 Original Title (Year) {tmdb-ID}/<same name>.mkv
```

Three hard Plex rules the tool obeys: season folders must be the literal English `Season NN`; episode filenames must contain `SxxExx`; the title/year/ID go on the show root folder only.

## Safety

- **Two-phase**: build a plan → you review it → execute. Nothing moves before you confirm.
- **Pre-flight validation** aborts the whole batch on any problem: missing source, duplicate target, target exists, path too long (260 on Windows), target outside the media root.
- **Move only** — never copies, never deletes a source file.
- **Every run writes an undo script** that reverses the moves in order.
- **Won't touch in-progress downloads**: extension blocklist (`.pptd .part .!qb .crdownload …`), exclusive-open probe, and file-size stability sampling.

⚠ **Linux/macOS caveat**: the exclusive-open probe is a no-op there — those systems don't do mandatory file locking, so a file still being written opens fine. Only the blocklist and size sampling remain (sampling interval defaults to 3000 ms instead of 1200 ms). **Wait for downloads to finish before scanning.**

## Overriding the match, even on high confidence

Auto-selected does not mean locked. Any row can be changed:

- **pick another candidate** — the candidate list is available at every confidence level
- **paste a TMDB link or ID**
- **type keywords to search again** — same input box; anything that isn't a link or ID is treated as a search query and replaces the candidate list
- **edit the target path directly**
- **rename the inbox item to `whatever {tmdb-60874}`** — the next scan uses that ID and skips searching

The third one exists for the two kinds of row whose candidate list holds a single entry — *TMDB returned exactly one result* and *the name already contains an ID*. Both are high confidence with nothing else to choose from, so re-searching is the only way to change them.

## Web UI process lifecycle

```bash
pwsh src/intake-web.ps1 -Bind 0.0.0.0 -NoBrowser -Persist   # long-running, e.g. on a NAS
```

**By default, closing the web page stops the server.** The page sends a heartbeat every 10 s and a `sendBeacon` farewell on close; the server exits once no page has been alive for a short grace period. That keeps a double-clicked, window-less process from lingering. Refreshing (F5) does not kill it — that is what the grace period is for.

- **`-Persist`** disables all auto-exit; use it for NAS / systemd setups, and essentially always with `-Bind 0.0.0.0`.
- **Starting twice is harmless**: if the port is taken, the tool probes whether the holder is another instance of itself and, if so, just points the browser at it and exits.
- If no page ever connects, the server exits after 120 s rather than lingering invisibly.

## Tests

```bash
pwsh tests/run-all.ps1          # or: powershell -File tests/run-all.ps1
```

248 assertions on Windows; each platform skips what doesn't apply. **Engine tests stub TMDB and need no API key**, so contributors can run them immediately. `test-web-lifecycle` starts real HTTP servers and takes about 90 seconds.

Plan-mutating logic (applying a candidate, resolving user input, merging candidate lists) lives in `intake-core.ps1` — `Set-PlanCandidate` / `Resolve-CandidateInput` / `Merge-RowCandidates`. The four front-ends only collect input and refresh their views. This used to be duplicated four times and had already drifted apart.

## License

GPL-3.0-or-later. Copyright (C) 2026 Notes-Hub-Sharing. See [LICENSE](LICENSE).

Terminal.Gui and NStack (fetched on demand, not vendored) are MIT, © their respective authors.

## Data source

**This program uses TMDB and the TMDB APIs but is not endorsed, certified, or otherwise approved by TMDB.**

<a href="https://www.themoviedb.org/"><img src="docs/tmdb-attribution.svg" alt="TMDB" height="20"></a>

Metadata comes from [TMDB](https://www.themoviedb.org/). Users must obtain their own API key.

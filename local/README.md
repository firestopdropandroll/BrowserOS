# BrowserOS neo built from source (local setup)

Notes for running the BrowserOS neo agent platform from this checkout instead of the copy bundled in the installed app. Written 2026-12-07 against upstream `browseros-ai/BrowserOS` (claw-server 0.0.104, native BrowserOS 0.52.1.1, Chromium 155.0.8318.26), on macOS (Apple Silicon).

## Contents

1. [What BrowserOS is made of](#what-browseros-is-made-of)
2. [Why only the neo app is built](#why-only-the-neo-app-is-built)
3. [Why stock Chromium does not work](#why-stock-chromium-does-not-work)
4. [Prerequisites](#prerequisites)
5. [Build](#build)
6. [Run](#run)
7. [What comes from the installed app and what comes from source](#what-comes-from-the-installed-app-and-what-comes-from-source)
8. [Changes to the dev supervisor](#changes-to-the-dev-supervisor)
9. [Copying profiles from the installed app](#copying-profiles-from-the-installed-app)
10. [Letting agents choose a browser profile](#letting-agents-choose-a-browser-profile)
11. [Connecting OMP (and other agents)](#connecting-omp-and-other-agents)
12. [Limits and caveats](#limits-and-caveats)
13. [Troubleshooting](#troubleshooting)
14. [Where things are](#where-things-are)

## What BrowserOS is made of

The repository ships two separate things:

| Part | Folder | Language | What it does | Cost to build |
|---|---|---|---|---|
| The browser | `packages/browseros` | C++, Python (Chromium patches) | A Chromium fork with extra remote-control (CDP) commands for tabs, windows, profiles, passwords and payment cards | About 100 GB of disk, 1 to 3 hours of compiling after a multi-hour Chromium download |
| BrowserOS neo, the agent platform | `packages/browseros-agent` | Rust, TypeScript, React | The MCP server agents connect to, the cockpit new-tab page, session recording and replay | About 15 minutes |

BrowserOS neo itself has two pieces:

- **claw-server** (`apps/claw-server`, Rust): the MCP endpoint agents call (`tabs`, `navigate`, `snapshot`, `act`, `run` and so on), plus the HTTP API the cockpit uses. It drives the browser over the Chrome DevTools Protocol (CDP). Shared code lives in `crates/` (`browseros-cdp`, `browseros-core`, `browseros-mcp`, `claw-api`, `harness-integrations`).
- **claw-app** (`apps/claw-app`, React, built with WXT): the cockpit, a browser extension that replaces the new-tab page. It shows agent sessions, replays and settings.

## Why only the neo app is built

The browser build needs about 100 GB of free disk. The machine this was set up on had 55 GB free, so the browser build would have failed part way. The neo app build reuses the browser program from the installed BrowserOS neo app, which is all it needs.

Build the browser only if you need to change Chromium-level behaviour (new CDP commands, tab or window handling). See the root `CONTRIBUTING.md`, section "Browser development".

## Why stock Chromium does not work

claw-server relies on CDP commands that only the BrowserOS browser has, for example `Browser.getWindows`, `Browser.closeWindow`, and tab and profile IDs on targets. The project says so in `packages/browseros-agent/crates/neo-sdk/neo-server/README.md`:

> Stock Chrome does not work, because core uses BrowserOS-only CDP methods.

Against stock Chromium the server would connect, then fail on its first tab or window call. The installed BrowserOS neo app provides the right browser.

## Prerequisites

| Tool | Version used | Why |
|---|---|---|
| BrowserOS neo app | installed at `/Applications/BrowserOS neo.app` | supplies the browser program |
| Bun | 1.4.4 | the only package manager the repo accepts (npm, yarn and pnpm are rejected) |
| Node | 24.15 | live browser tests |
| Go | Homebrew | the dev supervisor is a Go program, compiled on every run |
| Rust (cargo) | Homebrew | claw-server |
| Xcode | 27.0 | macOS toolchain |
| Docker | not needed | only for regenerating API types after a contract change |

## Build

```bash
git clone --depth 1 https://github.com/browseros-ai/BrowserOS.git ~/Projects/browseros
cd ~/Projects/browseros/packages/browseros-agent
bun install
cp .env.development.example .env.development   # every value in it is optional

# Optional: build each part on its own to check the toolchain.
cargo build -p claw-server                       # about 3 minutes the first time
(cd apps/claw-app && bun run build:dev)          # about 35 seconds
```

Outputs:

- `target/debug/browseros-claw-server-rs` (note the name: not `claw-server`)
- `apps/claw-app/dist/chrome-mv3-dev/` (the cockpit extension)

The dev watcher below rebuilds the server again in `target/dev-watch/`, so the first start after a fresh clone compiles everything a second time (a few minutes).

Expected warnings, all harmless: `ld: __eh_frame section too large`, `ts-rs failed to parse this attribute`, deprecated `fetch_update`, missing `[lints]` in `crates/browseros-decide`.

## Run

The easy way is the script in this folder:

```bash
~/Projects/browseros/local/neo-dev.sh start            # waits until MCP answers on http://127.0.0.1:9200/mcp
~/Projects/browseros/local/neo-dev.sh status
~/Projects/browseros/local/neo-dev.sh logs
~/Projects/browseros/local/neo-dev.sh stop
~/Projects/browseros/local/neo-dev.sh import-profiles  # copy the installed app's profiles (see below)
```

`start` runs `bun run dev:claw:watch` in the background with three settings, and writes its log to `~/.browseros-neo-dev/neo-dev.log`:

| Setting | Value | Effect |
|---|---|---|
| `CLAW_SERVER_ULTRAFAST=1` | | agents can choose a browser profile (see [below](#letting-agents-choose-a-browser-profile)) |
| `BROWSEROS_DEV_PROFILE_DIR` | `~/.browseros-neo-dev/profile` | the browser profile is kept in your home folder, not in the temp folder macOS clears |
| `BROWSEROS_DEV_BROWSER_BINARY` | `local/browser-real-keychain.sh` | the browser uses the real macOS Keychain, so logins and saved passwords copied from the installed app still work |
| `CLAW_NATIVE_BROWSEROS_VERSION` | `CFBundleShortVersionString` of the installed app (0.52.1.1) | the supervisor normally reads the browser version from the app bundle around the binary; the wrapper sits outside any bundle, so without this the server reports `native_feature_unavailable` for profiles and passwords |

`BROWSEROS_DEV_PROFILE_DIR` and `BROWSEROS_DEV_BROWSER_BINARY` are not in upstream. They come from a small change to the dev supervisor in this fork, described in [Changes to the dev supervisor](#changes-to-the-dev-supervisor).

What `dev:claw:watch` does:

1. Compiles the Go supervisor (`tools/dev`).
2. Starts the cockpit with live reload (`wxt`) and a web preview on `http://localhost:5174`.
3. Launches `/Applications/BrowserOS neo.app` with its own profile and the flags listed in the next section.
4. Runs `cargo run -p claw-server` and restarts it whenever `apps/claw-server/src` changes.

There are two variants:

| | `bun run dev:claw:watch` (used here) | `bun run dev:claw:watch:new` |
|---|---|---|
| Ports | fixed: CDP 9005, MCP server 9200, extension 9305 | random, 9000 to 9999 |
| Browser profile | kept per checkout (here: `~/.browseros-neo-dev/profile`) | new empty one each run |
| neo state (sessions, settings) | `~/.browserclaw-dev` | new temp folder each run |
| On start | kills whatever holds its ports and any browser using its profile | clears only its own server port |

The fixed variant is the one to point agents at, because the MCP URL stays the same. The installed BrowserOS neo app listens on port 9010, so the two do not collide and can run side by side.

## What comes from the installed app and what comes from source

The dev watcher starts the installed browser program with these flags (read from the running process):

```
--user-data-dir=~/.browseros-neo-dev/profile   separate profile, not your real neo profile
--disable-browseros-server                     the bundled server stays off
--disable-browseros-extensions                 the bundled cockpit stays off
--browseros-mcp-port=9200 --remote-debugging-port=9005 --browseros-extension-port=9305
--browseros-product=browserclaw --browseros-dock-icon=dev
--disable-sync --disable-background-networking --no-first-run ... (test-style flags from WXT's launcher)
```

Upstream also passes `--use-mock-keychain --password-store=basic`. The wrapper `local/browser-real-keychain.sh` removes them, see below.

**From the installed app** (`/Applications/BrowserOS neo.app`):

- The browser program (BrowserOS's Chromium, 155.0.8318.26, native BrowserOS 0.52.1.1), including the BrowserOS-only CDP commands.
- Its crash reporter (`chrome_crashpad_handler`). It writes to the same folder as the real app, `~/Library/Application Support/BrowserClaw/Crashpad`, and can upload crash dumps to BrowserOS's Sentry.

**Turned off from the installed app:**

- Its bundled MCP server (your build replaces it).
- Its bundled extensions, including the cockpit (your build replaces it).
- Your real profile. The dev browser has its own profile folder; `import-profiles` fills it with a copy of the installed app's profiles. After that the two copies change separately.
- Agent setup: dev mode never edits the MCP settings of Claude Code, Codex and others, and never installs neo's skill files into them. The Connect and Disconnect buttons in the cockpit are disabled.
- Sync, Translate, phishing checks and other background Chromium network calls.

**Built from this checkout:**

- claw-server: the MCP tools, page-to-text snapshots, session recording, the cockpit API.
- claw-app: the cockpit.
- The shared crates and packages they use.

So everything that makes it "neo" comes from source and can be changed. Only Chromium itself cannot be changed without the browser build.

`.env.development` holds no analytics keys, so the server sends no usage events. The crash reporter above is the one exception.

## Changes to the dev supervisor

Upstream's dev setup has two properties that get in the way of using the source build day to day:

1. **The browser profile lives in the system temp folder** (`/var/folders/.../T/browseros-dev-<checkout>-<hash>`). macOS deletes temp files that go unused for a few days, which loses every login made in the dev browser.
2. **The browser runs with a mock Keychain.** web-ext, the launcher WXT uses, always adds `--use-mock-keychain` and `--password-store=basic` (they come from `chrome-launcher`'s default flags, which `web-ext` 9.4.0 adds without a way to turn them off). Chromium on macOS encrypts cookies and saved passwords with a key stored in the Keychain. With a mock Keychain it uses a different key, so a profile copied from the installed app opens signed out with unreadable passwords.

The fork changes `packages/browseros-agent/tools/dev/cmd/watch.go` to read two optional environment variables. Without them, behaviour is exactly upstream's:

| Variable | Used by | Effect |
|---|---|---|
| `BROWSEROS_DEV_PROFILE_DIR` | `dev:claw:watch` and `dev:watch` (ignored with `:new`) | browser profile folder to use instead of the temp-folder default |
| `BROWSEROS_DEV_BROWSER_BINARY` | `dev:claw:watch` | browser program to launch instead of `/Applications/BrowserOS neo.app/...` |

`local/browser-real-keychain.sh` is the program `neo-dev.sh` passes as `BROWSEROS_DEV_BROWSER_BINARY`. It drops the two Keychain flags and starts the installed browser with every other flag unchanged (`exec`, so it is the same process). The browser is the same signed app that created the Keychain entry, so macOS lets it read the key. If macOS ever asks whether "BrowserOS neo" may use its "Safe Storage" Keychain item, choose "Always Allow".

## Copying profiles from the installed app

```bash
# 1. quit the installed BrowserOS neo (Cmd+Q); this stops agents using it
# 2. stop the dev setup
~/Projects/browseros/local/neo-dev.sh stop
# 3. copy
~/Projects/browseros/local/neo-dev.sh import-profiles
# 4. start both again
open -a "BrowserOS neo"
~/Projects/browseros/local/neo-dev.sh start
```

What `import-profiles` does:

- Refuses to run while the installed app or the dev setup is running. Chromium keeps its cookie and password databases open, and a copy of an open database can come out broken.
- Moves an existing dev profile aside to `~/.browseros-neo-dev/profile.bak-<date>` rather than deleting it.
- Copies `~/Library/Application Support/BrowserClaw` (the installed app's profile folder) to `~/.browseros-neo-dev/profile` with `rsync`, leaving out caches, crash data and lock files. Chromium rebuilds those.
- Prints the profiles it copied. On this machine: `Default` ("Personal") and `Profile 1` ("maltego").

After the copy, the dev browser has the same profiles, logins, cookies, saved passwords, bookmarks, history and extensions. The copies do not stay in step: a login made later in one browser does not appear in the other (sync is off in the dev browser). Run `import-profiles` again to refresh; it replaces the dev copy.

## Letting agents choose a browser profile

BrowserOS neo has two MCP tools for working in a chosen Chromium profile:

- `browser_profiles`: `list` shows the regular profiles; `load` loads one.
- `browser_target`: `set` binds the agent's task to a profile by name or ID; `get`, `set_window`, `clear_window`, `clear`.

Without a selection, every call uses the browser's original `Default` profile.

In the shipped app these tools are hidden unless the computer has the paid "ultrafast" plan. The gate is in `apps/claw-server/src/app.rs` (`withheld_features`): without ultrafast, `NativeFeature::ProfileTargeting` is withheld. The browser side also needs native BrowserOS 0.51.1.3 or later (`crates/browseros-core/src/capabilities.rs`); the installed browser is 0.52.1.1.

Debug builds have a switch for the project's own conformance tests (`apps/claw-server/src/main.rs`):

```rust
if cfg!(debug_assertions) && std::env::var_os("CLAW_SERVER_ULTRAFAST").is_some() {
    state.ultrafast.pin_on();
}
```

The dev watcher runs a debug build, so starting it with `CLAW_SERVER_ULTRAFAST=1` (as `neo-dev.sh` does) turns ultrafast on and exposes the profile tools. With it on, the tool list grows from 25 to 29: `browser_profiles`, `browser_target`, `run_skill` and `pursue` appear.

Checked on 2026-12-07: `browser_profiles list` returned `Your BrowserOS neo (loaded)`, and `browser_target get` returned `unbound ... calls use the default profile Your BrowserOS neo (directory Default)`.

Notes:

- **The profiles are those of the dev browser.** After `import-profiles` they match the installed app's (`Personal`, `maltego`). To add a profile, use the profile menu in the dev browser window (the person icon at the top right). Agents pick profiles by name.
- **Ultrafast is a paid feature in the official app.** This switch exists for testing. The code is AGPL-3.0, so running a modified or debug build locally is allowed, but this is not the supported way to get the feature.
- Ultrafast also turns on compiled skill flows (`run_skill`) and `pursue`. These use BrowserOS's hosted services and may not work without a plan.

## Connecting OMP (and other agents)

OMP reads MCP servers from `~/.omp/agent/mcp.json`. The `browseros-neo` entry points at the source build:

```json
"browseros-neo": {
  "type": "http",
  "url": "http://127.0.0.1:9200/mcp"
}
```

The original value was `http://127.0.0.1:9010/mcp` (the installed app). A backup of the old file is at `~/.omp/agent/mcp.json.bak-2026-12-07-browseros-dev`.

OMP shares one MCP connection across all its running sessions, so the change takes effect after OMP restarts (or after `o2ctl mcp reconnect browseros-neo` once no session holds the old connection). While the source build is not running, `browseros-neo` shows as disconnected in OMP. Start it with `neo-dev.sh start` first.

To go back to the installed app, set the URL to `http://127.0.0.1:9010/mcp`.

For Claude Code:

```bash
claude mcp add -s user --transport http browseros-neo-dev http://127.0.0.1:9200/mcp
```

## Limits and caveats

- **It runs only while the dev watcher runs.** Nothing starts it at login. Run `neo-dev.sh start` after a reboot.
- **Copied profiles drift apart.** See [Copying profiles from the installed app](#copying-profiles-from-the-installed-app).
- **Debug build.** claw-server runs unoptimised. It is slower than the shipped server but fine for one person.
- **Fixed-port mode kills whatever holds ports 9005, 9200 and 9305** when it starts.
- **Updates:** `git pull` in the checkout, then restart. The installed browser must stay new enough for the server; if the app updates itself, check that `native BrowserOS` in the log still meets the server's minimums.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `ls target/debug/claw-server`: no such file | The binary is `target/debug/browseros-claw-server-rs` |
| npm or yarn refuses to install | The repo only accepts Bun |
| Profile tools missing from the tool list | Started without `CLAW_SERVER_ULTRAFAST=1`, or not a debug build |
| `plan_feature_unavailable: choosing a browser profile is part of ultrafast` | Same as above |
| `profile_not_loaded` | Call `browser_profiles` with `action: "load"` first |
| `no_profile_window` | Call `windows` with `action: "create"` after loading |
| OMP still shows 25 tools after editing `mcp.json` | OMP's shared connection still holds the old URL; restart OMP |
| `[server] Waiting for CDP...` for a long time | The browser did not start; check that `/Applications/BrowserOS neo.app` exists and that `local/browser-real-keychain.sh` is executable |
| Copied profile opens signed out | The browser ran with the mock Keychain: start through `neo-dev.sh`, not `bun run dev:claw:watch` directly |
| `import-profiles` says to quit BrowserOS neo | The installed app is still running; quit it with Cmd+Q |
| `import-profiles` fails with `rsync ... mkstempat ... No such file or directory` | The dev browser was still running and deleted files while they were copied. Older versions of `neo-dev.sh stop` returned before everything had exited; the current one waits. Run `neo-dev.sh stop`, then `import-profiles` again |
| `native_feature_unavailable: ... BrowserOS version is unknown` | Started without `CLAW_NATIVE_BROWSEROS_VERSION`; start through `neo-dev.sh` |

## Where things are

| What | Path |
|---|---|
| Checkout | `~/Projects/browseros` |
| Agent platform | `~/Projects/browseros/packages/browseros-agent` |
| Server source | `packages/browseros-agent/apps/claw-server/src` |
| Cockpit source | `packages/browseros-agent/apps/claw-app` |
| Profile gate | `apps/claw-server/src/app.rs` (`withheld_features`), `apps/claw-server/src/main.rs` (`CLAW_SERVER_ULTRAFAST`) |
| Native version gates | `crates/browseros-core/src/capabilities.rs` |
| Browser launch flags | `tools/dev/browser/args.go`, `apps/claw-app/web-ext.config.ts` |
| Dev supervisor change | `tools/dev/cmd/watch.go` (`BROWSEROS_DEV_PROFILE_DIR`, `BROWSEROS_DEV_BROWSER_BINARY`) |
| Dev browser profile | `~/.browseros-neo-dev/profile` |
| Installed app's profile | `~/Library/Application Support/BrowserClaw` |
| neo state (sessions, recordings, logs) | `~/.browserclaw-dev` |
| Script log | `~/.browseros-neo-dev/neo-dev.log` |
| OMP MCP config | `~/.omp/agent/mcp.json` |
| Upstream contributing guides | `CONTRIBUTING.md`, `packages/browseros-agent/CONTRIBUTING.md` |

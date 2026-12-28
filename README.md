<p align="center">
  <img src="Resources/Icon.png" width="128" alt="Beside icon">
</p>

<h1 align="center">Beside</h1>

<p align="center">
  <b>Several Claude accounts on one Mac, side by side.</b><br>
  For the Claude Desktop app and the Claude Code CLI, not just the terminal.<br>
  When one account hits its limit, continue the same conversation on another.
</p>

<p align="center">
  <a href="https://github.com/3bodymo/claude-switcher/releases/latest"><img src="https://img.shields.io/github/v/release/3bodymo/claude-switcher?label=release&color=b05c30" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-241b16" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-f05138" alt="Swift and SwiftUI">
  <a href="https://github.com/3bodymo/claude-switcher/actions/workflows/ci.yml"><img src="https://github.com/3bodymo/claude-switcher/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-6b625c" alt="MIT license"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/continue-dark.png">
    <img src="docs/continue-light.png" width="100%" alt="A chat hits its limit in the Default account's Claude window. The Beside panel continues it on personal, and the same chat carries on in the personal window.">
  </picture>
</p>

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/3bodymo/claude-switcher/main/install.sh | bash
```

This puts Beside in `/Applications` and opens it. Run it again to update. Beside lives in the menu bar and has no Dock icon.

You need macOS 13 or later, plus [Claude Desktop](https://claude.ai/download), [Claude Code](https://docs.claude.com/en/docs/claude-code), or both.

<details>
<summary>Build from source</summary>

With the Xcode command line tools installed:

```bash
./build.sh
open dist/Beside.app
```
</details>

## What it does

- **Desktop app and CLI.** Most account switchers only cover the `claude` command. Beside gives every account its own Claude Desktop window, Code tab included, and its own `claude` in Terminal, iTerm or Ghostty. All of them stay signed in at once.
- **Continue on another account.** Pick a recent conversation and an account, then press Continue. The chat reopens there, and the next messages count against that account's limit.
- **One setup for all accounts.** A new account links skills, settings, `CLAUDE.md` and plugins from your main one. It also gets a `claude-<name>` shell shortcut.
- **Copies stay separate.** Continue copies the conversation file into the other account. Beside replaces a copy only when the other side has strictly more of the same chat. Deleting a chat in one window leaves the other copies alone.

## How it works

Each account is a Claude Code config folder plus a Claude Desktop data folder. Beside starts Claude Desktop's binary directly with `CLAUDE_CONFIG_DIR` and `--user-data-dir` set. It can't go through `open`, because that drops the variable. Conversations are JSONL files on disk, so continuing one means copying the file, then running `claude --resume` or sending a `claude://resume` link.

| What | Where |
| --- | --- |
| Default account | `~/.claude` and the normal Claude Desktop window |
| Other accounts | `~/.claude-<name>` |
| Their Desktop windows | `~/Library/Application Support/Beside/desktop/<name>` |
| Beside settings | `~/Library/Application Support/Beside/state.json` |

Deleting an account in Beside removes its folder, its Desktop data and its shortcut. Beside never touches `~/.claude` or the normal Claude Desktop folder.

## Development

```bash
./build.sh                       # universal dist/Beside.app
tests/run.sh                     # checks against the real sources
scripts/screenshots.sh           # README picture, from made-up accounts
python3 scripts/render_icon.py   # Resources/Icon.png
```

| Folder | What's in it |
| --- | --- |
| `Sources/` | The app. `ProfileStore` holds the state, `PanelView` draws the panel, `Sessions` and `ProfileDisk` handle the files, `Launcher` starts Claude. |
| `Resources/` | `Info.plist` and the app icon |
| `tests/` | Swift checks for the rules, handoff and Code tab import |
| `scripts/` | Icon and screenshot tooling |

To release, push a tag such as `v1.1.0`. CI builds the app and attaches `Beside.zip`, which the install command downloads.

---

Beside is not affiliated with Anthropic. It doesn't modify Claude.app and doesn't read Keychain tokens. [MIT license](LICENSE).

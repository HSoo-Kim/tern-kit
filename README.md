<div align="center">
  <a href="#install">
    <img width="100%" src="docs/images/hero-dark.png" alt="Tern Kit: left Projects dashboard, Material Icons Files pane, and switchable Tokyo Night chat emphasis presets for Windows.">
  </a>
  <p><strong>A Windows workspace kit for <a href="https://stencil.so/tern">Tern</a>.</strong><br>Left collapsible project groups, right Material Icons Files pane, switchable chat Markdown emphasis presets, and an optional <code>hc</code> remote-handoff rule.</p>
  <p>
    <a href="#install"><strong>Install</strong></a> ·
    <a href="#features"><strong>Features</strong></a> ·
    <a href="#presets"><strong>Chat presets</strong></a> ·
    <a href="#remote-hc"><strong>Remote (<code>hc</code>)</strong></a> ·
    <a href="https://github.com/HSoo-Kim/tern-kit/issues">Report an issue</a><br>
    <strong>English</strong> · <a href="README.ko.md">한국어</a>
  </p>
  <p>
    <img alt="Platform Windows" src="https://img.shields.io/badge/Windows-10%20%2F%2011-0969da?style=flat-square&amp;logo=windows">
    <img alt="For Tern" src="https://img.shields.io/badge/Tern-1.x-07837e?style=flat-square">
    <a href="https://github.com/HSoo-Kim/tern-kit/stargazers"><img alt="GitHub stars" src="https://img.shields.io/github/stars/HSoo-Kim/tern-kit?style=flat-square&amp;color=b8790c"></a>
    <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-388641?style=flat-square"></a>
  </p>
</div>

<a id="features"></a>

## Features

- **Organize projects in a persistent sidebar.** Collapsible custom groups, per-project card fold/unfold (`⌄` / `›`) with tab-count and status summaries, drag-and-drop sorting, pins, inline search, and a slim `40px` collapsed rail in horizontal tab mode.
- **Per-project colors and working shimmer.** 12 calibrated colors assigned automatically (or picked via right-click **`Change color…`**), with a subtle text shimmer while a project is `Working`.
- **Custom top tab bar and drag-to-split panes.** In horizontal tab mode, reorder tabs directly in the top strip, pull tabs down onto a translucent 4-way + center overlay to split/re-split/swap, or drag split panes/tabs to the bar's **`+ Separate tab`** slot to detach them. Also works from selected-project sidebar tab rows.
- **See live agent status without false spinners.** Authoritative agent states (`Needs you`, `Working`, unread `Done`, quiet `Idle`) tracked per pane, elapsed turn times, async Git branch pills, and one-key attention jumps (`Alt+Shift+N`).
- **Resize both panes smoothly.** Drag the left sidebar (`184–420px`, default `276px`) or right Files pane (`180px–50vw`, default `347px`) with GPU-composited previews and double-click reset.
- **Highlight chat output cleanly.** Eight calibrated Markdown emphasis presets (`Tokyo Night` default, `OMP Dark`, `Ember Editorial`, `Catppuccin Mocha`, and more) scoped strictly to chat transcripts.
- **Browse files with Material icons.** Bundles VS Code Material Icon Theme v5.41.0 (MIT) for the right-docked Files pane.
- **Share safely.** Zero personal paths, server addresses, project lists, or credentials included; starts from an empty `projects.json` template.

<a id="install"></a>

## Install

| Requirement | Notes |
| --- | --- |
| **Windows 10 / 11** | PowerShell (`powershell` or `pwsh`) |
| **[Tern](https://stencil.so/tern)** | `tern` CLI available in `PATH` |

```powershell
git clone https://github.com/HSoo-Kim/tern-kit.git
cd tern-kit
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

Your existing `%APPDATA%\Tern\settings.json` is backed up automatically as `settings.json.bak-<timestamp>`. Existing plugin preferences (`kv.json`) are preserved unless you pass `-ResetLayout`. The generic [hc-remote-rule.md](hc-remote-rule.md) block is also installed idempotently (with `.bak-<timestamp>` backups) into `~\.omp\agent\AGENTS.md` and any detected agent rule directory (`~\.claude`, `~\.codex`, `~\.gemini`, `~\.config\opencode`).

| Option | Effect |
| --- | --- |
| `-SkipSettings` | Keep your existing `settings.json` and install only the plugins |
| `-SkipHcRule` | Do not add/update the `hc-remote-rule.md` block in global agent rules |
| `-ResetLayout` | Reset sidebar widths and `Chat Emphasis` preset to the kit defaults |

## Get started

1. **Add your projects.** Click **`+ → New project…`** in the `Projects` header to register local folders or SSH hosts.
2. **Organize with groups.** Click **`+ → New group…`**, then drag project rows onto group headers. Toggle **`By group`** / **`Flat`** (or **`By host`** under `All`) next to the scope bar.
3. **Manage live tabs and splits.** Click **`⌄` / `›`** next to an open project's avatar (or right-click → **Collapse tabs / Expand tabs**) to fold noisy projects into a single summary row with tab count and live status. Right-click any tab or nested tab row to **Focus**, **Rename…**, **Clear custom name**, **Separate pane to new tab**, or **Close…**. Drag a top tab or a row inside the selected project onto the translucent overlay to split/swap, or drag a split pane to **`+ Separate tab`** in the top bar.
4. **Pick your chat palette.** Press `Ctrl+Shift+P` and run **`Chat Emphasis: Choose preset…`**. If Korean bold text looks heavy on your font, run **`Toggle bold weight (600 / 700)`**.

<a id="presets"></a>

## Chat Emphasis presets

<img width="100%" src="docs/images/presets-dark.png" alt="Preview of all 8 Chat Emphasis presets on Tern's #282c34 dark pane background with measured minimum WCAG contrast ratios.">

Colors are calibrated against Tern's dark `ember` pane background (`#282c34`). Select **Off (Native Tern)** anytime in the picker to remove all overrides.

| Preset | Style | Bold | Inline code | Min contrast |
| --- | --- | --- | --- | ---: |
| **Tokyo Night** *(default)* | Cool blue-violet prose, warm peach bold | `#ff9e64` | `#73daca` | 5.56 : 1 |
| **Catppuccin Mocha** | Balanced pastel favorite | `#f9e2af` | `#a6e3a1` | **6.65 : 1** |
| **Dracula** | High-contrast vivid accents | `#ffb86c` | `#50fa7b` | 5.80 : 1 |
| **Linear Mono + Amber** | Minimal monochrome, amber accents | `#ffffff` | `#93c5fd` | 5.46 : 1 |
| **Ember Editorial** | Matches Tern's built-in `ember` accent | `#ffd7a8` | `#8fd3c8` | 4.75 : 1 |
| **OMP Dark** | Based on `oh-my-pi`'s official `dark.json` | `#f5f7fa` | `#e0b7ff` | 4.67 : 1 |
| **One Dark Classic** | Original palette for `#282c34` | `#f5f7fa` | `#98c379` | 4.38 : 1 |
| **Gruvbox Warm** | Warm retro tone for long reads | `#fe8019` | `#b8bb26` | 4.07 : 1 |

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `Ctrl+Alt+P` | Open project picker |
| `Ctrl+Alt+A` | New agent block |
| `Alt+Shift+N` | Jump to next `Needs you` or unread `Done` tab |
| `Alt+Shift+]` / `[` | Widen / narrow right Files pane (±32px) |
| `Ctrl+=` / `Ctrl+-` / `Ctrl+0` | Zoom in / zoom out / reset font & chat scale |
| `Ctrl+Shift+P` | Command Palette (`Chat Emphasis`, sort mode, prefix strip, sidebar width) |

<details>
<summary><strong>Want the stock <code>Ctrl+Shift+A</code> shortcut back?</strong></summary>

`settings.json` includes `"ctrl+shift+a": "unbind"` by default to avoid conflicting with ALCapture. Remove that line under `"keybinds"` in `%APPDATA%\Tern\settings.json` if you don't use ALCapture.

</details>

<a id="remote-hc"></a>

## Remote execution with instant completion (`hc`)

If you want a local agent to run jobs on a registered remote Linux server and react **immediately** when they finish (without `sleep` polling):

`install.ps1` adds [hc-remote-rule.md](hc-remote-rule.md) to your global agent instructions automatically (pass `-SkipHcRule` to opt out). To enable remote handoff:

1. Install `hc` (`herdr-core`) on both your PC and remote server, and enroll the server (`hc machine ls`).
2. Your agent will now run long remote jobs via `hc run --on <host> --bg --outlive-parent ...` and wait on `hc wait` instead of `sleep`-polling.

<details>
<summary><strong>What's included and excluded?</strong></summary>

| Included | Excluded |
| --- | --- |
| `settings.json` (`anthracite`/`cyberpunk`, `font_size: 12`, `confirm_close: "never"`, `pane_headers: "Always"`, `auto_acp: true`, `keep_tui: ["agy"]`, `Ctrl+=`/`-`/`0` zoom, `Ctrl+Shift+A` unbound) | Personal `projects.json` and `kv.json` |
| `plugins/projects-dashboard/` (empty template) | `files.json` folder history |
| `plugins/chat-emphasis/` (8 presets + `Off`) | `host_key_v2`, `account.lock`, `pair_offers` |
| `plugins/material-icons/` (MIT, v5.41.0) | Logs, session transcripts, server IPs, local paths |
| `defaults/`, `install.ps1`, `hc-remote-rule.md` | Doriterm sync code |

</details>

## License and notices

Released under the [MIT license](LICENSE). Bundled file icon assets under `plugins/material-icons/` come from [vscode-material-icon-theme](https://github.com/material-extensions/vscode-material-icon-theme) (MIT, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)). When [reporting an issue](https://github.com/HSoo-Kim/tern-kit/issues), include your Tern version and steps to reproduce.

*Note: preview screenshots above are illustrative renders using sample project names.*

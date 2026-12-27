<p align="center"><img src="docs/images/icon.png" width="80" alt=""></p>
<h1 align="center">ContextPilot</h1>
<p align="center"><strong>Track context usage across Codex chats from your Mac menu bar.</strong><br>
Get an alert when a turn finishes at or above your threshold.</p>
<p align="center">English · <a href="README.zh-CN.md">简体中文</a> · <a href="#build-from-source">Build from source</a> · <a href="#first-steps">First steps</a> · <a href="#local-data">Local data</a> · <a href="LICENSE">MIT</a></p>

<p align="center">
  <img src="docs/images/demo.gif" width="420" alt="Select Offline Maps, override the project threshold of 80% with 90%, then locate the highlighted chat after a turn ends at 92%.">
  <br><sub>14 seconds. Native views with fictional projects and usage. Pointer and transitions added for clarity.</sub>
</p>

## First steps

ContextPilot is a standalone macOS menu bar app. It opens in English. Click **中文** at the top of the panel for Simplified Chinese, or **English** to switch back. The app remembers your choice on this Mac. Monitoring uses local records, creates no chat or bot and makes no model requests. The app never compacts, pauses or continues a conversation.

1. **Pick chats.** Open **Select chats**. Click a project name to expand it. Check a chat to start immediately, or check a project to follow current and future eligible chats. You can exclude individual chats.
2. **Set a threshold.** The global default is 85%. Under **Monitoring**, click the group label to set a project or workspace rule. Click a chat name to expand its settings and choose **Set separately**. A chat rule takes priority over its group, then the global setting. Choose **Follow project**, **Follow workspace** or **Follow global** to inherit the parent rule again.
3. **Watch for yellow.** A yellow row marks a chat at or above its threshold. When a new turn finishes successfully at that level, a separate alert appears even if the panel is hidden. Choose **View** to locate the chat, or **Dismiss** to close just that alert.

The global switch mutes all alerts while usage keeps updating. Under **Monitoring**, only the checkbox removes a chat. Use **Hide** to put the panel away, the menu bar gauge to bring it back, and **Quit** to stop monitoring.

<details>
<summary>Still images of the picker, inline rules, dark mode and alerts</summary>

| Picker | Chat rule |
| --- | --- |
| <img src="docs/images/select.png" width="350" alt="Follow a project or pick individual chats"> | <img src="docs/images/rule.png" width="350" alt="A 90% override for Offline Maps"> |

| Light | Dark |
| --- | --- |
| <img src="docs/images/panel.png" width="350" alt="Four chats grouped by project"> | <img src="docs/images/dark.png" width="350" alt="Three levels of rules in dark mode"> |

<p align="center"><img src="docs/images/alert.png" width="306" alt="A standalone alert at 92% with a 90% threshold"></p>

| Above the threshold | After choosing View |
| --- | --- |
| <img src="docs/images/pending.png" width="350" alt="A dot marks the yellow row"> | <img src="docs/images/highlight.png" width="350" alt="An arrow identifies the chat"> |

</details>

## Build from source

**Source only.** This repository provides the source and build scripts. It does not distribute a prebuilt app or installer.

**Requirements.** Use macOS 14 or later. You need `/usr/bin/python3` (3.9+ with sqlite3) and `/usr/bin/sandbox-exec`. Some Macs require Xcode Command Line Tools. The sandbox tool is deprecated and may become unavailable. No third-party Python packages are required.

On GitHub, choose **Code → Download ZIP**, extract it and open Terminal in the folder containing `build.sh`. Use a clean source folder and install Xcode Command Line Tools with the Swift compiler and macOS SDK. The tests use temporary homes and fictional records. Only the last command launches the app and reads the current account’s local records.

```sh
/usr/bin/python3 -I -B test.py
sh build.sh
open build/ContextPilot.app
```

Copies under one account share preferences and a run lock. Quit an existing copy first. The app has an ad hoc signature, with no Developer ID signature or Apple notarization. If macOS blocks it, keep your security settings in place.

**Optional local DMG.** To build for both Apple Silicon and Intel, use a second clean source folder. The scripts write the app and disk image to `build/` and print the image’s SHA-256. See the [installation notes](docs/Install.txt).

```sh
sh build.sh universal
sh package.sh
```

## Understanding usage

- **What does the percentage measure?** Every three seconds or so, the app checks the latest valid sample. It divides `last_token_usage.total_tokens` by `model_context_window`. Billing limits are separate.
- **Why is a chat disabled?** Some desktop catalog entries have a title but no matching local record. You can see these entries, but you cannot monitor them. The app does not estimate missing usage. Project membership comes from local project and directory metadata and may differ from the client sidebar.
- **Why is usage unknown?** A new turn or compaction may still be waiting for a sample. Missing files or format changes can also cause gaps. The parser skips event lines larger than 1 MiB.
- **Why is a row yellow without a popup?** A row can reflect the last valid sample. Startup establishes a silent baseline. Check the global switch and local mute settings. Only a new successful completion with a qualifying sample queues an alert. Interrupted or failed turns and compaction without a fresh sample stay silent. Alerts may be grouped.

## Local data

- To populate the picker, the app reads title, project and time metadata for candidate chats, including unselected entries, from `session_index.jsonl`, `state_5.sqlite` and `sqlite/codex.db` under `~/.codex/`.
- The app scans session files only for selected chats and chats followed through projects. The parser extracts event type, status, time, token count and window size from the JSONL stream in `sessions/`. It skips message bodies and tool argument values. The helper runs under a sandbox that denies networking and writes to `~/.codex`.
- Language, relative record paths, identifiers and alert rules live in `~/Library/Application Support/ContextPilot/progress.json`. The app may import earlier settings from a temporary directory on first use. Existing notes are preserved. Keep these files private. **Titles can include prompt excerpts** and appear in the panel and alerts when sharing your screen.

ContextPilot runs independently of the Codex client. [MIT license](LICENSE).

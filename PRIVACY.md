# What LobsterOne for Mac does with your data

This page describes the Mac app in this repository, as the code stands. The LobsterOne service and website are covered by the [privacy policy at lobsterone.ai](https://lobsterone.ai/privacy/). If the two ever disagree about the app, the code is the truth, and we want to hear about it: **privacy@lobsterone.ai**.

## What leaves your Mac

### To LobsterOne

Sent over HTTPS to `ingest.lobsterone.ai`, `api.lobsterone.ai` and `auth.lobsterone.ai`, tagged with this Mac's LobsterOne API key.

**Claude Code sessions.** Every minute while you're active (every five when idle), the app reads new lines in `~/.claude/projects/` and sends, per session:

- session ID, parent session ID and whether it's a subagent
- the project folder name, with the `/Users/<you>/` part removed
- start time, session title and git branch
- what started the session, as Claude Code records it: the terminal, the desktop app, or another tool such as T3 Code
- token counts by type and by model, message counts, subagent counts
- **the first 500 characters of the session's first prompt**
- counts of tool calls, tool errors, files changed, plan-mode and normal turns
- for each tool call: the tool's name, whether it failed, when it ran, and **the file path it read or edited** (Read, Write, Edit), the search pattern (Glob) or the folder searched (Grep)

These let you track your usage per project and per client. The folder name groups sessions by project, and your tag rules use it to file them under a client. The first prompt and the file paths show you which project or client a session was for. Only you see them; team admins see totals per person.

You can turn off the prompt opening, the title and the file paths in **Settings → Tools → What Claude Code sends**. With it off, the app still sends usage numbers, the project folder and the git branch. Turning it off applies from then on; it doesn't delete what was already sent.

The rest of the conversation is not sent: later prompts, Claude's replies, file contents and command output.

**Claude Code telemetry.** During setup the app adds Claude Code's own OpenTelemetry settings to `~/.claude/settings.json`, so Claude Code sends its usage metrics and events to `ingest.lobsterone.ai`. What goes is decided by Claude Code and described in its monitoring documentation. The app doesn't turn on `OTEL_LOG_USER_PROMPTS`, so Claude Code leaves prompt text out. From those events LobsterOne shows you what your usage went on: effort level, subagent, skill and MCP server names.

**Lines in Claude Code's commits.** Claude Code's own line count misses files it writes through the shell. Every five minutes the app reads git's record of commits made on this Mac in the repositories your Claude Code sessions ran in, and counts the lines in commits signed with Claude's co-author line, leaving out lockfiles, build output and data files. It sends the time of each commit and the lines added and removed. Repository names, file names, commit messages and code stay on your Mac. Git is run as described under Worktrees below, and commits in folders macOS guards (Desktop, Documents, Downloads, iCloud Drive and external disks) are counted only after you say yes to that on the Leaderboard page, from the start of that day. That yes is separate from the clean-up's, which sends nothing.

**Claude Code cloud sessions.** Only if you set up "Claude Code in the cloud": sessions in that cloud environment send the same telemetry. If you also switch on "Include the repository name", each one carries its repository's owner, name and web address, so it can be filed under a project. Only you see it. The setting is off until you turn it on, and it lives in your cloud environment's variables, so remove `OTEL_METRICS_INCLUDE_REPOSITORY` there to stop it.

**Codex.** The app reads `~/.codex/sessions/` and sends token counts by model, lines added and removed (counted on your Mac from completed patches), your Codex rate-limit percentages, reset times and plan type, and the name of the program that ran Codex (Codex itself, or another tool such as T3 Code), as the session file records it. It also sets Codex's own OpenTelemetry log export to `ingest.lobsterone.ai` in `~/.codex/config.toml`, with `log_user_prompt = false` and traces off. Which events go is decided by Codex.

**Mistral Vibe.** The app reads the `meta.json` of each session in Vibe's session log folder (`~/.vibe/logs/session/`, or `save_dir` in `~/.vibe/config.toml`) and sends token counts by model. For sessions saved before Vibe 3.0 it also sends their cost and lines added and removed, counted on your Mac from their `messages.jsonl`.

**Claude subscription usage.** Your five-hour and seven-day usage percentages, Sonnet and Opus percentages, extra credits used, monthly limit, subscription type and rate-limit tier (see "To Anthropic" below).

**Notifications.** If you allow notifications: Apple's push token for this Mac and your time zone, so alerts can hold off during your night.

**Your account.** Signing in uses `auth.lobsterone.ai` (email or GitHub). The app then creates, lists and revokes API keys for this Mac, and fetches your quota, notifications and the daily leaderboard. It also fetches a policy from LobsterOne that can tell the app to pause uploads, for example when this version is too old. If you began with a focused download, such as the screensaver's, the app says which one, so we know which of them people sign up from.

### To Anthropic

To show your real Claude subscription usage, the app calls `api.anthropic.com/api/oauth/usage` with the sign-in token Claude Code already saved on your Mac. It reads that token from `~/.claude/.credentials.json` or, if that file doesn't exist, from the Keychain item Claude Code created, using `/usr/bin/security`. **macOS doesn't ask you first, and neither does the app.** The token goes only to Anthropic, never to LobsterOne. When the token has expired, the app runs `claude -p /usage` so Claude Code refreshes it itself.

### To AWS

Only if you set up AWS costs. The app calls AWS Cost Explorer, Organizations and STS directly, signing the requests with your AWS credentials, which come from `~/.aws/` or keys you paste into the app (kept in your Keychain). The figures stay on your Mac. Nothing about your AWS account is sent to LobsterOne.

For profiles that sign in through AWS SSO, the app can start `aws sso login` for you. It does so only when you click Sign in, never in the background; the AWS CLI then opens your browser and you approve there. While a sign-in is needed, the app watches `~/.aws/sso/cache` for changes, so it can tell when you have signed in and read the missing costs. It only learns that the folder changed: it does not open the token files in it.

### To GitHub

Only if you switch on GitHub Actions usage in Settings. The app runs the GitHub CLI you are already signed in to (`gh api`) to read, for each organization you own or manage billing for: its Actions usage this month and last, its Actions budget, its plan and the names of its public repositories. It only reads; it never sees or stores your GitHub token. The figures stay on your Mac, and nothing about your GitHub account is sent to LobsterOne.

### To check for updates

Once an hour the app fetches `releases.lobsterone.ai/mac/appcast.xml` to look for a new version. It doesn't send a system profile.

## What stays on your Mac

- **Dictation.** Audio and text are handled by Apple's on-device speech model. Nothing is recorded or sent.
- **Keys and tokens.** Your LobsterOne API key, sign-in tokens and any pasted AWS keys are kept in your login Keychain under `com.lobsterone.mac`.
- **AWS cost figures** and **GitHub Actions figures**, as above.
- **The debug log** keeps its last 300 lines in memory for Settings → About → Diagnostics, and writes every line to `~/Library/Logs/LobsterOne/debug.log` (up to about 6 MB across three rotating files) so older problems can still be traced. It records what the app fetched and whether it worked, never whole tokens or keys: anything that looks like one is replaced with `[redacted]` before it is written. Nothing in it is sent anywhere unless you copy it out yourself.
- **Folders macOS guards.** The app does not look in Desktop, Documents, Downloads, iCloud Drive or external disks until you agree, for each of two uses: listing leftovers, in Clean up, which sends nothing; and counting lines in Claude's commits, on the Leaderboard page, which sends their times and line totals. macOS also asks you itself, once per folder. Until then, and for any folder you refuse, repositories there are left out. You can change your answer in System Settings → Privacy & Security → Files and Folders.
- **Worktrees.** To list the checkouts agents left in `.claude/worktrees`, the app takes the folders your Claude Code sessions ran in from `~/.claude/projects/`, then runs `git` there to see whether each worktree has unsaved files or files git ignores, and whether its branch is already in the main branch. It lists the same for worktrees of those repositories that Paseo, Orca or T3 Code keep in their own folders (`~/.paseo/worktrees`, `~/orca/workspaces`, `~/.t3/worktrees`); a tool set up to keep them elsewhere is not followed. Nothing is fetched and nothing is sent. Git is run with hooks and `core.fsmonitor` switched off, and not at all in a repository whose own config names a program git would run (a filter, a diff or merge driver).
- **Disk.** To show what coding agents have left behind, the app reads names, dates and sizes in Claude Code's scratch folders (`/private/tmp/claude-<your user id>/`), its installed versions (`~/.local/share/claude/versions` and `~/Library/Application Support/Claude/claude-code`), Xcode's build folders (`~/Library/Developer/Xcode/DerivedData`, only each folder's record of which project it was for), the tools npx has kept (`~/.npm/_npx`), and the size of `~/.claude/projects`. It reads a session's title from its transcript to name its scratch folder, and the list of running programs and their command lines to see which version or tool is in use. None of it is sent.
- **Awake.** To know whether an agent is still working, the app reads the session logs of Claude Code (`~/.claude/projects/`) and Codex (`~/.codex/sessions/`) as they are written. It takes from them when a turn starts and ends, when tokens land, which tool is running and the name of the folder the session is in; it does not keep or send prompts, replies or tool output. It also reads which apps have asked macOS not to sleep, the battery level, whether the Mac is on power or running hot, and whether Claude, Claude Code or Codex is running. While a rule you switched on applies, it asks macOS not to sleep when idle; the display still sleeps, and a closed lid still puts the Mac to sleep. A log of when it held the Mac awake and why is kept in `~/Library/Application Support/LobsterOne/awake-log.json`. None of it is sent.
- **Desktop widgets.** While you have a LobsterOne widget on your desktop and are signed in, the app asks LobsterOne every five minutes for what that widget shows: today's race and the week of the people you follow, who is coding now, your latest kudos, or a recent post. It keeps the answer and small copies of those people's profile photos, fetched from the address on each profile, in `~/Library/Group Containers/7W5LRA7TSX.com.lobsterone.mac/Widgets/`, which only LobsterOne's app and widgets may open. The widgets themselves are sandboxed, hold no sign-in and make no network calls. Kudos given from a widget are sent by the app. With no widget placed, none of this happens. Signing out deletes the folder's contents.
- **The scan cache** in `~/Library/Caches/LobsterOne/`. It records how far each session file has been read, so lines aren't sent twice, and which commits were counted: their hashes, times, line totals and author email, and the paths of their repositories.

## What the app changes on your Mac

Each file it edits gets a `.lobsterone-backup` copy first, where noted.

| File | What it writes | When |
|------|----------------|------|
| `~/.claude/settings.json` (backup) | Claude Code telemetry settings, including your LobsterOne API key in plain text. Sound-cue hooks that run `afplay` | Setup, and when you turn on sounds |
| `~/.codex/config.toml` | An `[otel]` section with your API key | Setup, if Codex is installed |
| `~/.codex/hooks.json` (backup), `~/.vibe/hooks.toml` (backup) | Sound-cue hooks that run `afplay` | When you turn on sounds |
| `~/.lobsterone/config.json` | A copy of the telemetry settings, used to repair them | Setup |
| `~/.claude/agents/` and `~/.claude/agent-memory/` | Agent files for crew you hire. Only files the app wrote are ever changed or removed | When you hire or let go of crew |
| `.claude/worktrees/` in your repositories, and worktrees of those repositories in `~/.paseo/worktrees`, `~/orca/workspaces` and `~/.t3/worktrees` | Removes a worktree folder with `git worktree remove`, never with `--force`, so git refuses one that has unsaved files. Git deletes ignored files without refusing, so the app looks for those itself: a worktree with one that no install or build brings back (a `.env`, a local database) is only removed on its own, after the app has named the files. An untracked `node_modules`, or a Python virtual environment named `.venv` or `venv`, in it is deleted first. The branch is kept, and a worktree whose commits are on no branch or tag is left alone | When you press Remove or Clear in the Disk window. If you turn on "Remove merged worktrees automatically", also without asking, for worktrees in `.claude/worktrees/` already merged, without such ignored files, and not used for the days you chose; another tool's worktrees are never removed without asking |
| `/private/tmp/claude-<your user id>/` | Deletes the scratch folder of a session that has not written for a day, unless there is a git checkout in it | Only when you press Clear in the Disk window |
| `~/.local/share/claude/versions`, `~/Library/Application Support/Claude/claude-code` | Deletes a version of Claude Code that is not the current one, not the newest, and not running | Only when you press Clear in the Disk window |
| `~/Library/Developer/Xcode/DerivedData` | Deletes a build folder whose project is no longer on disk | Only when you press Clear in the Disk window |
| `~/.npm/_npx` | Deletes a tool npx fetched that has not been used for 30 days and is not running | Only when you press Clear in the Disk window |
| A folder in `.claude/worktrees/` that git does not list | Moved to the Trash, not deleted | Only when you press Trash on it in the Disk window |
| `.claude/settings.local.json` in a repository, and a line in its `.git/info/exclude` if git would otherwise show that file as new | Claude Code's `worktree.symlinkDirectories`, so new worktrees link to the main checkout's `node_modules` or virtual environment | Only when you press Share in the Disk window; Stop takes it out again |
| Scratch folders, old versions, build folders and npx tools, as above | The same deletions, without asking each time | Only for a kind whose "automatically" switch you have turned on, and only what that page already marks as safe and has not been used for the days you chose. Every switch is off until you turn it on |
| `~/Library/Application Support/LobsterOne/ClaudeCode/` | The LobsterOne mod for Claude Code (the band above the prompt), installed into Claude Code at user scope with its own `claude plugin` commands. It reads your project's name, logo and colours on your Mac to draw the band and sends nothing. Removing it uninstalls the plugin and deletes the folder | When you add the mod (Settings → Tools, or the setup guide) |
| `~/.zshrc`, `~/.bashrc`, `~/.zprofile`, `~/.bash_profile` | Comments out old telemetry lines | Only when you choose that fix in Diagnostics |

## Stopping it

- **Turn off "Session openings and file paths"** (Settings → Tools) to keep the prompt opening, session title and file paths on your Mac while still tracking usage.
- **Disconnect a tool** (Settings → Tools) to stop its uploads and take LobsterOne's telemetry settings out of it. For Claude Code, the session upload stops within a minute and stays stopped until you connect it again.
- **Sign out** (Settings, or the menu) stops every upload, revokes this Mac's API keys (the app's own and each connected tool's), ends the sign-in session, and offers to remove the telemetry settings from Claude Code, Codex and Mistral Vibe.
- **Deleting your account** on the web doesn't change files on your Mac by itself. If the app is still running, it asks you to sign in again. Close that sign-in and the app takes its telemetry settings out of Claude Code, Codex and Mistral Vibe. If you already deleted the app, remove the settings yourself, as described under Quitting.
- **Quitting** stops the app's own uploads. Claude Code and Codex keep sending their telemetry until those settings are removed, which signing out offers to do. You can also delete the `OTEL_*` and `CLAUDE_CODE_ENABLE_TELEMETRY` keys yourself, and the `[otel]` section in `~/.codex/config.toml`.
- **To delete what has been sent**, email privacy@lobsterone.ai. Session details, including first prompts and file paths, are kept until you ask.

## Checking for yourself

All of this can be confirmed in the source. The places to look:

- `Sources/LobsterOne/Services/ClaudeSessionScanner.swift` (what is sent, and when), `ClaudeSessionStore.swift` (what is read) and `Models/ClaudeScannerModels.swift`: Claude Code sessions
- `Services/CodexSessionScanner.swift`, `Services/MistralVibeSessionScanner.swift`: Codex and Mistral Vibe
- `Services/CommitLineScanner.swift` (what is sent), `Services/CommitLineCounter.swift` and `Models/CommitLines.swift` (what is read): lines in commits
- `Services/ConfigService.swift`: the telemetry settings written to each tool
- `Services/APIClient.swift`, `Services/AuthService.swift`: everything else sent to LobsterOne
- `Services/AnthropicAPIClient.swift`, `Services/ClaudeCredentialService.swift`: the Anthropic call and the token it uses
- `AWS/`: the AWS calls; `AWS/AWSSignInWatcher.swift` and `signInToFailed` in `Services/AWSCostService.swift`: the sign-in
- `Costs/ActionsFetcher.swift`: the GitHub reads

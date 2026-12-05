# LobsterOne

Shows your LobsterOne usage inside Orca. The status bar gives the share of your current 5-hour window that is spent. A panel in the right sidebar shows today's tokens, your pace in tokens a minute, the last seven days, and, when more than one tool is connected, each tool's share of today.

## How it works

The LobsterOne Mac app keeps a small file of these figures on the Mac it runs on. This plugin's worker reads that file about once a minute, updates the status bar item and tells the open panel when the figures change.

## Installing

The LobsterOne Mac app carries this plugin and installs it from Settings, under Tools.

## Setup

- Orca must run on a Mac that has the LobsterOne app installed and signed in. Get the app at https://lobsterone.ai.
- Without the app, the panel says so and shows no figures.
- Orca 1.4.274 or later.

## What it reads and sends

- It reads one file: `~/Library/Application Support/LobsterOne/screensaver.json`.
- It makes no network calls and needs no LobsterOne login or key.
- It asks Orca for no capabilities. Orca still asks you to approve it, because the worker is its own Node code running with your account's access; that is what lets it read the file.
- The leaderboard that file can hold is not read, so other people's names stay out of Orca.

## Limits

- It shows what the Mac app last wrote. If the app is closed, the panel says the figures are old.
- Pressing the status bar item does nothing: a plugin cannot open its own panel from there without asking for the right to run Orca's commands, which this one does not ask for.
- It has no settings.

## Working on it

There is no build step and there are no packages. Orca's own command line checks it:

- `orca plugin test .` runs the tests in `src`.
- `orca plugin check .` draws the panel once for each state in `src/panel.check.ts`.
- `npx -p typescript tsc -p .` type-checks, after `orca plugin types .` has written the typings.

# LobsterOne

Shows your LobsterOne usage inside Paseo. A row in the sidebar gives the share of your current 5-hour window that is spent. It opens a screen with today's tokens, your pace in tokens a minute, the last seven days, and, when more than one tool is connected, each tool's share of today.

## How it works

The LobsterOne Mac app keeps a small file of these figures on the Mac it runs on. This plugin reads that file on the daemon's machine and shows it in every Paseo client connected to that daemon, your phone included. The figures refresh about once a minute.

## Installing

The LobsterOne Mac app carries this plugin and installs it from Settings, under Tools.

## Setup

- The daemon must run on a Mac that has the LobsterOne app installed and signed in. Get the app at https://lobsterone.ai.
- On a daemon without the app, such as a Linux server, the screen says so and shows no figures.
- Paseo 0.19.1 or later.

## What it reads and sends

- It reads one file: `~/Library/Application Support/LobsterOne/screensaver.json`.
- It makes no network calls and needs no LobsterOne login or key.
- The figures go only to Paseo clients connected to your daemon.
- The leaderboard that file can hold is not read, so other people's names stay on the Mac.

## Limits

- It shows what the Mac app last wrote. If the app is closed, the screen says how old the figures are.
- It has no settings.

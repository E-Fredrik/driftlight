# Driftlight Tools

A modified build of [Vorssaint](https://github.com/vorssaint/vorssaint-utils) 3.4.7, copyright 2026 Vorssaint, GPL-3.0-or-later (see `LICENSE`). Not an official release.

- `build.sh` downloads the source into `upstream/` at a fixed commit, copies it to `work/`, changes the copy and builds it.
- `patch.py` holds every edit. Each must match exactly, so a new version that moved something stops the build.
- `DriftlightHost.swift` ties the tools to Driftlight: one settings window, the panel under the menu bar numbers, starting and ending together.
- `icons.swift` draws a plain icon, because the licence does not cover Vorssaint's name and logo.

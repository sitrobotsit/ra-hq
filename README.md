# Ra HQ

Ra's personal planning dashboard as a native Mac app: week list, day list, progress gauges, practice grid, backlog, a "For Claude" list, and your Mac Calendar alongside.

The app is a small Swift shell around `Resources/index.html` (the same page that runs inside Claude). A shim (`Resources/shim.js`) gives the page its storage and calendar:

- **Data** is saved in `data/state.json` inside this folder when you build with `./build.sh` (see `DATA.md`; the previous save is kept as `state.backup.json`). The app reloads if the file is edited by something else.
- **Calendar** comes straight from the Mac Calendar app via EventKit, so every calendar you have in it shows up. The first launch asks for Calendar access.

## Get the app

- **Download:** the *Build Mac app* workflow publishes `RaHQ.zip` to the `latest` release on every push to `main`. Unzip it and drag `Ra HQ.app` to Applications. It isn't notarised, so the first time right-click it and choose **Open** (or run `xattr -cr "/Applications/Ra HQ.app"`).
- **Build it yourself** (no Gatekeeper prompt): `./build.sh` on a Mac with Xcode or the Command Line Tools, then open `build/Ra HQ.app`.

## Moving your data over from the Claude version

The Claude version keeps its data inside Claude, so it doesn't carry over by itself. Ask Claude to export your `hq/state` data and drop it into `state.json`.

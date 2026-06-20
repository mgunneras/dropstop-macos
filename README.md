# DropStop

A tiny macOS menu bar app whose only job is to **enable / disable the `awdl0` interface**
(the Apple Wireless Direct Link used by AirDrop & AirPlay). Disabling it can help with
Wi‑Fi stutter / latency spikes on some Macs.

- Lives in the status bar, no Dock icon, no window.
- Icon is an AirDrop glyph; it gets a slash through it when `awdl0` is **down (disabled)**.
- Click it to see current status and toggle.

## Menu

- `awdl0: UP (active)` / `awdl0: DOWN (disabled)` — live status (re-read each time you open the menu)
- `Disable awdl0` / `Enable awdl0` — the toggle (label flips with state)
- `Quit DropStop`

When you toggle, macOS shows the standard admin password dialog — that's the app running
`ifconfig awdl0 down`/`up` as root. No setup, no config files.

## Skip the password (optional)

Tired of typing your password on every toggle? The menu has a one-time setup:

- **Set up passwordless toggling…** — prompts for your admin password *once*, then toggles
  are silent from then on.
- **Remove passwordless toggling…** — undoes it (back to a prompt each toggle).

Under the hood this writes `/etc/sudoers.d/dropstop` (mode `0440`, root-owned) allowing your
user to run **only** these two exact commands without a password:

```
/sbin/ifconfig awdl0 down
/sbin/ifconfig awdl0 up
```

The file is validated with `visudo` before being installed, so it can never break `sudo`.
If it isn't set up (or you removed it), the app just falls back to the normal password
prompt — it always works either way.

**Security note:** with the rule installed, any process running as your user could also run
those two exact `ifconfig awdl0 up/down` commands without a password. The impact is limited
to toggling awdl0. To remove it manually: `sudo rm /etc/sudoers.d/dropstop`.

## Build & run

Requires the Xcode command line tools (`xcode-select --install`).

```sh
./build.sh
open DropStop.app
```

## Send it to a friend

1. Zip the app: `zip -r DropStop.zip DropStop.app`
2. They unzip it anywhere (e.g. `/Applications`).
3. First launch only: **right‑click the app → Open → Open** (it's unsigned, so Gatekeeper
   warns once). After that it opens normally.
4. They'll type their own admin password each time they toggle — or run **Set up
   passwordless toggling…** once to skip it (see below).

To launch automatically at login: System Settings → General → Login Items → add `DropStop.app`.

## Notes

- **macOS often re-enables `awdl0` on its own** after a while, or when AirDrop/AirPlay/Handoff
  activity happens. "Down" may not stick forever — that's macOS, not a bug.
- DropStop watches the interface live: it subscribes to SystemConfiguration events for `awdl0`
  (so the icon flips the moment macOS changes it) and also re-checks every 60s as a backstop.
  The menu bar icon always reflects the true current state.
- No Apple Developer account / App Store / notarization involved, by design.

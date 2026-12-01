# mousemaster

A macOS user-space driver that turns a Thrustmaster **AVA Base** (VID `0x044F`, PID `0x0415`) into a pointing-stick mouse, in the style of the HHKB Studio / ThinkPad TrackPoint.

## Mapping

> **Note:** this mapping is set up for the **F/A-18C Hornet grip** on the AVA Base. Other grips may report different button numbers, so the controls may not line up. Run `mousemaster -v` to see what your grip sends and remap the `button*` keys in the config.

| Input (HID button) | Action |
|---|---|
| Stick | Cursor: radial threshold, fine curve, accelerates to max speed at 75% deflection |
| Lever (4), held | Stick scrolls instead (natural direction) |
| Light trigger (1) | Left click / drag |
| Deep trigger (6) | Double click |
| Missile (2) | Right click |
| 5 | Media play/pause |
| 4-way #1 (15 up, 16 right, 17 down, 18 left) | Nudge cursor 5 pt, repeats on hold |
| 4-way #2 (7 up, 8 right, 9 down, 10 left) | Arrow keys (keeps held keyboard modifiers) |
| 4-way #2 press (14) | Middle click |
| 13 / 11 | Mouse 4 (back) / Mouse 5 (forward) |
| 8-way hat | Unmapped, available as its own input (`Hat.swift`) |

## Install

```sh
swift build -c release
.build/release/mousemaster install
```

This installs `~/Applications/mousemaster.app` (background app, no Dock icon) and a LaunchAgent that starts it at login. It signs the app with your Apple Development identity if you have one, so the permission survives rebuilds.

Grant permission in **System Settings › Privacy & Security › Device Control and Data Access** (called **Accessibility** before macOS 27). The driver restarts itself once allowed.

`mousemaster uninstall` removes it. Logs go to `~/Library/Logs/mousemaster.log`.

## Configuration

Optional `~/.config/mousemaster/config.json`; any key overrides its default. `mousemaster config` prints all settings. Example:

```json
{ "threshold": 0.08, "maxSpeed": 6000, "scrollScale": 0.5 }
```

Restart after editing: `launchctl kickstart -k gui/$(id -u)/com.themrsung.mousemaster`.

`mousemaster -v` logs every HID value, useful for finding button numbers.

## App override protocol

Apps that want the raw stick (games, flight sims) can take it over. Connect to the Unix socket
`~/Library/Application Support/mousemaster/stick.sock` and exchange newline-delimited JSON:

```
→ {"type":"hello","protocol":1,"app":"myapp","override":true,"whileFrontmost":true}
← {"type":"welcome","protocol":1,"server":"mousemaster","version":"0.2"}
← {"type":"state","seq":1,"connected":true,"active":true,"x":0.0,"y":0.0,"buttons":[],"hat":null}
→ {"type":"release"}   /   {"type":"claim"}
```

While an override is active, mousemaster stops mapping the stick to the cursor, clicks and keys and only streams `state` messages (on every change). With `whileFrontmost` (default) the override applies only while that app is frontmost, so switching away gives the cursor back. `release` / `claim` pause and resume it (e.g. for a pause menu); closing the socket ends it.

`x`, `y` are −1…1 (+x right, +y toward you); `buttons` lists held HID button numbers; `hat` is 0 (up) clockwise to 7, or null. `active` says whether the override is in effect right now. See `Override.swift`.

## License

[CC0 1.0](LICENSE): public domain.

# mwm

A small macOS utility for moving and resizing windows by dragging anywhere
inside them.

- Left Option + left-drag moves a window.
- Left Option + right-drag resizes a window from the nearest corner.

## Install

Download `mwm-v0.1.0-macos-arm64.zip` from the
[latest release](https://github.com/saiashirwad/mwm/releases/latest), unzip it,
and move `mwm.app` to `~/Applications`.

To build from source instead:

```sh
./scripts/install.sh
```

Open the installed app:

```sh
open ~/Applications/mwm.app
```

The first launch requests the permissions mwm needs. Add `mwm.app` under both:

1. **System Settings > Privacy & Security > Accessibility**
2. **System Settings > Privacy & Security > Input Monitoring**

Quit and reopen mwm after granting them:

```sh
pkill -x mwm || true
open ~/Applications/mwm.app
```

## Start at login

1. Open **System Settings > General > Login Items & Extensions**.
2. Under **Open at Login**, click `+`.
3. Select `~/Applications/mwm.app`.

The app has no Dock icon or windows. To confirm it is running:

```sh
pgrep -fl mwm
```

## Update

Pull the new source and rerun:

```sh
./scripts/install.sh
pkill -x mwm || true
open ~/Applications/mwm.app
```

Because this personal build uses ad-hoc signing, macOS may ask you to re-enable
Accessibility or Input Monitoring after the executable changes.

## Remove

Remove mwm from **Open at Login**, stop it, and delete the app:

```sh
pkill -x mwm || true
rm -r ~/Applications/mwm.app
```

You can also remove its Accessibility and Input Monitoring entries from System
Settings.

## Development

Run without installing:

```sh
swift run -c release mwm
```

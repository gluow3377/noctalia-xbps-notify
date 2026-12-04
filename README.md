# XBPS Update Notifier for Noctalia

XBPS Update Notifier is a [Noctalia](https://github.com/noctalia-dev/noctalia)
plugin that tells you when your Void Linux system can be updated. It asks XBPS
for pending updates in the background, shows their number in the bar, lists
them with old and new versions in a panel, sends a notification when new
updates appear, and starts the upgrade in a terminal with one click.

![XBPS Update Notifier](xbps-notify/thumbnail.webp)

_The picture is an illustration, not a screenshot._

## Plugin

| Field | Value |
| --- | --- |
| ID | `gluow3377/xbps-notify` |
| Entries | Service: `service`; bar widget: `widget`; panel: `panel`; shortcut: `shortcut` |

## Requirements

- Noctalia 5.0.0-beta.9 or newer (plugin API 26).
- Void Linux with `xbps-install` and `xbps-query` (the `xbps` package) on
  `PATH`.
- One of `sudo`, `doas` or `pkexec` to run the upgrade. They are tried in that
  order unless you pick one in the settings; `pkexec` needs a running polkit
  agent.
- A terminal emulator for the upgrade: `$TERMINAL`, or the first one Noctalia
  finds on `PATH` (ghostty, kitty, alacritty, foot, ...).

Checking for updates needs neither root nor a terminal.

## Install

Add this repository as a plugin source and enable the plugin:

```sh
noctalia msg plugins source add xbps-notify git https://github.com/gluow3377/noctalia-xbps-notify
noctalia msg plugins enable gluow3377/xbps-notify
```

The same can be done in the settings window:
**Settings → Plugins → Sources → Add Source**, kind **Git**, location
`https://github.com/gluow3377/noctalia-xbps-notify`. Then open
**Browse Plugins**, pick **XBPS Update Notifier** and click
**Add to Noctalia**.

Noctalia updates its git sources at startup and every 6 hours by default
(`[plugins].auto_update`). To update right away:

```sh
noctalia msg plugins update xbps-notify
```

To install by hand instead, copy the plugin directory into Noctalia's local
plugin directory and enable it:

```sh
git clone https://github.com/gluow3377/noctalia-xbps-notify
mkdir -p ~/.local/share/noctalia/plugins
cp -r noctalia-xbps-notify/xbps-notify ~/.local/share/noctalia/plugins/xbps-notify
noctalia msg plugins enable gluow3377/xbps-notify
```

## Usage

Enable the plugin, then add the **XBPS Update Notifier** widget under
**Settings → Bar → Add Widget**. The first check runs within half a minute
after Noctalia starts, then every hour by default.

The `widget` bar widget shows a package glyph with the number of pending
updates, in the accent color while there is something to update. Its tooltip
lists the first packages with their old and new versions, the download size and
the time of the last check. When a check fails, the tooltip says why.

| Action | Where | Effect |
| --- | --- | --- |
| Left click | Bar widget | Open or close the update panel |
| Right click | Bar widget | Check now and report the result in a notification |
| Middle click | Bar widget | Open the widget settings |
| Click | Control-center tile | Open or close the update panel |
| Right click | Control-center tile | Check now and report the result in a notification |
| Refresh button | Panel | Check now |
| Settings button | Panel | Open the plugin settings |
| **Update system** | Panel | Open a terminal running the upgrade |

The `panel` lists every pending update with its installed and new version, the
package description and the download size, plus the other entries of the same
transaction (new dependencies, removals) and the number of held and ignored
packages. Toggle it from a shell or a keybind:

```sh
noctalia msg panel-toggle gluow3377/xbps-notify:panel
```

For example, in Niri:

```kdl
binds {
    Mod+U { spawn "noctalia" "msg" "panel-toggle" "gluow3377/xbps-notify:panel"; }
}
```

In Hyprland:

```conf
bind = $mainMod, U, exec, noctalia msg panel-toggle gluow3377/xbps-notify:panel
```

The `shortcut` control-center tile shows the same count and is highlighted
while updates are pending. Add it under
**Settings → Control Center → Home Shortcuts**.

**Update system** runs `sudo xbps-install -Su` (or `doas` / `pkexec`) in a
terminal, so you can enter the password and confirm the transaction. The window
stays open until you press Enter, and the plugin checks again as soon as the
upgrade ends.

## Settings

### Plugin

Open them with the gear on the plugin's row under **Settings → Plugins**, or
with the settings button in the panel.

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `check_interval` | `int` | `60` | **Check interval (minutes).** Minutes between checks, from `0` to `1440`. `0` checks only at startup, on request and after packages change. |
| `sync_repos` | `bool` | `true` | **Fetch a fresh repository index.** Download the repository index into memory on every check (`xbps-install -M`, a few MiB per repository). When off, only the local cache is read, which is as fresh as the last `xbps-install -S` run as root. |
| `notify` | `bool` | `true` | **Notify about new updates.** Notify when updates appear that were not announced before. While announced updates are still pending, newer ones are announced at most every 6 hours. |
| `notify_threshold` | `int` | `1` | **Minimum updates for a notification.** Notify only when at least this many updates are pending, from `1` to `500`. Shown while notifications are on. |
| `ignored_packages` | `string_list` | `[]` | **Ignored packages.** Left out of the count and the notifications. `*` wildcards work, e.g. `linux*`. They are still upgraded; use `xbps-pkgdb -m hold <pkg>` to keep a package back. |
| `elevation` | `select` | `auto` | **Run the upgrade with.** `auto`, `sudo`, `doas` or `pkexec`. `auto` picks the first of them found on `PATH`. |
| `update_command` | `string` | `""` | **Custom upgrade command.** Advanced. Replaces the built-in upgrade command; runs with `sh` in a terminal. |

### Bar widget

Edited in the widget's own settings (middle click on the widget).

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `glyph` | `glyph` | `package` | **Icon.** The glyph shown in the bar. |
| `hide_when_updated` | `bool` | `false` | **Hide when up to date.** Hide the widget while there is nothing to update. It still shows up when a check fails. |

## IPC

```sh
noctalia msg plugin gluow3377/xbps-notify:service all check
noctalia msg plugin gluow3377/xbps-notify:service all update
```

`check` checks now and reports the result in a notification. `update` opens a
terminal running the upgrade, like **Update system** in the panel.

The upgrade terminal sends `check after-update` when the upgrade ends. That
check confirms the upgrade with a notification once nothing is left to update.

## Notes

- **The check.** `xbps-install -Mun` is a dry run of a full system upgrade that
  needs no root. `-M` downloads each repository index into memory (a few MiB
  per repository and check) and writes nothing to disk. A local
  `xbps-query -l` adds the installed versions and descriptions to the list.
- **Upgrades from anywhere.** The plugin checks again shortly after
  `/var/db/xbps/pkgdb-*.plist` changes, so the count drops right after you
  upgrade, however you did it.
- **XBPS first.** While `xbps` itself is outdated, `xbps-install` refuses every
  other update and its dry run lists only `xbps`. The plugin says so, and the
  upgrade command updates `xbps` first and the rest right after.
- **Held packages** (`xbps-pkgdb -m hold`) are not counted; the panel mentions
  them.
- **Notifications.** New updates are announced right away. While announced
  updates are still pending, newer ones (Void publishes updates many times a
  day) are announced at most every 6 hours. A Noctalia restart, e.g. a new
  login, reminds you once.
- **Failed checks.** The last known list stays on screen with the error, and the
  check is retried after 5 minutes, then 10, 20, 40, never less often than the
  check interval. When every repository is unreachable, XBPS still exits with
  success and an empty plan, so the plugin treats that as a failed check, never
  as "up to date". When XBPS prints a plan but reports a problem too (one mirror
  unreachable, not enough disk space), the list is shown with a warning. A check
  that has not come back after 2.5 minutes is abandoned, and checking carries
  on.
- **Processes, files and network.** The plugin starts `xbps-install` and
  `xbps-query`, and for the upgrade a terminal running `sh -lc` with the
  upgrade command followed by
  `noctalia msg plugin gluow3377/xbps-notify:service all check after-update`.
  It reads `/var/db/xbps`, writes no files and makes no network requests of its
  own; only XBPS contacts the repository mirrors.

## Development

- `xbps-notify/` is the plugin: `plugin.toml`, the Luau entries, the
  translations, the README shown in the Noctalia plugin store, the thumbnail
  and a copy of the license. Noctalia installs only this directory.
- `catalog.toml` is the catalog Noctalia reads when this repository is added as
  a plugin source. It repeats the metadata of `xbps-notify/plugin.toml`.
- The version follows `MAJOR.MINOR.PATCH` and is set in both
  `xbps-notify/plugin.toml` and `catalog.toml`. Noctalia offers an update when
  the version in the catalog differs from the installed one, so every change
  bumps it in both files: PATCH for fixes, MINOR for new features, MAJOR for
  changes that break existing settings or behavior.
- `xbps-notify/README.md` has the same sections as this file, without the
  picture, installation, development and license parts. Keep both in sync.

## License

Released under the [MIT License](LICENSE).

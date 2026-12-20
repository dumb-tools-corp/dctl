# dctl

Unified native V system helper and background service for the `dshell` Quickshell desktop.

## Build & Install

Requires V (`>= 0.5`), `sqlite3`, and `libsystemd`.

```sh
make build      # compile optimized binary (./dctl)
make install    # install ~/.local/bin/dctl + dtheme-host symlink
make check      # type-check all modules + enforce <= 251 lines/file
make fmt        # format all V sources
```

## Service

`dctl` runs background desktop daemons (`screensaver-bridge`, `automount`) in a single low-memory process with a Unix control socket (`$XDG_RUNTIME_DIR/dctl.sock`):

```sh
dctl service start      # enable & start dctl.service (systemd --user)
dctl service stop       # stop the service
dctl service restart    # restart the service
dctl service status     # print JSON status (running, pid, systemd, socket)
dctl service run        # run in foreground (alias: dctl serve)
```

## Subcommands

| Group | Commands |
| --- | --- |
| **Core** | `atomic-write`, `clipboard-folders`, `battery-limit`, `graceful-sleep`, `nightlight`, `annotate-ops`, `tail-jsonl`, `folder-peek` |
| **System & Network** | `dsearch-settings`, `fetch-stocks`, `battery-history`, `wifi-qr`, `hotspot-ctl` |
| **Media & Capture** | `list-wallpapers`, `wallpaper-contrast`, `annotate-image`, `scroll-capture`, `capture-prep`, `sample-color` |
| **Document Preview** | `doc-preview file <path>`, `doc-preview list <dir>`, `thumbnail <path>... [--scale N]` (persistent cache in `$XDG_CACHE_HOME/dshell/thumbs`; PDF, HTML, notes, videos, `.webp`/`.avif` transcoding) |
| **Widget Platform** | `widget <register\|scan\|sync-builtins\|list\|get\|approve\|set-perm\|set-status\|remove\|kv-*\|net\|exec\|host-exec\|sys-stats>` |
| **Portal & Daemons** | `pick-folder`, `pick-image`, `set-avatar`, `show-in-folder`, `service`, `dtheme-host`, `nm-monitor`, `nm-connect`, `bluez-agent`, `screensaver-bridge`, `automount` |

## Project Layout

```text
src/
├── main.v          # Entrypoint & subcommand dispatch
├── common/         # Shared parsing, JSON, and process helpers
├── core/           # Atomic I/O, power, nightlight, JSONL tail, folder peek
├── sys/            # dsearch TOML/JSON, stocks, battery history, Wi-Fi QR & hotspot
├── media/          # Wallpapers, contrast sampling, capture & scroll stitching
├── docpreview/     # Document/image thumbnail & text preview engine
├── widget/         # SQLite widget registry, KV store, sandbox & /proc telemetry
├── portal/         # File/image pickers, avatar sync, file manager reveal
└── daemon/         # Unified service supervisor & D-Bus/NM/theme daemons
```

Every `.v` file is kept at **≤ 251 lines** (checked by `make check`).

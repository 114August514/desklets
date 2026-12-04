# desklets

Lightweight, keyboard-first desktop widgets.

Built around a **native-lightweight first** principle: zero background bloat, instant native menus, and open data standards. Currently ships Linux (Wayland/X11) widgets powered by pure shell + `fuzzel`/`rofi`/`wofi`/`dmenu`; Windows support is planned via thin native entrypoints (e.g., PowerShell + `gopass`) sharing the same `~/.password-store` and `otpauth://` standards without adding cross-platform bloat to Linux.

## Widgets

<!-- widgets:start -->
| Widget | Platforms | Description | Dependencies |
| :--- | :--- | :--- | :--- |
| [`pass-menu`](widgets/pass-menu/pass-menu) | `linux` | Instant `pass` password launcher: zero-decryption filename listing, one-hit clipboard copy with auto-clear, inline generation, and confirmed deletion. | `pass`, launcher (`fuzzel`/`rofi`/`wofi`/`dmenu`), clipboard (`wl-copy`/`xclip`), `notify-send` (optional) |
| [`pass-otp-menu`](widgets/pass-otp-menu/pass-otp-menu) | `linux` | Dedicated 2FA (`TOTP`) launcher backed by `pass-otp`: isolated `2fa/` store, accepts `otpauth://` URIs or Base32 secrets, anti-expiry window protection, and confirmed deletion. | `pass`, `pass-otp`, launcher, clipboard (`wl-copy`/`xclip`/`xsel`), `notify-send` (optional) |
| [`pass-sync`](widgets/pass-sync/pass-sync) | `linux` | Host-agnostic Git sync for `pass` (GitHub, GitLab, Gitea, multi-mirror) with optional GPG-encrypted `rclone` cloud backup and restore. | `git`, `flock`, `gpg` (for encrypted backup), `rclone` (optional, cloud backup), `notify-send` (optional) |
<!-- widgets:end -->

## Quick Start

```bash
git clone https://github.com/114August514/desklets.git
cd desklets
./install.sh
```

`./install.sh` symlinks all supported widgets into `~/.local/bin` (make sure `~/.local/bin` is in your `$PATH`). Symlinks are used exclusively so this repository remains the single source of truth.

### Installer options

```bash
./install.sh --list                 # List available widgets and metadata
./install.sh pass-menu              # Link specific widget(s)
./install.sh --dir ~/bin            # Link into a custom bin directory
./install.sh --uninstall            # Remove installed widget symlinks
```

## Configuration

All widgets can be customized via environment variables without editing source files:

| Variable | Default | Description |
| :--- | :--- | :--- |
| `DESKLETS_LAUNCHER` | Auto-detected | Force launcher (`fuzzel`, `rofi`, `wofi`, or `dmenu`). Auto-detects Wayland/X11 order when unset. |
| `DESKLETS_LAUNCHER_ARGS` | `""` | Extra space-separated flags passed to the launcher. |
| `DESKLETS_ICONS` | `1` | `1` uses Nerd Font glyphs; `0` uses plain ASCII fallbacks. |
| `DESKLETS_NOTIFY` | `1` | `1` enables `notify-send` desktop notifications; `0` disables them. |
| `DESKLETS_CLIP_TTL` | `45` | Seconds before copied secrets/OTP codes are cleared from clipboard (`0` disables auto-clear for `pass-otp-menu`). |
| `DESKLETS_PASS_LENGTH` | `20` | Default generated password length for `pass-menu`. |
| `DESKLETS_PASS_EXCLUDE_PREFIX` | `2fa/` | Prefix skipped by `pass-menu` so 2FA entries stay separate (set empty to show all). |
| `DESKLETS_OTP_SUBDIR` | `2fa` | Subdirectory inside `$PASSWORD_STORE_DIR` used by `pass-otp-menu`. |
| `DESKLETS_OTP_MIN_TTL` | `5` | Minimum remaining seconds in the 30s TOTP window; if lower, `pass-otp-menu` waits for the next fresh code before copying (`0` disables). |
| `DESKLETS_PASS_AUTO_SYNC` | `1` | `1` runs `pass-sync --quiet` asynchronously after write actions in `pass-menu` / `pass-otp-menu`. |
| `DESKLETS_PASS_REMOTE` | `origin` | Primary Git remote used by `pass-sync` (GitHub, GitLab, Gitea, self-hosted SSH, etc.). |
| `DESKLETS_PASS_MIRRORS` | `""` | Optional comma/space-separated extra Git remotes pushed as mirrors after primary sync. |
| `DESKLETS_PASS_BACKUP_REMOTE` | `""` | Optional `rclone` remote directory for single-file cloud backup/restore (e.g. `gdrive:backups/pass`, `ustcpan:backups/pass`). |
| `DESKLETS_PASS_BACKUP_NAME` | `password-store.bundle` | Backup bundle filename on the `rclone` remote (`.gpg` appended when encrypted). |
| `DESKLETS_PASS_BACKUP_ENCRYPT` | `1` | `1` encrypts the backup Git bundle with GPG recipients from `.gpg-id`; `0` uploads raw bundle. |
| `PASSWORD_STORE_DIR` | `~/.password-store` | Standard `pass` store location. |

## Multi-Device & Mobile Sync

`pass-sync` keeps your store host-agnostic across desktop and mobile without requiring a custom server:

- **Any Git host + multi-mirror**: Point `origin` to any private Git repo (**GitHub**, **GitLab**, **Gitea**, or self-hosted SSH). Optionally add `DESKLETS_PASS_MIRRORS` (e.g. `gitlab` or `github,gitea`) to mirror every push automatically.
- **Optional encrypted cloud backup (`rclone`)**: Set `DESKLETS_PASS_BACKUP_REMOTE` (Google Drive, WebDAV, OneDrive, S3, etc.) to upload a single GPG-encrypted `git bundle` (hiding even entry filenames) and restore on a fresh machine with `pass-sync --restore ~/.password-store`.
- **Mobile clients**:
  - **Android / HarmonyOS**: [`agrahn/Android-Password-Store`](https://github.com/agrahn/Android-Password-Store) + [`OpenKeychain`](https://www.openkeychain.org/) (clone your private Git repo over SSH; supports fingerprint autofill and 2FA).
  - **iOS**: `Pass - Password Store` (App Store, Face ID autofill + Git sync).
- **Periodic background pull**: Install [`examples/pass-sync.service`](examples/pass-sync.service) and [`examples/pass-sync.timer`](examples/pass-sync.timer) under `~/.config/systemd/user/` (`systemctl --user enable --now pass-sync.timer`) for lightweight 15-minute pulls with zero resident daemon.

## Desktop Integration

- **Niri keybindings**: see [`examples/niri-binds.kdl`](examples/niri-binds.kdl).
- **GPG agent caching** (avoids repeated master passphrase prompts): see [`examples/gpg-agent.conf`](examples/gpg-agent.conf), then reload with `gpg-connect-agent reloadagent /bye`.

## Adding or Updating a Widget

Each widget stores its metadata in `widgets/<name>/desklet.conf` (the single source of truth for both `install.sh` and the widget table above). After editing or adding a `desklet.conf`, regenerate and verify the table:

```bash
./scripts/sync-readme.sh
./scripts/sync-readme.sh --check
```

## Security Notes

- `pass-menu` lists entries from `.gpg` filenames only — no GPG decryption happens until you select an entry.
- `pass-otp-menu` verifies the clipboard still holds the copied code before clearing it after `DESKLETS_CLIP_TTL` seconds.
- Neither `~/.password-store` nor `~/.gnupg` is ever tracked or modified by this repository.

## License

[MIT](LICENSE)

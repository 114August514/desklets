# desklets

Lightweight, keyboard-first desktop widgets.

Built around a **native-lightweight first** and **CLI-first** architecture: all core logic lives in a clean resource-oriented CLI (`desklet`) with BusyBox-style standalone short commands (`dpass`, `dotp`, `dstore`), while desktop menus (`pass-menu`, `pass-otp-menu`) are thin launcher wrappers (`fuzzel`, `rofi`, `wofi`, or `dmenu`). Currently ships Linux (Wayland/X11) components; Windows support is planned via thin native entrypoints sharing open standards (`~/.password-store`, `otpauth://`) without adding bloat to Linux.

## Components

<!-- widgets:start -->
| Component | Layer | Aliases | Platforms | Description | Dependencies |
| :--- | :--- | :--- | :--- | :--- | :--- |
| [`desklet`](cli/desklet) | `cli` | `dpass`, `dotp`, `dstore` | `linux` | Unified resource-oriented CLI (`secrets`, `otp`, `store`) with standalone short commands (`dpass`, `dotp`, `dstore`). | `pass`, `git`, `flock`, `pass-otp` (for `otp`), `wl-copy`/`xclip`/`xsel` (for `--copy`), `rclone`/`gpg` (optional, cloud backup) |
| [`pass-menu`](widgets/pass-menu/pass-menu) | `ui` | - | `linux` | Thin launcher UI for `desklet secrets`: instant password copy, inline generation, deletion, and store sync. | `desklet`, `pass`, launcher (`fuzzel`/`rofi`/`wofi`/`dmenu`), clipboard (`wl-copy`/`xclip`), `notify-send` (optional) |
| [`pass-otp-menu`](widgets/pass-otp-menu/pass-otp-menu) | `ui` | - | `linux` | Thin launcher UI for `desklet otp`: isolated 2FA menu, anti-expiry copy, setup, deletion, and store sync. | `desklet`, `pass`, `pass-otp`, launcher, clipboard (`wl-copy`/`xclip`/`xsel`), `notify-send` (optional) |
<!-- widgets:end -->

## Quick Start

```bash
git clone https://github.com/114August514/desklets.git
cd desklets
./install.sh
```

`./install.sh` symlinks `desklet`, the standalone short commands (`dpass`, `dotp`, `dstore`), and all Linux-supported widgets into `~/.local/bin` (make sure `~/.local/bin` is in your `$PATH`). Symlinks are used exclusively so this repository remains the single source of truth.

### Installer options

```bash
./install.sh --list                 # List CLI and widgets from desklet.conf manifests
./install.sh desklet pass-menu      # Link specific component(s)
./install.sh --dir ~/bin            # Link into a custom bin directory
./install.sh --uninstall            # Remove installed symlinks (including aliases)
```

## CLI Overview (`desklet` & Short Commands)

Follows a resource-oriented `desklet GROUP COMMAND` convention, with standalone BusyBox-style short commands (`dpass` -> `desklet secrets`, `dotp` -> `desklet otp`, `dstore` -> `desklet store`):

```bash
# Secrets (canonical: desklet secrets | short: dpass)
desklet secrets list [--all]
dpass create github/work --length=24 --copy
dpass copy github/work --ttl=30
dpass delete github/work

# 2FA (canonical: desklet otp | short: dotp)
dotp list
dotp create github --secret-file=-              # reads otpauth:// URI or Base32 from stdin
dotp code github --copy --min-ttl=5             # waits for next window if <5s left
dotp delete github

# Store sync & backup (canonical: desklet store | short: dstore)
dstore describe
dstore sync --remote=origin --mirrors=gitlab
dstore backup --backup-remote=gdrive:backups/pass
dstore restore ~/.password-store --backup-remote=gdrive:backups/pass
```

Run `desklet --help`, `dpass --help`, `dotp --help`, or `dstore --help` for full flag documentation.

## Configuration

All components can be customized via environment variables without editing source files:

| Variable | Default | Description |
| :--- | :--- | :--- |
| `DESKLETS_LAUNCHER` | Auto-detected | Force launcher (`fuzzel`, `rofi`, `wofi`, or `dmenu`). Auto-detects Wayland/X11 order when unset. |
| `DESKLETS_LAUNCHER_ARGS` | `""` | Extra space-separated flags passed to the launcher. |
| `DESKLETS_ICONS` | `1` | `1` uses Nerd Font glyphs; `0` uses plain ASCII fallbacks. |
| `DESKLETS_NOTIFY` | `1` | `1` enables `notify-send` desktop notifications in UI widgets; `0` disables them. |
| `DESKLETS_CLIP_TTL` | `45` | Seconds before copied secrets/OTP codes are cleared from clipboard (`0` disables auto-clear for `otp code`). |
| `DESKLETS_PASS_LENGTH` | `20` | Default generated password length for `desklet secrets create` and `pass-menu`. |
| `DESKLETS_PASS_EXCLUDE_PREFIX` | `2fa/` | Prefix skipped by `desklet secrets list` so 2FA entries stay separate (set empty or pass `--all`). |
| `DESKLETS_OTP_SUBDIR` | `2fa` | Subdirectory inside `$PASSWORD_STORE_DIR` used by `desklet otp`. |
| `DESKLETS_OTP_MIN_TTL` | `5` | Minimum remaining seconds in the 30s TOTP window; if lower, `desklet otp code` waits for the next fresh code (`0` disables). |
| `DESKLETS_PASS_AUTO_SYNC` | `1` | `1` runs `desklet store sync --quiet` asynchronously after write actions. |
| `DESKLETS_PASS_REMOTE` | `origin` | Primary Git remote used by `desklet store sync` (GitHub, GitLab, Gitea, self-hosted SSH, etc.). |
| `DESKLETS_PASS_MIRRORS` | `""` | Optional comma/space-separated extra Git remotes pushed as mirrors after primary sync. |
| `DESKLETS_PASS_BACKUP_REMOTE` | `""` | Optional `rclone` remote directory for single-file cloud backup/restore (e.g. `gdrive:backups/pass`). |
| `DESKLETS_PASS_BACKUP_NAME` | `password-store.bundle` | Backup bundle filename on the `rclone` remote (`.gpg` appended when encrypted). |
| `DESKLETS_PASS_BACKUP_ENCRYPT` | `1` | `1` encrypts the backup Git bundle with GPG recipients from `.gpg-id`; `0` uploads raw bundle. |
| `PASSWORD_STORE_DIR` | `~/.password-store` | Standard `pass` store location. |

## Multi-Device & Mobile Sync

`desklet store` keeps your store host-agnostic across desktop and mobile without a custom server:

- **Any Git host + multi-mirror**: Point `origin` to any private Git repo (**GitHub**, **GitLab**, **Gitea**, or self-hosted SSH). Set `DESKLETS_PASS_MIRRORS` (e.g. `gitlab` or `github,gitea`) to mirror every push automatically.
- **Optional encrypted cloud backup (`rclone`)**: Set `DESKLETS_PASS_BACKUP_REMOTE` (Google Drive, WebDAV, OneDrive, S3, etc.) to upload a single GPG-encrypted `git bundle` (hiding even entry filenames) and restore on a new machine with `desklet store restore ~/.password-store`.
- **Mobile clients**:
  - **Android / HarmonyOS**: [`agrahn/Android-Password-Store`](https://github.com/agrahn/Android-Password-Store) + [`OpenKeychain`](https://www.openkeychain.org/) (clone your private Git repo over SSH; supports fingerprint autofill and 2FA).
  - **iOS**: `Pass - Password Store` (App Store, Face ID autofill + Git sync).
- **Periodic background pull**: Install [`examples/pass-sync.service`](examples/pass-sync.service) and [`examples/pass-sync.timer`](examples/pass-sync.timer) under `~/.config/systemd/user/` (`systemctl --user enable --now pass-sync.timer`) for lightweight 15-minute pulls with zero resident daemon.

## Desktop Integration

- **Niri keybindings**: see [`examples/niri-binds.kdl`](examples/niri-binds.kdl).
- **GPG agent caching** (avoids repeated master passphrase prompts): see [`examples/gpg-agent.conf`](examples/gpg-agent.conf), then reload with `gpg-connect-agent reloadagent /bye`.

## Adding or Updating a Component

Metadata lives in `cli/desklet.conf` and `widgets/<name>/desklet.conf`. After updating any manifest, regenerate and verify the table above and run the CLI tests:

```bash
./scripts/sync-readme.sh
./scripts/sync-readme.sh --check
./tests/test_cli.sh
```

## Security Notes

- `desklet secrets list` and `desklet otp list` scan `.gpg` filenames only — no GPG decryption happens until you select an entry.
- `desklet otp create` reads secrets from `--secret-file=-` (stdin) or file, keeping secrets out of CLI arguments and `ps`.
- `desklet otp code --copy` verifies the clipboard still holds the copied code before clearing it after `DESKLETS_CLIP_TTL` seconds.
- Neither `~/.password-store` nor `~/.gnupg` is ever tracked or modified by this repository.

## License

[MIT](LICENSE)

# desklets

Lightweight, keyboard-first desktop widgets for Linux.

Built for speed and simplicity: pure shell scripts, instant launcher menus (`fuzzel`, `rofi`, `wofi`, or `dmenu`), Wayland/X11 clipboard integration, and zero background bloat.

## Widgets

| Widget | Description | Dependencies |
| :--- | :--- | :--- |
| [`pass-menu`](widgets/pass-menu/pass-menu) | Instant `pass` password launcher: zero-decryption filename listing, one-hit clipboard copy with auto-clear, inline password generation, and confirmed deletion. | `pass`, launcher (`fuzzel`/`rofi`/`wofi`/`dmenu`), clipboard (`wl-copy`/`xclip`), `notify-send` (optional) |
| [`pass-otp-menu`](widgets/pass-otp-menu/pass-otp-menu) | Dedicated 2FA (`TOTP`) launcher backed by `pass-otp`: isolated `2fa/` store, accepts `otpauth://` URIs or Base32 secrets, anti-expiry window protection, and confirmed deletion. | `pass`, `pass-otp`, launcher, clipboard (`wl-copy`/`xclip`/`xsel`), `notify-send` (optional) |

## Quick Start

```bash
git clone https://github.com/114August514/desklets.git
cd desklets
./install.sh
```

By default, `./install.sh` symlinks all widgets into `~/.local/bin` (make sure `~/.local/bin` is in your `$PATH`).

### Installer options

```bash
./install.sh --list                 # List available widgets
./install.sh pass-menu              # Install specific widget(s)
./install.sh --copy                 # Copy scripts + lib/common.sh instead of symlinking
./install.sh --dir ~/bin            # Install to a custom bin directory
./install.sh --uninstall            # Remove installed widgets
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
| `PASSWORD_STORE_DIR` | `~/.password-store` | Standard `pass` store location. |

## Desktop Integration

- **Niri keybindings**: see [`examples/niri-binds.kdl`](examples/niri-binds.kdl).
- **GPG agent caching** (avoids repeated master passphrase prompts): see [`examples/gpg-agent.conf`](examples/gpg-agent.conf), then reload with `gpg-connect-agent reloadagent /bye`.

## Security Notes

- `pass-menu` lists entries from `.gpg` filenames only — no GPG decryption happens until you select an entry.
- `pass-otp-menu` verifies the clipboard still holds the copied code before clearing it after `DESKLETS_CLIP_TTL` seconds.
- Neither `~/.password-store` nor `~/.gnupg` is ever tracked or modified by this repository.

## License

[MIT](LICENSE)

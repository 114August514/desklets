# desklets Repository Guide

## Positioning & Principles
- **Goal**: Lightweight, keyboard-first desktop widgets.
- **Native-lightweight first**: Never introduce heavy cross-platform GUI frameworks or resident daemons just for portability.
- **Platform strategy**: Linux (Wayland/X11) first; Windows support will be added incrementally via thin native entrypoints sharing open data standards (e.g. `~/.password-store`, `otpauth://`) without adding overhead to Linux.

## Single Source of Truth (SSOT)
1. **Widget code (`widgets/<name>/`)**: Sole source for all widget implementations. Local installs must use `./install.sh` symlinks (`~/.local/bin/<name> -> widgets/<name>/...`). Never keep standalone copies in `~/.local/bin` or `~/Projects/arch-config`.
2. **Widget metadata & README (`widgets/<name>/desklet.conf`)**: Sole source for widget `name`, `platforms`, `entry`, `summary`, and `deps`. Never hand-edit the table between `<!-- widgets:start -->` and `<!-- widgets:end -->` in `README.md`; run `./scripts/sync-readme.sh` to update it and `./scripts/sync-readme.sh --check` to verify.
3. **Shared runtime defaults (`lib/common.sh`)**: Common `DESKLETS_*` defaults, launcher probing, clipboard handling, and notifications live only in `lib/common.sh` (POSIX/Linux); do not duplicate them inside widget scripts.

## Pre-commit Verification
- `bash -n install.sh lib/common.sh scripts/sync-readme.sh widgets/*/*` (all executable shell files)
- `./scripts/sync-readme.sh --check`
- Ensure zero hardcoded user paths (`/home/<user>`) or secret files (`*.gpg`, `*.asc`).

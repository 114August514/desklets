# desklets Repository Guide

## Positioning & Principles
- **Goal**: Lightweight, keyboard-first desktop widgets.
- **Native-lightweight first**: Never introduce heavy cross-platform GUI frameworks or resident daemons just for portability.
- **CLI-first layering**: All business logic lives in the pure CLI (`cli/desklet`, alias `dkl`). UI widgets (`widgets/*`) are thin launcher/notification wrappers that invoke `cli/desklet` and never duplicate business logic.
- **Platform strategy**: Linux (Wayland/X11) first; Windows support will be added incrementally via thin native entrypoints sharing open data standards (e.g. `~/.password-store`, `otpauth://`) without adding overhead to Linux.

## CLI & Shell Style Conventions (Google-inspired)
- **Resource-oriented command tree**: `desklet GROUP COMMAND [POSITIONAL ...] [--flag=VALUE ...]` (`dkl` is the short alias symlink). Bare `desklet` or `desklet GROUP` prints `--help` to `stdout` and exits `0`.
- **Flags**: Lowercase `--kebab-case`; valued flags accept `--flag=VALUE` and `--flag VALUE`; repeated flags are rightmost-wins; boolean flags use positive form with `--no-<flag>` variants; sensitive inputs use stdin (`--secret-file=-`) instead of CLI arguments.
- **Streams & exit codes**: `stdout` carries only requested data; `stderr` carries diagnostics (`0` success, `1` runtime error, `2` usage/argument error). Pure CLI (`cli/`) must not invoke `notify-send` or UI launchers.
- **Google Shell Style Guide**: `SCREAMING_SNAKE_CASE` constants/env defaults at file top; `snake_case` functions and `local` variables inside every function; `desklets_` prefix for shared helpers in `lib/common.sh`.

## Single Source of Truth (SSOT)
1. **CLI & widget code**: `cli/` and `widgets/` are the sole sources. Local installs must use `./install.sh` symlinks (`~/.local/bin/{desklet,dkl,pass-menu,pass-otp-menu}`).
2. **Metadata & README**: `cli/desklet.conf` and `widgets/*/desklet.conf` are the sole sources for component names, aliases, layers, platforms, entrypoints, summaries, and deps. Never hand-edit the table between `<!-- widgets:start -->` and `<!-- widgets:end -->` in `README.md`; run `./scripts/sync-readme.sh` and verify with `./scripts/sync-readme.sh --check`.
3. **Shared helpers**: Runtime defaults and platform helpers live only in `lib/common.sh`.

## Pre-commit Verification
- `bash -n` on all shell files (`install.sh`, `lib/common.sh`, `cli/desklet`, `cli/groups/*.sh`, `scripts/sync-readme.sh`, `tests/test_cli.sh`, `widgets/*/*`)
- `./scripts/sync-readme.sh --check`
- `./tests/test_cli.sh`
- Zero hardcoded user paths (`/home/<user>`) or secret files (`*.gpg`, `*.asc`).

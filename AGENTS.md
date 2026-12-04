# desklets Repository Guide

## Positioning & Principles
- **Goal**: Lightweight, keyboard-first desktop widgets.
- **Native-lightweight first**: Never introduce heavy cross-platform GUI frameworks or resident daemons just for portability.
- **CLI-first layering**: All business logic lives in the pure CLI (`cli/desklet`), exposed via canonical `desklet <group> <command>` and BusyBox-style per-component short commands (`dpass`, `dotp`, `dstore`). UI widgets (`widgets/*`) are thin launcher/notification wrappers that invoke `cli/desklet` and never duplicate business logic.
- **Platform strategy**: Linux (Wayland/X11) first; Windows support will be added incrementally via thin native entrypoints sharing open data standards (e.g. `~/.password-store`, `otpauth://`) without adding overhead to Linux.

## CLI & Shell Style Conventions (Google-aligned)
- **Resource-oriented command tree**: `desklet GROUP COMMAND [POSITIONAL ...] [--flag=VALUE ...]` (or standalone short command `dpass|dotp|dstore COMMAND ...`). Bare `desklet` or `desklet GROUP` prints `--help` to `stdout` and exits `0`.
- **Flags**: Lowercase `--kebab-case`; valued flags accept `--flag=VALUE` and `--flag VALUE` (validated via `desklets_need_val`); repeated flags are rightmost-wins; boolean flags use positive form with `--no-<flag>` variants; sensitive inputs use stdin (`--secret-file=-`) instead of CLI arguments.
- **Streams & exit codes**: `stdout` carries only requested data; `stderr` carries diagnostics (`0` success, `1` runtime error via `desklets_cmd_err`, `2` usage/argument error via `desklets_usage_err`). Pure CLI (`cli/`) must not invoke `notify-send` or UI launchers.
- **Error & UI message tone**: Prefix CLI diagnostics with `${cmd_path}:`, state both what failed and how to fix it in calm active voice, avoid ALL-CAPS shouting, and use `and` instead of `&`.
- **Google Shell Style Guide**:
  - **2-space indentation** everywhere (never use literal tabs).
  - **Separate declarations from command substitutions**: declare `readonly VAR` or `local var` separately from `var="$(...)"` so exit statuses are never masked.
  - **Function header comments**: use `#######################################` blocks (`Globals`, `Arguments`, `Outputs`, `Returns`) on every function in `lib/common.sh` and key helpers/routers across `cli/` and `widgets/`.
  - **Naming**: `SCREAMING_SNAKE_CASE` constants/env defaults at file top; `snake_case` functions and `local` variables inside every function; `desklets_` prefix for shared helpers in `lib/common.sh`.

## Unified Component Skeleton
- **CLI groups (`cli/groups/<group>.sh`)**: Follow a strict 4-section layout:
  1. `# --- 1. Helpers ---` (`snake_case` helpers using `local`)
  2. `# --- 2. Usage ---` (`<group>_usage` and `<group>_<cmd>_usage` using `${DESKLET_PROG}`)
  3. `# --- 3. Command Handlers ---` (`<group>_cmd_<cmd>`, each defining `local cmd_path="${DESKLET_PROG} <cmd>"` and using `desklets_need_val` / `desklets_usage_err` / `desklets_cmd_err`)
  4. `# --- 4. Group Router ---` (`group_<group>_main`)
- **UI widgets (`widgets/<name>/<name>`)**: Source `lib/common.sh`, declare `readonly` constants/icons at top (separate from `$(...)`), reuse `desklets_confirm` / `desklets_ui_sync` / `desklets_trigger_auto_sync`, and keep execution inside `main() { ... }` invoked via `main "$@"`.

## Single Source of Truth (SSOT)
1. **CLI & widget code**: `cli/` and `widgets/` are the sole sources. Local installs must use `./install.sh` symlinks (`~/.local/bin/{desklet,dpass,dotp,dstore,pass-menu,pass-otp-menu}`).
2. **Metadata & README**: `cli/desklet.conf` and `widgets/*/desklet.conf` are the sole sources for component names, aliases, layers, platforms, entrypoints, summaries, and deps. Never hand-edit the table between `<!-- widgets:start -->` and `<!-- widgets:end -->` in `README.md`; run `./scripts/sync-readme.sh` and verify with `./scripts/sync-readme.sh --check`.
3. **Shared helpers**: Runtime defaults and platform helpers live only in `lib/common.sh`.

## Pre-commit Verification
- `bash -n` on all shell files (`install.sh`, `lib/common.sh`, `cli/desklet`, `cli/groups/*.sh`, `scripts/sync-readme.sh`, `tests/test_cli.sh`, `widgets/*/*`)
- `./scripts/sync-readme.sh --check`
- `./tests/test_cli.sh`
- Zero hardcoded user paths (`/home/<user>`) or secret files (`*.gpg`, `*.asc`).

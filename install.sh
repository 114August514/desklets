#!/usr/bin/env bash
# Installer for desklets widgets (symlink-only SSOT)

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
WIDGETS_DIR="$REPO_DIR/widgets"
DEFAULT_BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS] [WIDGET...]

Symlink desklets widgets from this repository into your PATH (default: ~/.local/bin).
Uses symlinks exclusively so the repository remains the single source of truth.

Options:
  --dir <path>   Target bin directory (default: $XDG_BIN_HOME or ~/.local/bin)
  --uninstall    Remove installed widget symlinks from target bin directory
  --list         List available widgets from widgets/*/desklet.conf
  -h, --help     Show this help message

Examples:
  ./install.sh                       Link all Linux-supported widgets
  ./install.sh pass-menu             Link only pass-menu
  ./install.sh --dir ~/bin           Link into ~/bin
  ./install.sh --uninstall           Remove installed widget symlinks
EOF
}

# Read metadata fields from a desklet.conf file into global vars:
# _name, _platforms, _entry, _summary
read_conf() {
    local conf="$1"
    local key val
    _name="" _platforms="" _entry="" _summary=""

    while IFS='=' read -r key val || [[ -n "$key" ]]; do
        [[ -z "$key" || "$key" == \#* ]] && continue
        case "$key" in
            name) _name="$val" ;;
            platforms) _platforms="$val" ;;
            entry) _entry="$val" ;;
            summary) _summary="$val" ;;
        esac
    done < "$conf"
}

supports_platform() {
    local platforms="$1"
    local target="$2"
    local item
    IFS=',' read -r -a arr <<< "$platforms"
    for item in "${arr[@]}"; do
        item="${item#"${item%%[![:space:]]*}"}"
        item="${item%"${item##*[![:space:]]}"}"
        [[ "$item" == "$target" ]] && return 0
    done
    return 1
}

bin_dir="$DEFAULT_BIN_DIR"
action="install"
requested=()

while (( $# > 0 )); do
    case "$1" in
        --dir)
            [[ $# -ge 2 ]] || { printf 'install.sh: --dir requires a path\n' >&2; exit 2; }
            bin_dir="$2"
            shift 2
            ;;
        --uninstall)
            action="uninstall"
            shift
            ;;
        --list)
            action="list"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            requested+=("$@")
            break
            ;;
        -*)
            printf 'install.sh: unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
        *)
            requested+=("$1")
            shift
            ;;
    esac
done

mapfile -d '' -t conf_files < <(find "$WIDGETS_DIR" -mindepth 2 -maxdepth 2 -name 'desklet.conf' -print0 | LC_ALL=C sort -z)

if [[ "$action" == "list" ]]; then
    for conf in "${conf_files[@]}"; do
        read_conf "$conf"
        printf '%-16s [%s]  %s\n' "$_name" "$_platforms" "$_summary"
    done
    exit 0
fi

targets=()
explicit_request=0
if (( ${#requested[@]} > 0 )); then
    explicit_request=1
    for req in "${requested[@]}"; do
        if [[ -f "$WIDGETS_DIR/$req/desklet.conf" ]]; then
            targets+=("$WIDGETS_DIR/$req/desklet.conf")
        else
            printf 'install.sh: unknown widget: %s\n' "$req" >&2
            exit 1
        fi
    done
else
    targets=("${conf_files[@]}")
fi

if [[ "$action" == "uninstall" ]]; then
    for conf in "${targets[@]}"; do
        read_conf "$conf"
        dest="$bin_dir/$_name"
        if [[ -L "$dest" || -f "$dest" ]]; then
            rm -f "$dest"
            printf 'Removed %s\n' "$dest"
        else
            printf 'Not installed: %s\n' "$dest"
        fi
    done
    exit 0
fi

mkdir -p "$bin_dir"

for conf in "${targets[@]}"; do
    read_conf "$conf"
    if ! supports_platform "$_platforms" "linux"; then
        if (( explicit_request == 1 )); then
            printf 'install.sh: warning: %s does not list linux support (platforms: %s), skipping\n' "$_name" "$_platforms" >&2
        fi
        continue
    fi
    src="$REPO_DIR/$_entry"
    [[ -x "$src" ]] || { printf 'install.sh: entrypoint not executable: %s\n' "$src" >&2; exit 1; }
    dest="$bin_dir/$_name"
    ln -sfn "$src" "$dest"
    printf 'Linked %s -> %s\n' "$dest" "$src"
done

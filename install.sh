#!/usr/bin/env bash
# Installer for desklets widgets

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
WIDGETS_DIR="$REPO_DIR/widgets"
DEFAULT_BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
DEFAULT_LIB_DIR="${DESKLETS_LIB_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/desklets/lib}"

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS] [WIDGET...]

Install desklets widgets into your PATH (default: ~/.local/bin via symlinks).

Options:
  --dir <path>   Target bin directory (default: $XDG_BIN_HOME or ~/.local/bin)
  --copy         Copy files instead of creating symlinks (also installs lib/common.sh)
  --uninstall    Remove installed widgets from target bin directory
  --list         List available widgets
  -h, --help     Show this help message

Examples:
  ./install.sh                       Install all widgets via symlinks
  ./install.sh pass-menu             Install only pass-menu
  ./install.sh --copy --dir ~/bin    Copy all widgets into ~/bin
  ./install.sh --uninstall           Uninstall all widgets
EOF
}

discover_widgets() {
    local dir name
    for dir in "$WIDGETS_DIR"/*/; do
        [[ -d "$dir" ]] || continue
        name="$(basename "$dir")"
        if [[ -f "$dir/$name" ]]; then
            printf '%s\n' "$name"
        fi
    done
}

bin_dir="$DEFAULT_BIN_DIR"
mode="symlink"
action="install"
requested=()

while (( $# > 0 )); do
    case "$1" in
        --dir)
            [[ $# -ge 2 ]] || { printf 'install.sh: --dir requires a path\n' >&2; exit 2; }
            bin_dir="$2"
            shift 2
            ;;
        --copy)
            mode="copy"
            shift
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

mapfile -t available < <(discover_widgets)

if [[ "$action" == "list" ]]; then
    printf '%s\n' "${available[@]}"
    exit 0
fi

targets=()
if (( ${#requested[@]} > 0 )); then
    for req in "${requested[@]}"; do
        if [[ -f "$WIDGETS_DIR/$req/$req" ]]; then
            targets+=("$req")
        else
            printf 'install.sh: unknown widget: %s\n' "$req" >&2
            exit 1
        fi
    done
else
    targets=("${available[@]}")
fi

if [[ "$action" == "uninstall" ]]; then
    for widget in "${targets[@]}"; do
        dest="$bin_dir/$widget"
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

if [[ "$mode" == "copy" ]]; then
    mkdir -p "$DEFAULT_LIB_DIR"
    install -m 644 "$REPO_DIR/lib/common.sh" "$DEFAULT_LIB_DIR/common.sh"
    printf 'Installed library -> %s/common.sh\n' "$DEFAULT_LIB_DIR"
fi

for widget in "${targets[@]}"; do
    src="$WIDGETS_DIR/$widget/$widget"
    dest="$bin_dir/$widget"
    if [[ "$mode" == "symlink" ]]; then
        ln -sfn "$src" "$dest"
        printf 'Linked %s -> %s\n' "$dest" "$src"
    else
        install -m 755 "$src" "$dest"
        printf 'Copied %s -> %s\n' "$src" "$dest"
    fi
done

#!/usr/bin/env bash
# Shared helper library for desklets widgets.

# Avoid re-sourcing if already loaded
[[ -n "${_DESKLETS_COMMON_LOADED:-}" ]] && return 0
_DESKLETS_COMMON_LOADED=1

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

# Auto-probe WAYLAND_DISPLAY only if both WAYLAND_DISPLAY and DISPLAY are unset
if [[ -z "${WAYLAND_DISPLAY:-}" && -z "${DISPLAY:-}" && -d "$XDG_RUNTIME_DIR" ]]; then
    for _sock in "$XDG_RUNTIME_DIR"/wayland-*; do
        [[ -S "$_sock" && "$_sock" != *.lock ]] || continue
        export WAYLAND_DISPLAY="${_sock##*/}"
        break
    done
    unset _sock
fi

DESKLETS_ICONS="${DESKLETS_ICONS:-1}"
DESKLETS_NOTIFY="${DESKLETS_NOTIFY:-1}"
DESKLETS_CLIP_TTL="${DESKLETS_CLIP_TTL:-45}"
DESKLETS_LAUNCHER="${DESKLETS_LAUNCHER:-}"
DESKLETS_LAUNCHER_ARGS="${DESKLETS_LAUNCHER_ARGS:-}"
DESKLETS_PASS_AUTO_SYNC="${DESKLETS_PASS_AUTO_SYNC:-1}"

desklets_notify() {
    local title="$1"
    local body="$2"
    local icon="${3:-}"

    if [[ "$DESKLETS_NOTIFY" == "1" ]] && command -v notify-send >/dev/null 2>&1; then
        if [[ -n "$icon" ]]; then
            notify-send "$title" "$body" -i "$icon" >/dev/null 2>&1 || true
        else
            notify-send "$title" "$body" >/dev/null 2>&1 || true
        fi
    fi
}

desklets_die() {
    local title="$1"
    local message="$2"

    desklets_notify "$title" "$message" "dialog-error"
    printf '%s: %s\n' "$title" "$message" >&2
    exit 1
}

desklets_err() {
    local message="$1"
    printf '%s\n' "$message" >&2
}

desklets_usage_err() {
    local cmd_path="$1"
    local message="$2"
    printf '%s: %s\n' "$cmd_path" "$message" >&2
    return 2
}

desklets_need_val() {
    local cmd_path="$1"
    local flag="$2"
    local argc="$3"
    if (( argc < 2 )); then
        desklets_usage_err "$cmd_path" "$flag requires a value"
        return 2
    fi
}

desklets_cli_require() {
    local missing=()
    local cmd

    for cmd in "$@"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if (( ${#missing[@]} > 0 )); then
        desklets_err "Missing required command(s): ${missing[*]}"
        exit 1
    fi
}

desklets_require() {
    local title="$1"
    shift
    local missing=()
    local cmd

    for cmd in "$@"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if (( ${#missing[@]} > 0 )); then
        desklets_die "$title" "Missing required command(s): ${missing[*]}"
    fi
}

desklets_detect_launcher() {
    local title="${1:-desklets}"
    local candidates=()
    local cmd

    if [[ -n "$DESKLETS_LAUNCHER" ]]; then
        if command -v "$DESKLETS_LAUNCHER" >/dev/null 2>&1; then
            printf '%s\n' "$DESKLETS_LAUNCHER"
            return 0
        fi
        desklets_die "$title" "Configured launcher not found: $DESKLETS_LAUNCHER"
    fi

    if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
        candidates=(fuzzel wofi rofi dmenu)
    else
        candidates=(rofi dmenu fuzzel wofi)
    fi

    for cmd in "${candidates[@]}"; do
        if command -v "$cmd" >/dev/null 2>&1; then
            printf '%s\n' "$cmd"
            return 0
        fi
    done

    desklets_die "$title" "No supported launcher found (tried: ${candidates[*]})"
}

desklets_menu() {
    local prompt="$1"
    local placeholder="${2:-}"
    local title="${3:-desklets}"
    local launcher
    local extra_args=()
    local selected=""
    local rc=0

    launcher="$(desklets_detect_launcher "$title")"
    if [[ -n "$DESKLETS_LAUNCHER_ARGS" ]]; then
        read -r -a extra_args <<< "$DESKLETS_LAUNCHER_ARGS"
    fi

    case "$launcher" in
        fuzzel)
            selected="$(fuzzel -d --prompt="$prompt" --placeholder="$placeholder" "${extra_args[@]}")" || rc=$?
            ;;
        rofi)
            if [[ -n "$placeholder" ]]; then
                selected="$(rofi -dmenu -p "$prompt" -theme-str "entry { placeholder: \"$placeholder\"; }" "${extra_args[@]}")" || rc=$?
            else
                selected="$(rofi -dmenu -p "$prompt" "${extra_args[@]}")" || rc=$?
            fi
            ;;
        wofi)
            selected="$(wofi --dmenu --prompt "${placeholder:-$prompt}" "${extra_args[@]}")" || rc=$?
            ;;
        dmenu)
            selected="$(dmenu -p "$prompt" "${extra_args[@]}")" || rc=$?
            ;;
        *)
            desklets_die "$title" "Unsupported launcher: $launcher"
            ;;
    esac

    # Launchers exit non-zero when user presses Esc / cancels
    if (( rc != 0 )) || [[ -z "$selected" ]]; then
        return 0
    fi

    printf '%s\n' "$selected"
}

desklets_clipboard_tool() {
    local title="${1:-desklets}"

    if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
        if command -v wl-copy >/dev/null 2>&1; then
            printf 'wl-copy\n'
            return 0
        fi
        desklets_die "$title" "Missing required command(s): wl-copy"
    fi

    if command -v xclip >/dev/null 2>&1; then
        printf 'xclip\n'
        return 0
    elif command -v xsel >/dev/null 2>&1; then
        printf 'xsel\n'
        return 0
    fi

    desklets_die "$title" "Missing required clipboard tool (xclip or xsel)"
}

desklets_copy() {
    local text="$1"
    local ttl="${2:-$DESKLETS_CLIP_TTL}"
    local title="${3:-desklets}"
    local tool

    tool="$(desklets_clipboard_tool "$title")"

    case "$tool" in
        wl-copy)
            printf '%s' "$text" | wl-copy
            if [[ "$ttl" =~ ^[0-9]+$ ]] && (( ttl > 0 )); then
                (
                    sleep "$ttl"
                    if command -v wl-paste >/dev/null 2>&1; then
                        local current
                        current="$(wl-paste -n 2>/dev/null || true)"
                        if [[ "$current" == "$text" ]]; then
                            wl-copy --clear >/dev/null 2>&1 || true
                        fi
                    else
                        wl-copy --clear >/dev/null 2>&1 || true
                    fi
                ) </dev/null >/dev/null 2>&1 &
            fi
            ;;
        xclip)
            printf '%s' "$text" | xclip -selection clipboard
            if [[ "$ttl" =~ ^[0-9]+$ ]] && (( ttl > 0 )); then
                (
                    sleep "$ttl"
                    local current
                    current="$(xclip -o -selection clipboard 2>/dev/null || true)"
                    if [[ "$current" == "$text" ]]; then
                        printf '' | xclip -selection clipboard >/dev/null 2>&1 || true
                    fi
                ) </dev/null >/dev/null 2>&1 &
            fi
            ;;
        xsel)
            printf '%s' "$text" | xsel --clipboard --input
            if [[ "$ttl" =~ ^[0-9]+$ ]] && (( ttl > 0 )); then
                (
                    sleep "$ttl"
                    local current
                    current="$(xsel --clipboard --output 2>/dev/null || true)"
                    if [[ "$current" == "$text" ]]; then
                        printf '' | xsel --clipboard --input >/dev/null 2>&1 || true
                    fi
                ) </dev/null >/dev/null 2>&1 &
            fi
            ;;
    esac
}

desklets_icon() {
    local glyph="$1"
    local fallback="$2"

    if [[ "$DESKLETS_ICONS" == "1" ]]; then
        printf '%s' "$glyph"
    else
        printf '%s' "$fallback"
    fi
}

desklets_fmt_item() {
    local icon="$1"
    local label="$2"

    if [[ -n "$icon" ]]; then
        printf '%s  %s' "$icon" "$label"
    else
        printf '%s' "$label"
    fi
}

desklets_strip_item() {
    local icon="$1"
    local line="$2"

    if [[ -n "$icon" ]]; then
        printf '%s' "${line#"${icon}  "}"
    else
        printf '%s' "$line"
    fi
}

desklets_confirm() {
    local title="$1"
    local placeholder="$2"
    local confirm_label="$3"
    local choice

    choice="$(printf 'Cancel\n%s\n' "$confirm_label" | desklets_menu "Confirm? " "$placeholder" "$title")"
    [[ "$choice" == "$confirm_label" ]]
}

desklets_ui_sync() {
    local desklet_bin="$1"
    local out=""

    if out="$("$desklet_bin" store sync 2>&1)"; then
        desklets_notify "Pass Sync" "$out" "security-high"
        return 0
    fi

    desklets_notify "Pass Sync" "${out:-Sync failed}" "dialog-error"
    return 1
}

desklets_trigger_auto_sync() {
    local repo_root="$1"
    local notify_on_error="${2:-0}"
    local cli_bin="$repo_root/cli/desklet"

    if [[ "$DESKLETS_PASS_AUTO_SYNC" == "1" ]] && [[ -x "$cli_bin" ]]; then
        (
            local err_msg=""
            if ! err_msg="$("$cli_bin" store sync --quiet 2>&1 >/dev/null)"; then
                if [[ "$notify_on_error" == "1" ]]; then
                    desklets_notify "Pass Sync" "${err_msg:-Auto-sync failed}" "dialog-error"
                fi
            fi
        ) </dev/null >/dev/null 2>&1 &
    fi
}

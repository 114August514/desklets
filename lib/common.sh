#!/usr/bin/env bash
# Shared helper library for desklets CLI and widgets.

# Avoid re-sourcing if already loaded.
[[ -n "${_DESKLETS_COMMON_LOADED:-}" ]] && return 0
_DESKLETS_COMMON_LOADED=1

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

# Auto-probe WAYLAND_DISPLAY only if both WAYLAND_DISPLAY and DISPLAY are unset.
if [[ -z "${WAYLAND_DISPLAY:-}" && -z "${DISPLAY:-}" && -d "${XDG_RUNTIME_DIR}" ]]; then
  for _sock in "${XDG_RUNTIME_DIR}"/wayland-*; do
    [[ -S "${_sock}" && "${_sock}" != *.lock ]] || continue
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

#######################################
# Send a desktop notification when enabled and notify-send is available.
# Globals:
#   DESKLETS_NOTIFY
# Arguments:
#   $1: Notification title.
#   $2: Notification body.
#   $3: Optional icon name.
# Returns:
#   0 always.
#######################################
desklets_notify() {
  local title="$1"
  local body="$2"
  local icon="${3:-}"

  if [[ "${DESKLETS_NOTIFY}" == "1" ]] && command -v notify-send >/dev/null 2>&1; then
    if [[ -n "${icon}" ]]; then
      notify-send "${title}" "${body}" -i "${icon}" >/dev/null 2>&1 || true
    else
      notify-send "${title}" "${body}" >/dev/null 2>&1 || true
    fi
  fi
}

#######################################
# Report a UI-layer fatal error via notification and stderr, then exit.
# Globals:
#   None
# Arguments:
#   $1: Error title.
#   $2: Error message.
# Outputs:
#   Writes error message to stderr.
# Returns:
#   Exits with status 1.
#######################################
desklets_die() {
  local title="$1"
  local message="$2"

  desklets_notify "${title}" "${message}" "dialog-error"
  printf '%s: %s\n' "${title}" "${message}" >&2
  exit 1
}

#######################################
# Write a plain diagnostic message to stderr.
# Globals:
#   None
# Arguments:
#   $1: Message text.
# Outputs:
#   Writes message to stderr.
#######################################
desklets_err() {
  local message="$1"
  printf '%s\n' "${message}" >&2
}

#######################################
# Report a CLI runtime error with command prefix and return 1.
# Globals:
#   None
# Arguments:
#   $1: Command path prefix (e.g. "dpass create").
#   $2: Actionable error message.
# Outputs:
#   Writes formatted error to stderr.
# Returns:
#   1 always.
#######################################
desklets_cmd_err() {
  local cmd_path="$1"
  local message="$2"

  printf '%s: %s\n' "${cmd_path}" "${message}" >&2
  return 1
}

#######################################
# Report a CLI usage or flag error with command prefix and return 2.
# Globals:
#   None
# Arguments:
#   $1: Command path prefix (e.g. "dpass create").
#   $2: Usage error message.
# Outputs:
#   Writes formatted error to stderr.
# Returns:
#   2 always.
#######################################
desklets_usage_err() {
  local cmd_path="$1"
  local message="$2"

  printf '%s: %s\n' "${cmd_path}" "${message}" >&2
  return 2
}

#######################################
# Verify that a valued CLI flag has an argument following it.
# Globals:
#   None
# Arguments:
#   $1: Command path prefix.
#   $2: Flag name.
#   $3: Remaining positional count ($#).
# Outputs:
#   Writes usage error to stderr when missing.
# Returns:
#   0 if value exists, 2 otherwise.
#######################################
desklets_need_val() {
  local cmd_path="$1"
  local flag="$2"
  local argc="$3"

  if (( argc < 2 )); then
    desklets_usage_err "${cmd_path}" "${flag} requires a value."
    return 2
  fi
}

#######################################
# Check that required commands exist in PATH for pure CLI commands.
# Globals:
#   PATH
# Arguments:
#   $1: Command path prefix.
#   $@: Required command names.
# Outputs:
#   Writes missing command diagnostic to stderr on failure.
# Returns:
#   0 if all exist, 1 if any are missing.
#######################################
desklets_cli_require() {
  local cmd_path="$1"
  shift
  local missing=()
  local cmd

  for cmd in "$@"; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
      missing+=("${cmd}")
    fi
  done

  if (( ${#missing[@]} > 0 )); then
    desklets_cmd_err "${cmd_path}" \
      "missing required command(s): ${missing[*]}. Install them and retry."
    return 1
  fi
}

#######################################
# Check that required commands exist in PATH for UI widgets.
# Globals:
#   PATH
# Arguments:
#   $1: Widget title for error notifications.
#   $@: Required command names.
# Outputs:
#   Writes missing command diagnostic to stderr on failure.
# Returns:
#   0 if all exist, exits 1 otherwise.
#######################################
desklets_require() {
  local title="$1"
  shift
  local missing=()
  local cmd

  for cmd in "$@"; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
      missing+=("${cmd}")
    fi
  done

  if (( ${#missing[@]} > 0 )); then
    desklets_die "${title}" \
      "Missing required command(s): ${missing[*]}. Install them and retry."
  fi
}

#######################################
# Detect an available dmenu-compatible launcher.
# Globals:
#   DESKLETS_LAUNCHER
#   WAYLAND_DISPLAY
# Arguments:
#   $1: Widget title for error reporting.
# Outputs:
#   Writes launcher executable name to stdout.
# Returns:
#   0 on success, exits 1 if none found.
#######################################
desklets_detect_launcher() {
  local title="${1:-desklets}"
  local candidates=()
  local cmd

  if [[ -n "${DESKLETS_LAUNCHER}" ]]; then
    if command -v "${DESKLETS_LAUNCHER}" >/dev/null 2>&1; then
      printf '%s\n' "${DESKLETS_LAUNCHER}"
      return 0
    fi
    desklets_die "${title}" \
      "Configured launcher '${DESKLETS_LAUNCHER}' not found. Update DESKLETS_LAUNCHER."
  fi

  if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    candidates=(fuzzel wofi rofi dmenu)
  else
    candidates=(rofi dmenu fuzzel wofi)
  fi

  for cmd in "${candidates[@]}"; do
    if command -v "${cmd}" >/dev/null 2>&1; then
      printf '%s\n' "${cmd}"
      return 0
    fi
  done

  desklets_die "${title}" \
    "No supported launcher found (tried: ${candidates[*]}). Install one or set DESKLETS_LAUNCHER."
}

#######################################
# Display a dmenu-compatible selection prompt reading items from stdin.
# Globals:
#   DESKLETS_LAUNCHER_ARGS
# Arguments:
#   $1: Prompt prefix string.
#   $2: Optional placeholder string.
#   $3: Optional widget title for launcher errors.
# Outputs:
#   Writes selected line to stdout, or empty on cancellation.
# Returns:
#   0 on selection or user cancellation.
#######################################
desklets_menu() {
  local prompt="$1"
  local placeholder="${2:-}"
  local title="${3:-desklets}"
  local launcher
  local extra_args=()
  local selected=""
  local rc=0

  launcher="$(desklets_detect_launcher "${title}")"
  if [[ -n "${DESKLETS_LAUNCHER_ARGS}" ]]; then
    read -r -a extra_args <<< "${DESKLETS_LAUNCHER_ARGS}"
  fi

  case "${launcher}" in
    fuzzel)
      selected="$(fuzzel -d --prompt="${prompt}" --placeholder="${placeholder}" "${extra_args[@]}")" || rc=$?
      ;;
    rofi)
      if [[ -n "${placeholder}" ]]; then
        selected="$(rofi -dmenu -p "${prompt}" -theme-str "entry { placeholder: \"${placeholder}\"; }" "${extra_args[@]}")" || rc=$?
      else
        selected="$(rofi -dmenu -p "${prompt}" "${extra_args[@]}")" || rc=$?
      fi
      ;;
    wofi)
      selected="$(wofi --dmenu --prompt "${placeholder:-${prompt}}" "${extra_args[@]}")" || rc=$?
      ;;
    dmenu)
      selected="$(dmenu -p "${prompt}" "${extra_args[@]}")" || rc=$?
      ;;
    *)
      desklets_die "${title}" "Unsupported launcher: ${launcher}"
      ;;
  esac

  # Launchers exit non-zero when the user presses Esc or cancels.
  if (( rc != 0 )) || [[ -z "${selected}" ]]; then
    return 0
  fi

  printf '%s\n' "${selected}"
}

#######################################
# Detect the clipboard command for the active display server.
# Globals:
#   WAYLAND_DISPLAY
# Arguments:
#   $1: Command path prefix for diagnostics.
# Outputs:
#   Writes clipboard tool name to stdout.
# Returns:
#   0 on success, 1 if no clipboard tool is installed.
#######################################
desklets_clipboard_tool() {
  local cmd_path="${1:-desklets}"

  if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    if command -v wl-copy >/dev/null 2>&1; then
      printf 'wl-copy\n'
      return 0
    fi
    desklets_cmd_err "${cmd_path}" \
      "missing required command 'wl-copy'. Install wl-clipboard and retry."
    return 1
  fi

  if command -v xclip >/dev/null 2>&1; then
    printf 'xclip\n'
    return 0
  elif command -v xsel >/dev/null 2>&1; then
    printf 'xsel\n'
    return 0
  fi

  desklets_cmd_err "${cmd_path}" \
    "missing clipboard tool. Install xclip or xsel and retry."
  return 1
}

#######################################
# Copy text to the clipboard and clear it after TTL if unchanged.
# Globals:
#   DESKLETS_CLIP_TTL
# Arguments:
#   $1: Text to copy.
#   $2: Optional TTL in seconds (0 disables auto-clear).
#   $3: Optional command path prefix for diagnostics.
# Returns:
#   0 on success, 1 if no clipboard tool is available.
#######################################
desklets_copy() {
  local text="$1"
  local ttl="${2:-${DESKLETS_CLIP_TTL}}"
  local cmd_path="${3:-desklets}"
  local tool

  tool="$(desklets_clipboard_tool "${cmd_path}")" || return 1

  if [[ "${ttl}" =~ ^[0-9]+$ ]]; then
    ttl=$((10#${ttl}))
  else
    ttl=0
  fi

  case "${tool}" in
    wl-copy)
      if ! printf '%s' "${text}" | wl-copy; then
        desklets_cmd_err "${cmd_path}" \
          "could not write to Wayland clipboard via wl-copy. Verify WAYLAND_DISPLAY is active."
        return 1
      fi
      if (( ttl > 0 )) && command -v wl-paste >/dev/null 2>&1; then
        (
          sleep "${ttl}"
          local current
          current="$(wl-paste -n 2>/dev/null || true)"
          if [[ "${current}" == "${text}" ]]; then
            wl-copy --clear >/dev/null 2>&1 || true
          fi
        ) </dev/null >/dev/null 2>&1 &
      fi
      ;;
    xclip)
      if ! printf '%s' "${text}" | xclip -selection clipboard; then
        desklets_cmd_err "${cmd_path}" \
          "could not write to X11 clipboard via xclip. Verify DISPLAY is active."
        return 1
      fi
      if (( ttl > 0 )); then
        (
          sleep "${ttl}"
          local current
          current="$(xclip -o -selection clipboard 2>/dev/null || true)"
          if [[ "${current}" == "${text}" ]]; then
            printf '' | xclip -selection clipboard >/dev/null 2>&1 || true
          fi
        ) </dev/null >/dev/null 2>&1 &
      fi
      ;;
    xsel)
      if ! printf '%s' "${text}" | xsel --clipboard --input; then
        desklets_cmd_err "${cmd_path}" \
          "could not write to X11 clipboard via xsel. Verify DISPLAY is active."
        return 1
      fi
      if (( ttl > 0 )); then
        (
          sleep "${ttl}"
          local current
          current="$(xsel --clipboard --output 2>/dev/null || true)"
          if [[ "${current}" == "${text}" ]]; then
            printf '' | xsel --clipboard --input >/dev/null 2>&1 || true
          fi
        ) </dev/null >/dev/null 2>&1 &
      fi
      ;;
  esac
}

#######################################
# Return a Nerd Font glyph or ASCII fallback based on DESKLETS_ICONS.
# Globals:
#   DESKLETS_ICONS
# Arguments:
#   $1: Nerd Font glyph.
#   $2: ASCII fallback string.
# Outputs:
#   Writes chosen icon string to stdout.
#######################################
desklets_icon() {
  local glyph="$1"
  local fallback="$2"

  if [[ "${DESKLETS_ICONS}" == "1" ]]; then
    printf '%s' "${glyph}"
  else
    printf '%s' "${fallback}"
  fi
}

#######################################
# Format a menu label with an optional leading icon.
# Globals:
#   None
# Arguments:
#   $1: Icon string (may be empty).
#   $2: Item label.
# Outputs:
#   Writes formatted label to stdout.
#######################################
desklets_fmt_item() {
  local icon="$1"
  local label="$2"

  if [[ -n "${icon}" ]]; then
    printf '%s  %s' "${icon}" "${label}"
  else
    printf '%s' "${label}"
  fi
}

#######################################
# Strip an optional leading icon prefix from a selected menu line.
# Globals:
#   None
# Arguments:
#   $1: Icon string (may be empty).
#   $2: Selected menu line.
# Outputs:
#   Writes bare item label to stdout.
#######################################
desklets_strip_item() {
  local icon="$1"
  local line="$2"

  if [[ -n "${icon}" ]]; then
    printf '%s' "${line#"${icon}  "}"
  else
    printf '%s' "${line}"
  fi
}

#######################################
# Prompt for user confirmation via the active launcher menu.
# Globals:
#   None
# Arguments:
#   $1: Widget title.
#   $2: Placeholder message describing the action's impact.
#   $3: Confirmation label to match.
# Returns:
#   0 if confirmed, 1 otherwise.
#######################################
desklets_confirm() {
  local title="$1"
  local placeholder="$2"
  local confirm_label="$3"
  local confirm_input choice

  printf -v confirm_input 'Cancel\n%s' "${confirm_label}"
  choice="$(desklets_menu "Confirm? " "${placeholder}" "${title}" <<< "${confirm_input}")"
  [[ "${choice}" == "${confirm_label}" ]]
}

#######################################
# Run `desklet store sync` and surface the result as a desktop notification.
# Globals:
#   None
# Arguments:
#   $1: Path to `cli/desklet`.
# Returns:
#   Exit code from `desklet store sync`.
#######################################
desklets_ui_sync() {
  local desklet_bin="$1"
  local out=""

  if out="$("${desklet_bin}" store sync 2>&1)"; then
    desklets_notify "Pass Sync" "${out}" "security-high"
    return 0
  fi

  desklets_notify "Pass Sync" \
    "${out:-Could not sync store. Run 'dstore sync' in a terminal for details.}" \
    "dialog-error"
  return 1
}

#######################################
# Run quiet background store synchronization when auto-sync is enabled.
# Globals:
#   DESKLETS_PASS_AUTO_SYNC
# Arguments:
#   $1: Repository root directory.
#   $2: Set to 1 to notify on background sync failure (default: 0).
# Returns:
#   0 always.
#######################################
desklets_trigger_auto_sync() {
  local repo_root="$1"
  local notify_on_error="${2:-0}"
  local cli_bin="${repo_root}/cli/desklet"

  if [[ "${DESKLETS_PASS_AUTO_SYNC}" == "1" ]] && [[ -x "${cli_bin}" ]]; then
    (
      local err_msg=""
      if ! err_msg="$("${cli_bin}" store sync --quiet 2>&1 >/dev/null)"; then
        if [[ "${notify_on_error}" == "1" ]]; then
          desklets_notify "Pass Sync" \
            "${err_msg:-Auto-sync failed. Run 'dstore sync' in a terminal for details.}" \
            "dialog-error"
        fi
      fi
    ) </dev/null >/dev/null 2>&1 &
  fi
}

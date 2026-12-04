#!/usr/bin/env bash
# desklet secrets group (short command: dpass): list | create | copy | delete.

# --- 1. Helpers ---

#######################################
# Verify that the display server clipboard tool required by `pass -c` exists.
# Globals:
#   WAYLAND_DISPLAY
# Arguments:
#   $1: Command path prefix for error messages.
# Returns:
#   0 if available, 1 otherwise.
#######################################
secrets_require_clipboard() {
  local cmd_path="$1"

  if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    desklets_cli_require "${cmd_path}" wl-copy || return 1
  else
    desklets_cli_require "${cmd_path}" xclip || return 1
  fi
}

# --- 2. Usage ---

secrets_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} COMMAND [POSITIONAL ...] [--flag=VALUE ...]
Canonical: desklet secrets (short command: dpass)

Manage standard password entries in \$PASSWORD_STORE_DIR.

Commands:
  list      List entry names (pure filename scan, zero GPG decryption)
  create    Generate a new password entry
  copy      Decrypt and copy an entry password to the clipboard
  delete    Permanently delete an entry

Run \`${DESKLET_PROG} COMMAND --help\` for command-specific flags.
EOF
}

secrets_list_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} list [--all | --no-all]

List password entry names to stdout, one per line.

Flags:
  --all / --no-all   Include entries under DESKLETS_PASS_EXCLUDE_PREFIX (default: --no-all)
  -h, --help         Show this help message
EOF
}

secrets_create_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} create NAME [--length=N] [--overwrite | --no-overwrite]
                              [--copy | --no-copy] [--auto-sync | --no-auto-sync]

Generate a new password entry in \$PASSWORD_STORE_DIR.

Flags:
  --length=N                    Password length (default: DESKLETS_PASS_LENGTH or 20)
  --overwrite / --no-overwrite  Overwrite existing entry (default: --no-overwrite)
  --copy / --no-copy            Copy generated password to clipboard (default: --copy)
  --auto-sync / --no-auto-sync  Trigger quiet store sync in background (default: --auto-sync)
  -h, --help                    Show this help message
EOF
}

secrets_copy_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} copy NAME [--ttl=SECONDS]

Decrypt NAME and copy its first line to the clipboard via \`pass -c\`.

Flags:
  --ttl=SECONDS   Clipboard auto-clear timeout (default: DESKLETS_CLIP_TTL or 45)
  -h, --help      Show this help message
EOF
}

secrets_delete_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} delete NAME [--auto-sync | --no-auto-sync] [--quiet | --no-quiet]

Delete password entry NAME from \$PASSWORD_STORE_DIR.

Flags:
  --auto-sync / --no-auto-sync  Trigger quiet store sync in background (default: --auto-sync)
  --quiet / --no-quiet          Reserved quiet flag for caller consistency
  -h, --help                    Show this help message
EOF
}

# --- 3. Command Handlers ---

secrets_cmd_list() {
  local cmd_path="${DESKLET_PROG} list"
  local prefix="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  prefix="${prefix%/}"
  local otp_sub="${DESKLETS_OTP_SUBDIR-2fa}"
  otp_sub="${otp_sub#/}"
  otp_sub="${otp_sub%/}"
  local default_exclude="${otp_sub:+${otp_sub}/}"
  local exclude_prefix="${DESKLETS_PASS_EXCLUDE_PREFIX-${default_exclude}}"
  local show_all=0
  local rel

  while (( $# > 0 )); do
    case "$1" in
      --all) show_all=1; shift ;;
      --no-all) show_all=0; shift ;;
      -h|--help) secrets_list_usage; return 0 ;;
      *)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
    esac
  done

  [[ -d "${prefix}" ]] || return 0

  while IFS= read -r -d '' rel; do
    rel="${rel%.gpg}"
    if (( show_all == 0 )) && [[ -n "${exclude_prefix}" && "${rel}" == "${exclude_prefix}"* ]]; then
      continue
    fi
    printf '%s\n' "${rel}"
  done < <(find -H "${prefix}" -type f -name '*.gpg' -printf '%P\0' | LC_ALL=C sort -z)
}

secrets_cmd_create() {
  local cmd_path="${DESKLET_PROG} create"
  local prefix="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  local length="${DESKLETS_PASS_LENGTH:-20}"
  local overwrite=0
  local copy_clip=1
  local auto_sync="${DESKLETS_PASS_AUTO_SYNC:-1}"
  local name=""

  while (( $# > 0 )); do
    case "$1" in
      --length=*) length="${1#*=}"; shift ;;
      --length) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; length="$2"; shift 2 ;;
      --overwrite) overwrite=1; shift ;;
      --no-overwrite) overwrite=0; shift ;;
      --copy) copy_clip=1; shift ;;
      --no-copy) copy_clip=0; shift ;;
      --auto-sync) auto_sync=1; shift ;;
      --no-auto-sync) auto_sync=0; shift ;;
      -h|--help) secrets_create_usage; return 0 ;;
      --)
        shift
        while (( $# > 0 )); do
          if [[ -n "${name}" ]]; then
            desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
            return 2
          fi
          name="$1"
          shift
        done
        break
        ;;
      -*)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
      *)
        if [[ -n "${name}" ]]; then
          desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
          return 2
        fi
        name="$1"
        shift
        ;;
    esac
  done

  prefix="${prefix%/}"
  name="${name%/}"
  if [[ -z "${name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi
  if [[ ! "${length}" =~ ^[1-9][0-9]*$ ]]; then
    desklets_usage_err "${cmd_path}" "invalid --length '${length}'. Provide a positive integer."
    return 2
  fi
  if (( copy_clip == 1 )) && [[ ! "${DESKLETS_CLIP_TTL}" =~ ^[0-9]+$ ]]; then
    desklets_usage_err "${cmd_path}" \
      "invalid DESKLETS_CLIP_TTL '${DESKLETS_CLIP_TTL}'. Provide a non-negative integer in seconds."
    return 2
  fi

  desklets_cli_require "${cmd_path}" pass || return 1
  if (( copy_clip == 1 )); then
    secrets_require_clipboard "${cmd_path}" || return 1
  fi

  if (( overwrite == 0 )) && [[ -e "${prefix}/${name}.gpg" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "entry '${name}' already exists. Pass --overwrite to replace it."
    return 1
  fi

  local gen_flags=()
  local err_out=""
  local clip_ttl=$((10#${DESKLETS_CLIP_TTL}))
  (( copy_clip == 1 )) && gen_flags+=(-c)
  (( overwrite == 1 )) && gen_flags+=(-f)

  if ! err_out="$(PASSWORD_STORE_CLIP_TIME="${clip_ttl}" pass generate "${gen_flags[@]}" "${name}" "${length}" 2>&1 >/dev/null)"; then
    desklets_cmd_err "${cmd_path}" \
      "${err_out:-could not generate password for '${name}'. Verify your GPG store is initialized.}"
    return 1
  fi

  if [[ "${auto_sync}" == "1" ]]; then
    DESKLETS_PASS_AUTO_SYNC=1 desklets_trigger_auto_sync "${REPO_ROOT}" 0
  fi
}

secrets_cmd_copy() {
  local cmd_path="${DESKLET_PROG} copy"
  local ttl="${DESKLETS_CLIP_TTL}"
  local name=""

  while (( $# > 0 )); do
    case "$1" in
      --ttl=*) ttl="${1#*=}"; shift ;;
      --ttl) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; ttl="$2"; shift 2 ;;
      -h|--help) secrets_copy_usage; return 0 ;;
      --)
        shift
        while (( $# > 0 )); do
          if [[ -n "${name}" ]]; then
            desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
            return 2
          fi
          name="$1"
          shift
        done
        break
        ;;
      -*)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
      *)
        if [[ -n "${name}" ]]; then
          desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
          return 2
        fi
        name="$1"
        shift
        ;;
    esac
  done

  local prefix="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  prefix="${prefix%/}"
  name="${name%/}"
  if [[ -z "${name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi
  if [[ ! "${ttl}" =~ ^[0-9]+$ ]]; then
    desklets_usage_err "${cmd_path}" \
      "invalid --ttl '${ttl}'. Provide a non-negative integer in seconds."
    return 2
  fi
  ttl=$((10#${ttl}))

  if [[ ! -f "${prefix}/${name}.gpg" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "entry '${name}' does not exist. Run '${DESKLET_PROG} list' to inspect available entries."
    return 1
  fi

  desklets_cli_require "${cmd_path}" pass || return 1
  secrets_require_clipboard "${cmd_path}" || return 1

  local err_out=""
  if ! err_out="$(PASSWORD_STORE_CLIP_TIME="${ttl}" pass -c "${name}" 2>&1 >/dev/null)"; then
    desklets_cmd_err "${cmd_path}" \
      "${err_out:-could not decrypt or copy '${name}'. Verify the entry exists and your GPG key is unlocked.}"
    return 1
  fi
}

secrets_cmd_delete() {
  local cmd_path="${DESKLET_PROG} delete"
  local auto_sync="${DESKLETS_PASS_AUTO_SYNC:-1}"
  local quiet=0
  local name=""

  while (( $# > 0 )); do
    case "$1" in
      --auto-sync) auto_sync=1; shift ;;
      --no-auto-sync) auto_sync=0; shift ;;
      --quiet|-q) quiet=1; shift ;;
      --no-quiet) quiet=0; shift ;;
      -h|--help) secrets_delete_usage; return 0 ;;
      --)
        shift
        while (( $# > 0 )); do
          if [[ -n "${name}" ]]; then
            desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
            return 2
          fi
          name="$1"
          shift
        done
        break
        ;;
      -*)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
      *)
        if [[ -n "${name}" ]]; then
          desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
          return 2
        fi
        name="$1"
        shift
        ;;
    esac
  done

  local prefix="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  prefix="${prefix%/}"
  name="${name%/}"
  if [[ -z "${name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi

  if [[ ! -f "${prefix}/${name}.gpg" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "entry '${name}' does not exist. Run '${DESKLET_PROG} list' to inspect available entries."
    return 1
  fi

  desklets_cli_require "${cmd_path}" pass || return 1

  local err_out=""
  if ! err_out="$(pass rm -f "${name}" 2>&1 >/dev/null)"; then
    desklets_cmd_err "${cmd_path}" \
      "${err_out:-could not delete '${name}'. Verify the entry exists.}"
    return 1
  fi

  if [[ "${auto_sync}" == "1" ]]; then
    DESKLETS_PASS_AUTO_SYNC=1 desklets_trigger_auto_sync "${REPO_ROOT}" 0
  fi
  (( quiet == 1 )) || true
}

# --- 4. Group Router ---

#######################################
# Route `secrets` / `dpass` subcommands to their handlers.
# Globals:
#   DESKLET_PROG
# Arguments:
#   $@: Subcommand and flags.
# Returns:
#   Exit status of the executed subcommand.
#######################################
group_secrets_main() {
  if (( $# == 0 )); then
    secrets_usage
    return 0
  fi

  local cmd="$1"
  shift
  case "${cmd}" in
    -h|--help) secrets_usage ;;
    list) secrets_cmd_list "$@" ;;
    create) secrets_cmd_create "$@" ;;
    copy) secrets_cmd_copy "$@" ;;
    delete) secrets_cmd_delete "$@" ;;
    *)
      desklets_usage_err "${DESKLET_PROG}" \
        "unknown command '${cmd}'. Run '${DESKLET_PROG} --help' for usage."
      ;;
  esac
}

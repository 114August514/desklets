#!/usr/bin/env bash
# desklet otp group (short command: dotp): list | create | code | delete.

# --- 1. Helpers ---

otp_subdir() {
  local sub="${DESKLETS_OTP_SUBDIR-2fa}"
  sub="${sub#/}"
  sub="${sub%/}"
  printf '%s' "${sub}"
}

otp_dir() {
  local store_dir="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  store_dir="${store_dir%/}"
  local sub
  sub="$(otp_subdir)"
  printf '%s' "${store_dir}${sub:+/${sub}}"
}

otp_full_path() {
  local name="$1"
  local sub
  name="${name%/}"
  sub="$(otp_subdir)"
  if [[ -n "${sub}" ]]; then
    name="${name#"${sub}/"}"
    printf '%s/%s' "${sub}" "${name}"
  else
    printf '%s' "${name}"
  fi
}

#######################################
# Ensure both `pass` and the `pass-otp` extension are available.
# Globals:
#   None
# Arguments:
#   $1: Command path prefix for diagnostics.
# Returns:
#   0 on success, 1 if missing.
#######################################
otp_require_extension() {
  local cmd_path="$1"

  desklets_cli_require "${cmd_path}" pass || return 1
  if ! pass otp --help >/dev/null 2>&1; then
    desklets_cmd_err "${cmd_path}" \
      "pass-otp extension is not installed. Install the pass-otp package and retry."
    return 1
  fi
}

# --- 2. Usage ---

otp_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} COMMAND [POSITIONAL ...] [--flag=VALUE ...]
Canonical: desklet otp (short command: dotp)

Manage 2FA (TOTP) tokens in \$PASSWORD_STORE_DIR/\$DESKLETS_OTP_SUBDIR (default: 2fa).

Commands:
  list      List configured 2FA account names
  create    Create or replace a 2FA token from stdin or file
  code      Generate a 6-digit TOTP code (with anti-expiry protection)
  delete    Permanently delete a 2FA token

Run \`${DESKLET_PROG} COMMAND --help\` for command-specific flags.
EOF
}

otp_list_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} list

List configured 2FA account names to stdout, one per line.
EOF
}

otp_create_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} create NAME [--secret-file=PATH|-] [--overwrite | --no-overwrite]
                          [--auto-sync | --no-auto-sync]

Create a 2FA entry from an otpauth:// URI or Base32 secret read from --secret-file
(default: \`-\` for standard input; avoids exposing secrets in process arguments).

Flags:
  --secret-file=PATH|-          Read secret from file or \`-\` for stdin (default: -)
  --overwrite / --no-overwrite  Overwrite existing entry (default: --no-overwrite)
  --auto-sync / --no-auto-sync  Trigger quiet store sync in background (default: --auto-sync)
  -h, --help                    Show this help message
EOF
}

otp_code_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} code NAME [--min-ttl=SECONDS] [--copy | --no-copy]
                        [--ttl=SECONDS] [--format=value|tsv]

Compute the current 6-digit TOTP code for NAME.

Flags:
  --min-ttl=SECONDS    Wait for next 30s period if fewer seconds remain (default: DESKLETS_OTP_MIN_TTL or 5)
  --copy / --no-copy   Copy code to clipboard (default: --no-copy)
  --ttl=SECONDS        Clipboard auto-clear timeout when --copy is set (default: DESKLETS_CLIP_TTL or 45)
  --format=value|tsv   Output \`code\` (\`value\`) or \`code<TAB>remaining\` (\`tsv\`) (default: value)
  -h, --help           Show this help message
EOF
}

otp_delete_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} delete NAME [--auto-sync | --no-auto-sync] [--quiet | --no-quiet]

Delete 2FA entry NAME.

Flags:
  --auto-sync / --no-auto-sync  Trigger quiet store sync in background (default: --auto-sync)
  --quiet / --no-quiet          Reserved quiet flag for caller consistency
  -h, --help                    Show this help message
EOF
}

# --- 3. Command Handlers ---

otp_cmd_list() {
  local cmd_path="${DESKLET_PROG} list"
  local dir file rel

  while (( $# > 0 )); do
    case "$1" in
      -h|--help) otp_list_usage; return 0 ;;
      *)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
    esac
  done

  dir="$(otp_dir)"
  [[ -d "${dir}" ]] || return 0

  while IFS= read -r -d '' rel; do
    rel="${rel%.gpg}"
    printf '%s\n' "${rel}"
  done < <(find -H "${dir}" -type f -name '*.gpg' -printf '%P\0' | LC_ALL=C sort -z)
}

otp_cmd_create() {
  local cmd_path="${DESKLET_PROG} create"
  local store_dir="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  local secret_file="-"
  local overwrite=0
  local auto_sync="${DESKLETS_PASS_AUTO_SYNC:-1}"
  local name=""

  while (( $# > 0 )); do
    case "$1" in
      --secret-file=*) secret_file="${1#*=}"; shift ;;
      --secret-file) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; secret_file="$2"; shift 2 ;;
      --overwrite) overwrite=1; shift ;;
      --no-overwrite) overwrite=0; shift ;;
      --auto-sync) auto_sync=1; shift ;;
      --no-auto-sync) auto_sync=0; shift ;;
      -h|--help) otp_create_usage; return 0 ;;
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

  if [[ -z "${name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi

  local sub short_name full_target
  store_dir="${store_dir%/}"
  sub="$(otp_subdir)"
  short_name="${name%/}"
  [[ -n "${sub}" ]] && short_name="${short_name#"${sub}/"}"
  short_name="${short_name%/}"
  if [[ -z "${short_name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi
  full_target="$(otp_full_path "${short_name}")"

  otp_require_extension "${cmd_path}" || return 1

  if (( overwrite == 0 )) && [[ -e "${store_dir}/${full_target}.gpg" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "2FA entry '${short_name}' already exists. Pass --overwrite to replace it."
    return 1
  fi

  local secret=""
  if [[ "${secret_file}" == "-" ]]; then
    IFS= read -r secret || true
  else
    if [[ ! -r "${secret_file}" ]]; then
      desklets_cmd_err "${cmd_path}" \
        "cannot read secret file '${secret_file}'. Verify the path and permissions."
      return 1
    fi
    IFS= read -r secret < "${secret_file}" || true
  fi

  secret="${secret#"${secret%%[![:space:]]*}"}"
  secret="${secret%"${secret##*[![:space:]]}"}"
  if [[ -z "${secret}" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "empty 2FA secret. Pipe an otpauth:// URI or Base32 secret to stdin, or pass --secret-file=PATH."
    return 1
  fi

  # Never forward pass-otp parser errors because they echo the submitted URI/secret.
  if [[ "${secret}" == otpauth://* ]]; then
    if ! pass otp insert -f "${full_target}" <<< "${secret}" >/dev/null 2>&1; then
      desklets_cmd_err "${cmd_path}" \
        "could not store otpauth:// URI for '${short_name}'. Verify the URI syntax and GPG keyring."
      return 1
    fi
  else
    secret="${secret//[[:space:]]/}"
    if ! pass otp insert -f -s -i "${short_name}" "${full_target}" <<< "${secret}" >/dev/null 2>&1; then
      desklets_cmd_err "${cmd_path}" \
        "could not store Base32 secret for '${short_name}'. Verify the secret is valid Base32 and GPG keyring is unlocked."
      return 1
    fi
  fi

  if [[ "${auto_sync}" == "1" ]]; then
    DESKLETS_PASS_AUTO_SYNC=1 desklets_trigger_auto_sync "${REPO_ROOT}" 0
  fi
}

otp_cmd_code() {
  local cmd_path="${DESKLET_PROG} code"
  local min_ttl="${DESKLETS_OTP_MIN_TTL:-5}"
  local copy_clip=0
  local ttl="${DESKLETS_CLIP_TTL}"
  local format="value"
  local name=""

  while (( $# > 0 )); do
    case "$1" in
      --min-ttl=*) min_ttl="${1#*=}"; shift ;;
      --min-ttl) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; min_ttl="$2"; shift 2 ;;
      --copy) copy_clip=1; shift ;;
      --no-copy) copy_clip=0; shift ;;
      --ttl=*) ttl="${1#*=}"; shift ;;
      --ttl) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; ttl="$2"; shift 2 ;;
      --format=*) format="${1#*=}"; shift ;;
      --format) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; format="$2"; shift 2 ;;
      -h|--help) otp_code_usage; return 0 ;;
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

  if [[ -z "${name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi
  if [[ ! "${min_ttl}" =~ ^[0-9]+$ || ! "${ttl}" =~ ^[0-9]+$ ]]; then
    desklets_usage_err "${cmd_path}" \
      "--min-ttl and --ttl must be non-negative integers in seconds."
    return 2
  fi
  min_ttl=$((10#${min_ttl}))
  ttl=$((10#${ttl}))
  if [[ "${format}" != "value" && "${format}" != "tsv" ]]; then
    desklets_usage_err "${cmd_path}" \
      "unsupported --format '${format}'. Use 'value' or 'tsv'."
    return 2
  fi

  otp_require_extension "${cmd_path}" || return 1

  local full_target now sec_elapsed sec_remaining code
  full_target="$(otp_full_path "${name}")"
  now="$(date +%s)"
  sec_elapsed=$((now % 30))
  sec_remaining=$((30 - sec_elapsed))

  if (( min_ttl > 0 && sec_remaining < min_ttl )); then
    sleep "$((sec_remaining + 1))"
    now="$(date +%s)"
    sec_remaining=$((30 - (now % 30)))
  fi

  if ! code="$(pass otp "${full_target}" 2>/dev/null)" || [[ -z "${code}" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "could not generate OTP code for '${name}'. Verify the entry exists and contains a valid otpauth:// URI."
    return 1
  fi

  if (( copy_clip == 1 )); then
    desklets_copy "${code}" "${ttl}" "${cmd_path}" || return 1
  fi

  if [[ "${format}" == "tsv" ]]; then
    printf '%s\t%s\n' "${code}" "${sec_remaining}"
  else
    printf '%s\n' "${code}"
  fi
}

otp_cmd_delete() {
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
      -h|--help) otp_delete_usage; return 0 ;;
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

  local store_dir="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  store_dir="${store_dir%/}"
  name="${name%/}"
  if [[ -z "${name}" ]]; then
    desklets_usage_err "${cmd_path}" "NAME is required. Run '${cmd_path} --help' for usage."
    return 2
  fi

  local full_target err_out=""
  full_target="$(otp_full_path "${name}")"
  if [[ ! -f "${store_dir}/${full_target}.gpg" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "2FA entry '${name}' does not exist. Run '${DESKLET_PROG} list' to inspect available entries."
    return 1
  fi

  desklets_cli_require "${cmd_path}" pass || return 1

  if ! err_out="$(pass rm -f "${full_target}" 2>&1 >/dev/null)"; then
    desklets_cmd_err "${cmd_path}" \
      "${err_out:-could not delete 2FA entry '${name}'. Verify the entry exists.}"
    return 1
  fi

  if [[ "${auto_sync}" == "1" ]]; then
    DESKLETS_PASS_AUTO_SYNC=1 desklets_trigger_auto_sync "${REPO_ROOT}" 0
  fi
  (( quiet == 1 )) || true
}

# --- 4. Group Router ---

#######################################
# Route `otp` / `dotp` subcommands to their handlers.
# Globals:
#   DESKLET_PROG
# Arguments:
#   $@: Subcommand and flags.
# Returns:
#   Exit status of the executed subcommand.
#######################################
group_otp_main() {
  if (( $# == 0 )); then
    otp_usage
    return 0
  fi

  local cmd="$1"
  shift
  case "${cmd}" in
    -h|--help) otp_usage ;;
    list) otp_cmd_list "$@" ;;
    create) otp_cmd_create "$@" ;;
    code) otp_cmd_code "$@" ;;
    delete) otp_cmd_delete "$@" ;;
    *)
      desklets_usage_err "${DESKLET_PROG}" \
        "unknown command '${cmd}'. Run '${DESKLET_PROG} --help' for usage."
      ;;
  esac
}

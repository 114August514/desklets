#!/usr/bin/env bash
# desklet store group (short command: dstore): describe | sync | backup | restore.

# --- 1. Helpers ---

store_parse_mirrors() {
  local mirrors_raw="$1"
  local primary="$2"
  local normalized="${mirrors_raw//,/ }"
  local m

  for m in ${normalized}; do
    [[ -n "${m}" && "${m}" != "${primary}" ]] || continue
    printf '%s\n' "${m}"
  done
}

store_backup_object_path() {
  local backup_remote="$1"
  local backup_name="$2"
  local encrypt="$3"
  local base

  if [[ "${backup_remote}" == *: ]]; then
    base="${backup_remote}${backup_name}"
  else
    base="${backup_remote%/}/${backup_name}"
  fi

  if [[ "${encrypt}" == "1" ]]; then
    printf '%s.gpg' "${base}"
  else
    printf '%s' "${base}"
  fi
}

store_lock_file() {
  local lock_dir
  if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "${XDG_RUNTIME_DIR}" && -w "${XDG_RUNTIME_DIR}" ]]; then
    lock_dir="${XDG_RUNTIME_DIR}"
  else
    lock_dir="${XDG_CACHE_HOME:-${HOME}/.cache}/desklets"
    mkdir -p "${lock_dir}"
  fi
  printf '%s/desklets-pass-sync.lock' "${lock_dir}"
}

#######################################
# Create a full Git bundle (optionally GPG-encrypted) and upload via rclone.
# Globals:
#   None
# Arguments:
#   $1: Command path prefix for diagnostics.
#   $2: Store directory.
#   $3: rclone remote directory.
#   $4: Bundle base filename.
#   $5: Encrypt flag ("1" or "0").
# Returns:
#   0 on success, 1 on failure.
#######################################
store_run_backup() {
  local cmd_path="$1"
  local store_dir="$2"
  local backup_remote="$3"
  local backup_name="$4"
  local encrypt="$5"

  if [[ -z "${backup_remote}" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "backup remote is not set. Set DESKLETS_PASS_BACKUP_REMOTE or pass --backup-remote=REMOTE."
    return 1
  fi
  desklets_cli_require "${cmd_path}" git rclone || return 1

  if [[ ! -d "${store_dir}/.git" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "'${store_dir}' is not a Git repository. Run 'pass git init' to initialize it."
    return 1
  fi
  if ! git -C "${store_dir}" rev-parse --verify HEAD >/dev/null 2>&1; then
    desklets_cmd_err "${cmd_path}" \
      "no Git commits found in '${store_dir}'. Add at least one entry before backing up."
    return 1
  fi

  local tmp_dir bundle payload dest rc=0
  if ! tmp_dir="$(mktemp -d)"; then
    desklets_cmd_err "${cmd_path}" "could not create temporary directory."
    return 1
  fi

  bundle="${tmp_dir}/store.bundle"
  if ! git -C "${store_dir}" bundle create "${bundle}" --all >/dev/null 2>&1; then
    rm -rf -- "${tmp_dir}"
    desklets_cmd_err "${cmd_path}" "could not create Git bundle from '${store_dir}'."
    return 1
  fi

  if [[ "${encrypt}" == "1" ]]; then
    if ! command -v gpg >/dev/null 2>&1; then
      rm -rf -- "${tmp_dir}"
      desklets_cmd_err "${cmd_path}" \
        "missing required command 'gpg'. Install gnupg or pass --no-encrypt."
      return 1
    fi
    local gpg_id_file="${store_dir}/.gpg-id"
    if [[ ! -r "${gpg_id_file}" ]]; then
      rm -rf -- "${tmp_dir}"
      desklets_cmd_err "${cmd_path}" \
        "missing '${gpg_id_file}'. Initialize pass or pass --no-encrypt."
      return 1
    fi

    local recipients=()
    local line
    while IFS= read -r line || [[ -n "${line}" ]]; do
      line="${line%%#*}"
      line="${line#"${line%%[![:space:]]*}"}"
      line="${line%"${line##*[![:space:]]}"}"
      [[ -n "${line}" ]] || continue
      recipients+=(-r "${line}")
    done < "${gpg_id_file}"

    if (( ${#recipients[@]} == 0 )); then
      rm -rf -- "${tmp_dir}"
      desklets_cmd_err "${cmd_path}" \
        "no GPG recipients found in '${gpg_id_file}'. Re-run 'pass init <key-id>' or pass --no-encrypt."
      return 1
    fi

    payload="${tmp_dir}/payload.gpg"
    if ! gpg --batch --yes --trust-model always --encrypt "${recipients[@]}" -o "${payload}" "${bundle}" >/dev/null 2>&1; then
      rm -rf -- "${tmp_dir}"
      desklets_cmd_err "${cmd_path}" \
        "could not GPG-encrypt backup bundle. Verify your public key is present in the keyring."
      return 1
    fi
  else
    payload="${bundle}"
  fi

  dest="$(store_backup_object_path "${backup_remote}" "${backup_name}" "${encrypt}")"
  if ! rclone copyto "${payload}" "${dest}" >/dev/null 2>&1; then
    rc=1
    desklets_cmd_err "${cmd_path}" \
      "rclone upload failed for '${dest}'. Verify your rclone remote and network."
  fi
  rm -rf -- "${tmp_dir}"
  return "${rc}"
}

# --- 2. Usage ---

store_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} COMMAND [POSITIONAL ...] [--flag=VALUE ...]
Canonical: desklet store (short command: dstore)

Inspect, sync, back up, and restore \$PASSWORD_STORE_DIR across Git hosts
(GitHub, GitLab, Gitea, self-hosted SSH, multi-mirror) and optional rclone cloud storage.

Commands:
  describe   Print store path, Git remotes, tracking status, and backup target
  sync       Pull-rebase primary remote, push primary and mirrors, and optionally back up
  backup     Upload a standalone Git bundle (GPG-encrypted by default) via rclone
  restore    Restore store from an rclone backup bundle into a new directory

Run \`${DESKLET_PROG} COMMAND --help\` for command-specific flags.
EOF
}

store_describe_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} describe [--remote=NAME] [--mirrors=LIST] [--backup-remote=REMOTE]

Print store, Git remote, tracking status, and backup configuration to stdout.
EOF
}

store_sync_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} sync [--remote=NAME] [--mirrors=LIST]
                          [--backup | --no-backup] [--backup-remote=REMOTE]
                          [--backup-name=NAME] [--encrypt | --no-encrypt]
                          [--quiet | --no-quiet]

Synchronize \$PASSWORD_STORE_DIR with primary Git remote, optional Git mirrors,
and optional rclone cloud backup.

Flags:
  --remote=NAME              Primary Git remote (default: DESKLETS_PASS_REMOTE or origin)
  --mirrors=LIST             Extra Git remotes (comma/space-separated; default: DESKLETS_PASS_MIRRORS)
  --backup / --no-backup     Run rclone backup if backup remote is configured (default: --backup)
  --backup-remote=REMOTE     Override DESKLETS_PASS_BACKUP_REMOTE
  --backup-name=NAME         Override DESKLETS_PASS_BACKUP_NAME
  --encrypt / --no-encrypt   GPG-encrypt backup bundle using .gpg-id (default: DESKLETS_PASS_BACKUP_ENCRYPT=1)
  --quiet / --no-quiet       Suppress stdout summary and no-op silently if Git is unconfigured
  -h, --help                 Show this help message
EOF
}

store_backup_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} backup [--backup-remote=REMOTE] [--backup-name=NAME]
                            [--encrypt | --no-encrypt] [--quiet | --no-quiet]

Create a full \`git bundle\` of \$PASSWORD_STORE_DIR and upload it via rclone.
EOF
}

store_restore_usage() {
  cat <<EOF
Usage: ${DESKLET_PROG} restore DEST [--backup-remote=REMOTE] [--backup-name=NAME]
                             [--encrypt | --no-encrypt] [--quiet | --no-quiet]

Download the backup bundle from rclone, decrypt if encrypted, and clone into DEST.
EOF
}

# --- 3. Command Handlers ---

store_cmd_describe() {
  local cmd_path="${DESKLET_PROG} describe"
  local store_dir="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  local remote="${DESKLETS_PASS_REMOTE:-origin}"
  local mirrors_raw="${DESKLETS_PASS_MIRRORS:-}"
  local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
  local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
  local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"

  while (( $# > 0 )); do
    case "$1" in
      --remote=*) remote="${1#*=}"; shift ;;
      --remote) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; remote="$2"; shift 2 ;;
      --mirrors=*) mirrors_raw="${1#*=}"; shift ;;
      --mirrors) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; mirrors_raw="$2"; shift 2 ;;
      --backup-remote=*) backup_remote="${1#*=}"; shift ;;
      --backup-remote) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_remote="$2"; shift 2 ;;
      -h|--help) store_describe_usage; return 0 ;;
      *)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
    esac
  done

  desklets_cli_require "${cmd_path}" git || return 1
  printf 'store:   %s\n' "${store_dir}"

  if [[ ! -d "${store_dir}/.git" ]]; then
    printf 'git:     not initialized\n'
  else
    local branch
    branch="$(git -C "${store_dir}" symbolic-ref --short HEAD 2>/dev/null || printf 'detached')"
    printf 'branch:  %s\n' "${branch}"
    printf 'primary: %s (%s)\n' "${remote}" \
      "$(git -C "${store_dir}" remote get-url "${remote}" 2>/dev/null || printf 'not configured')"

    local mirrors=()
    local m
    mapfile -t mirrors < <(store_parse_mirrors "${mirrors_raw}" "${remote}")
    for m in "${mirrors[@]}"; do
      printf 'mirror:  %s (%s)\n' "${m}" \
        "$(git -C "${store_dir}" remote get-url "${m}" 2>/dev/null || printf 'not configured')"
    done

    local upstream counts ahead behind
    if upstream="$(git -C "${store_dir}" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"; then
      counts="$(git -C "${store_dir}" rev-list --left-right --count "${upstream}...HEAD" 2>/dev/null || printf '0\t0')"
      read -r behind ahead <<< "${counts}"
      printf 'track:   %s (ahead %s, behind %s)\n' "${upstream}" "${ahead}" "${behind}"
    else
      printf 'track:   none\n'
    fi
  fi

  if [[ -n "${backup_remote}" ]]; then
    printf 'backup:  %s (encrypt=%s)\n' \
      "$(store_backup_object_path "${backup_remote}" "${backup_name}" "${encrypt}")" "${encrypt}"
  else
    printf 'backup:  not configured\n'
  fi
}

store_cmd_sync() {
  local cmd_path="${DESKLET_PROG} sync"
  local store_dir="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  local remote="${DESKLETS_PASS_REMOTE:-origin}"
  local mirrors_raw="${DESKLETS_PASS_MIRRORS:-}"
  local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
  local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
  local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"
  local do_backup=1
  local quiet=0

  while (( $# > 0 )); do
    case "$1" in
      --remote=*) remote="${1#*=}"; shift ;;
      --remote) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; remote="$2"; shift 2 ;;
      --mirrors=*) mirrors_raw="${1#*=}"; shift ;;
      --mirrors) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; mirrors_raw="$2"; shift 2 ;;
      --backup-remote=*) backup_remote="${1#*=}"; shift ;;
      --backup-remote) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_remote="$2"; shift 2 ;;
      --backup-name=*) backup_name="${1#*=}"; shift ;;
      --backup-name) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_name="$2"; shift 2 ;;
      --backup) do_backup=1; shift ;;
      --no-backup) do_backup=0; shift ;;
      --encrypt) encrypt=1; shift ;;
      --no-encrypt) encrypt=0; shift ;;
      --quiet|-q) quiet=1; shift ;;
      --no-quiet) quiet=0; shift ;;
      -h|--help) store_sync_usage; return 0 ;;
      *)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
    esac
  done

  desklets_cli_require "${cmd_path}" git flock || return 1

  if [[ ! -d "${store_dir}/.git" ]]; then
    (( quiet == 1 )) && return 0
    desklets_cmd_err "${cmd_path}" \
      "'${store_dir}' is not a Git repository. Run 'pass git init' to initialize it."
    return 1
  fi

  if ! git -C "${store_dir}" remote get-url "${remote}" >/dev/null 2>&1; then
    (( quiet == 1 )) && return 0
    desklets_cmd_err "${cmd_path}" \
      "Git remote '${remote}' is not configured. Run 'pass git remote add ${remote} <url>'."
    return 1
  fi

  local lock_file sync_lock_fd
  lock_file="$(store_lock_file)"
  exec {sync_lock_fd}>"${lock_file}"
  if ! flock -n "${sync_lock_fd}"; then
    exec {sync_lock_fd}>&-
    (( quiet == 1 )) || printf 'Sync already in progress\n'
    return 0
  fi

  export GIT_TERMINAL_PROMPT=0
  export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"

  local branch
  branch="$(git -C "${store_dir}" symbolic-ref --short HEAD 2>/dev/null || true)"
  if [[ -z "${branch}" ]]; then
    exec {sync_lock_fd}>&-
    desklets_cmd_err "${cmd_path}" \
      "detached HEAD in '${store_dir}'. Check out a branch before syncing."
    return 1
  fi

  if ! git -C "${store_dir}" fetch --prune "${remote}" >/dev/null 2>&1; then
    exec {sync_lock_fd}>&-
    desklets_cmd_err "${cmd_path}" \
      "could not fetch from '${remote}'. Check network connectivity and SSH authentication."
    return 1
  fi

  if git -C "${store_dir}" show-ref --verify --quiet "refs/remotes/${remote}/${branch}"; then
    if ! git -C "${store_dir}" pull --rebase --autostash "${remote}" "${branch}" >/dev/null 2>&1; then
      git -C "${store_dir}" rebase --abort >/dev/null 2>&1 || true
      exec {sync_lock_fd}>&-
      desklets_cmd_err "${cmd_path}" \
        "rebase conflict while pulling '${remote}/${branch}'. Resolve the conflict manually in '${store_dir}'."
      return 1
    fi
  fi

  if ! git -C "${store_dir}" push -u "${remote}" "${branch}" >/dev/null 2>&1; then
    exec {sync_lock_fd}>&-
    desklets_cmd_err "${cmd_path}" \
      "could not push to '${remote}'. Verify remote permissions and network connectivity."
    return 1
  fi

  local mirrors=()
  local failed_mirrors=()
  local mirror
  mapfile -t mirrors < <(store_parse_mirrors "${mirrors_raw}" "${remote}")
  for mirror in "${mirrors[@]}"; do
    if ! git -C "${store_dir}" remote get-url "${mirror}" >/dev/null 2>&1; then
      failed_mirrors+=("${mirror}(missing)")
      continue
    fi
    if ! git -C "${store_dir}" push "${mirror}" "${branch}" >/dev/null 2>&1; then
      failed_mirrors+=("${mirror}")
    fi
  done

  if (( ${#failed_mirrors[@]} > 0 )); then
    exec {sync_lock_fd}>&-
    desklets_cmd_err "${cmd_path}" \
      "synced '${remote}', but mirror push failed for: ${failed_mirrors[*]}. Verify each mirror remote URL and retry."
    return 1
  fi

  local backup_note=""
  if (( do_backup == 1 )) && [[ -n "${backup_remote}" ]]; then
    if ! store_run_backup "${cmd_path}" "${store_dir}" "${backup_remote}" "${backup_name}" "${encrypt}"; then
      exec {sync_lock_fd}>&-
      return 1
    fi
    backup_note=" + backup"
  fi

  exec {sync_lock_fd}>&-

  if (( quiet == 0 )); then
    if (( ${#mirrors[@]} > 0 )); then
      printf 'Synced %s + %s mirror(s)%s\n' "${remote}" "${#mirrors[@]}" "${backup_note}"
    else
      printf 'Synced %s%s\n' "${remote}" "${backup_note}"
    fi
  fi
}

store_cmd_backup() {
  local cmd_path="${DESKLET_PROG} backup"
  local store_dir="${PASSWORD_STORE_DIR:-${HOME}/.password-store}"
  local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
  local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
  local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"
  local quiet=0

  while (( $# > 0 )); do
    case "$1" in
      --backup-remote=*) backup_remote="${1#*=}"; shift ;;
      --backup-remote) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_remote="$2"; shift 2 ;;
      --backup-name=*) backup_name="${1#*=}"; shift ;;
      --backup-name) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_name="$2"; shift 2 ;;
      --encrypt) encrypt=1; shift ;;
      --no-encrypt) encrypt=0; shift ;;
      --quiet|-q) quiet=1; shift ;;
      --no-quiet) quiet=0; shift ;;
      -h|--help) store_backup_usage; return 0 ;;
      *)
        desklets_usage_err "${cmd_path}" \
          "unknown flag '$1'. Run '${cmd_path} --help' for usage."
        return 2
        ;;
    esac
  done

  desklets_cli_require "${cmd_path}" git flock || return 1

  local lock_file sync_lock_fd
  lock_file="$(store_lock_file)"
  exec {sync_lock_fd}>"${lock_file}"
  if ! flock -w 15 "${sync_lock_fd}"; then
    exec {sync_lock_fd}>&-
    desklets_cmd_err "${cmd_path}" \
      "another store sync holds the lock. Wait and retry."
    return 1
  fi

  if ! store_run_backup "${cmd_path}" "${store_dir}" "${backup_remote}" "${backup_name}" "${encrypt}"; then
    exec {sync_lock_fd}>&-
    return 1
  fi
  exec {sync_lock_fd}>&-

  if (( quiet == 0 )); then
    local dest
    dest="$(store_backup_object_path "${backup_remote}" "${backup_name}" "${encrypt}")"
    if [[ "${encrypt}" == "1" ]]; then
      printf 'Encrypted backup uploaded to %s\n' "${dest}"
    else
      printf 'Backup uploaded to %s\n' "${dest}"
    fi
  fi
}

store_cmd_restore() {
  local cmd_path="${DESKLET_PROG} restore"
  local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
  local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
  local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"
  local quiet=0
  local dest_dir=""

  while (( $# > 0 )); do
    case "$1" in
      --backup-remote=*) backup_remote="${1#*=}"; shift ;;
      --backup-remote) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_remote="$2"; shift 2 ;;
      --backup-name=*) backup_name="${1#*=}"; shift ;;
      --backup-name) desklets_need_val "${cmd_path}" "$1" "$#" || return 2; backup_name="$2"; shift 2 ;;
      --encrypt) encrypt=1; shift ;;
      --no-encrypt) encrypt=0; shift ;;
      --quiet|-q) quiet=1; shift ;;
      --no-quiet) quiet=0; shift ;;
      -h|--help) store_restore_usage; return 0 ;;
      --)
        shift
        while (( $# > 0 )); do
          if [[ -n "${dest_dir}" ]]; then
            desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
            return 2
          fi
          dest_dir="$1"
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
        if [[ -n "${dest_dir}" ]]; then
          desklets_usage_err "${cmd_path}" "unexpected positional argument '$1'."
          return 2
        fi
        dest_dir="$1"
        shift
        ;;
    esac
  done

  if [[ -z "${dest_dir}" ]]; then
    desklets_usage_err "${cmd_path}" "DEST directory is required. Run '${cmd_path} --help' for usage."
    return 2
  fi
  if [[ -z "${backup_remote}" ]]; then
    desklets_cmd_err "${cmd_path}" \
      "backup remote is not set. Set DESKLETS_PASS_BACKUP_REMOTE or pass --backup-remote=REMOTE."
    return 1
  fi
  desklets_cli_require "${cmd_path}" git rclone || return 1

  if [[ -e "${dest_dir}" ]]; then
    if [[ ! -d "${dest_dir}" ]] || [[ -n "$(ls -A "${dest_dir}" 2>/dev/null || true)" ]]; then
      desklets_cmd_err "${cmd_path}" \
        "destination '${dest_dir}' already exists and is not empty. Choose a new or empty directory."
      return 1
    fi
  fi

  local tmp_dir src downloaded bundle
  if ! tmp_dir="$(mktemp -d)"; then
    desklets_cmd_err "${cmd_path}" "could not create temporary directory."
    return 1
  fi

  src="$(store_backup_object_path "${backup_remote}" "${backup_name}" "${encrypt}")"
  downloaded="${tmp_dir}/downloaded"
  if ! rclone copyto "${src}" "${downloaded}" >/dev/null 2>&1; then
    rm -rf -- "${tmp_dir}"
    desklets_cmd_err "${cmd_path}" \
      "rclone download failed for '${src}'. Verify the remote path and network."
    return 1
  fi

  if [[ "${encrypt}" == "1" ]]; then
    if ! command -v gpg >/dev/null 2>&1; then
      rm -rf -- "${tmp_dir}"
      desklets_cmd_err "${cmd_path}" \
        "missing required command 'gpg'. Install gnupg or pass --no-encrypt."
      return 1
    fi
    bundle="${tmp_dir}/store.bundle"
    if ! gpg --batch --yes -d -o "${bundle}" "${downloaded}" >/dev/null 2>&1; then
      rm -rf -- "${tmp_dir}"
      desklets_cmd_err "${cmd_path}" \
        "could not GPG-decrypt '${src}'. Verify your secret key is in the keyring."
      return 1
    fi
  else
    bundle="${downloaded}"
  fi

  mkdir -p "$(dirname -- "${dest_dir}")"
  if ! git clone "${bundle}" "${dest_dir}" >/dev/null 2>&1; then
    rm -rf -- "${tmp_dir}"
    desklets_cmd_err "${cmd_path}" \
      "could not clone repository from backup bundle into '${dest_dir}'."
    return 1
  fi
  git -C "${dest_dir}" remote remove origin >/dev/null 2>&1 || true
  rm -rf -- "${tmp_dir}"

  (( quiet == 1 )) || printf 'Restored store to %s\n' "${dest_dir}"
}

# --- 4. Group Router ---

#######################################
# Route `store` / `dstore` subcommands to their handlers.
# Globals:
#   DESKLET_PROG
# Arguments:
#   $@: Subcommand and flags.
# Returns:
#   Exit status of the executed subcommand.
#######################################
group_store_main() {
  if (( $# == 0 )); then
    store_usage
    return 0
  fi

  local cmd="$1"
  shift
  case "${cmd}" in
    -h|--help) store_usage ;;
    describe) store_cmd_describe "$@" ;;
    sync) store_cmd_sync "$@" ;;
    backup) store_cmd_backup "$@" ;;
    restore) store_cmd_restore "$@" ;;
    *)
      desklets_usage_err "${DESKLET_PROG}" \
        "unknown command '${cmd}'. Run '${DESKLET_PROG} --help' for usage."
      ;;
  esac
}

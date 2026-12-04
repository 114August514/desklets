#!/usr/bin/env bash
# desklet store group: describe | sync | backup | restore

store_usage() {
    cat <<'EOF'
Usage: desklet store COMMAND [POSITIONAL ...] [--flag=VALUE ...]

Inspect, sync, back up, and restore $PASSWORD_STORE_DIR across Git hosts
(GitHub, GitLab, Gitea, self-hosted SSH, multi-mirror) and optional rclone cloud storage.

Commands:
  describe   Print store path, Git remotes, tracking status, and backup target
  sync       Pull-rebase primary remote, push primary & mirrors, and optionally back up
  backup     Upload a standalone Git bundle (GPG-encrypted by default) via rclone
  restore    Restore store from an rclone backup bundle into a new directory

Run `desklet store COMMAND --help` for command-specific flags.
EOF
}

store_describe_usage() {
    cat <<'EOF'
Usage: desklet store describe [--remote=NAME] [--mirrors=LIST] [--backup-remote=REMOTE]

Print store, Git remote, tracking status, and backup configuration to stdout.
EOF
}

store_sync_usage() {
    cat <<'EOF'
Usage: desklet store sync [--remote=NAME] [--mirrors=LIST]
                          [--backup | --no-backup] [--backup-remote=REMOTE]
                          [--backup-name=NAME] [--encrypt | --no-encrypt]
                          [--quiet | --no-quiet]

Synchronize $PASSWORD_STORE_DIR with primary Git remote, optional Git mirrors,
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
    cat <<'EOF'
Usage: desklet store backup [--backup-remote=REMOTE] [--backup-name=NAME]
                            [--encrypt | --no-encrypt] [--quiet | --no-quiet]

Create a full `git bundle` of $PASSWORD_STORE_DIR and upload it via rclone.
EOF
}

store_restore_usage() {
    cat <<'EOF'
Usage: desklet store restore DEST [--backup-remote=REMOTE] [--backup-name=NAME]
                             [--encrypt | --no-encrypt] [--quiet | --no-quiet]

Download the backup bundle from rclone, decrypt if encrypted, and clone into DEST.
EOF
}

store_parse_mirrors() {
    local mirrors_raw="$1"
    local primary="$2"
    local normalized="${mirrors_raw//,/ }"
    local m

    for m in $normalized; do
        [[ -n "$m" && "$m" != "$primary" ]] || continue
        printf '%s\n' "$m"
    done
}

store_backup_object_path() {
    local backup_remote="$1"
    local backup_name="$2"
    local encrypt="$3"
    local base="${backup_remote%/}/$backup_name"

    if [[ "$encrypt" == "1" ]]; then
        printf '%s.gpg' "$base"
    else
        printf '%s' "$base"
    fi
}

store_run_backup() {
    local store_dir="$1"
    local backup_remote="$2"
    local backup_name="$3"
    local encrypt="$4"

    [[ -n "$backup_remote" ]] || { desklets_err "DESKLETS_PASS_BACKUP_REMOTE (--backup-remote) is not set"; return 1; }
    desklets_cli_require git rclone
    [[ -d "$store_dir/.git" ]] || { desklets_err "Not a Git repository: $store_dir"; return 1; }
    git -C "$store_dir" rev-parse --verify HEAD >/dev/null 2>&1 || { desklets_err "No Git commits to back up in $store_dir"; return 1; }

    local tmp_dir bundle payload dest rc=0
    tmp_dir="$(mktemp -d)"

    bundle="$tmp_dir/store.bundle"
    if ! git -C "$store_dir" bundle create "$bundle" --all >/dev/null 2>&1; then
        rm -rf -- "$tmp_dir"
        desklets_err "Failed to create Git bundle"
        return 1
    fi

    if [[ "$encrypt" == "1" ]]; then
        if ! command -v gpg >/dev/null 2>&1; then
            rm -rf -- "$tmp_dir"
            desklets_err "Missing required command(s): gpg"
            return 1
        fi
        local gpg_id_file="$store_dir/.gpg-id"
        if [[ ! -r "$gpg_id_file" ]]; then
            rm -rf -- "$tmp_dir"
            desklets_err "Missing $gpg_id_file for encrypted backup"
            return 1
        fi

        local recipients=() line
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"
            line="${line#"${line%%[![:space:]]*}"}"
            line="${line%"${line##*[![:space:]]}"}"
            [[ -n "$line" ]] || continue
            recipients+=(-r "$line")
        done < "$gpg_id_file"

        if (( ${#recipients[@]} == 0 )); then
            rm -rf -- "$tmp_dir"
            desklets_err "No GPG recipients found in $gpg_id_file"
            return 1
        fi

        payload="$tmp_dir/payload.gpg"
        if ! gpg --batch --yes --trust-model always --encrypt "${recipients[@]}" -o "$payload" "$bundle" >/dev/null 2>&1; then
            rm -rf -- "$tmp_dir"
            desklets_err "GPG encryption of backup bundle failed"
            return 1
        fi
    else
        payload="$bundle"
    fi

    dest="$(store_backup_object_path "$backup_remote" "$backup_name" "$encrypt")"
    if ! rclone copyto "$payload" "$dest" >/dev/null 2>&1; then
        rc=1
        desklets_err "rclone upload failed: $dest"
    fi
    rm -rf -- "$tmp_dir"
    return "$rc"
}

store_cmd_describe() {
    local store_dir="${PASSWORD_STORE_DIR:-$HOME/.password-store}"
    local remote="${DESKLETS_PASS_REMOTE:-origin}"
    local mirrors_raw="${DESKLETS_PASS_MIRRORS:-}"
    local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
    local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
    local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"

    while (( $# > 0 )); do
        case "$1" in
            --remote=*) remote="${1#*=}"; shift ;;
            --remote) [[ $# -ge 2 ]] || { desklets_err "desklet store describe: --remote requires a value"; return 2; }; remote="$2"; shift 2 ;;
            --mirrors=*) mirrors_raw="${1#*=}"; shift ;;
            --mirrors) [[ $# -ge 2 ]] || { desklets_err "desklet store describe: --mirrors requires a value"; return 2; }; mirrors_raw="$2"; shift 2 ;;
            --backup-remote=*) backup_remote="${1#*=}"; shift ;;
            --backup-remote) [[ $# -ge 2 ]] || { desklets_err "desklet store describe: --backup-remote requires a value"; return 2; }; backup_remote="$2"; shift 2 ;;
            -h|--help) store_describe_usage; return 0 ;;
            *)
                desklets_err "desklet store describe: unknown flag '$1'"
                return 2
                ;;
        esac
    done

    desklets_cli_require git
    printf 'store:   %s\n' "$store_dir"

    if [[ ! -d "$store_dir/.git" ]]; then
        printf 'git:     not initialized\n'
    else
        local branch
        branch="$(git -C "$store_dir" symbolic-ref --short HEAD 2>/dev/null || printf 'detached')"
        printf 'branch:  %s\n' "$branch"
        printf 'primary: %s (%s)\n' "$remote" "$(git -C "$store_dir" remote get-url "$remote" 2>/dev/null || printf 'not configured')"

        local mirrors=() m
        mapfile -t mirrors < <(store_parse_mirrors "$mirrors_raw" "$remote")
        for m in "${mirrors[@]}"; do
            printf 'mirror:  %s (%s)\n' "$m" "$(git -C "$store_dir" remote get-url "$m" 2>/dev/null || printf 'not configured')"
        done

        local upstream counts ahead behind
        if upstream="$(git -C "$store_dir" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"; then
            counts="$(git -C "$store_dir" rev-list --left-right --count "${upstream}...HEAD" 2>/dev/null || printf '0\t0')"
            read -r behind ahead <<< "$counts"
            printf 'track:   %s (ahead %s, behind %s)\n' "$upstream" "$ahead" "$behind"
        else
            printf 'track:   none\n'
        fi
    fi

    if [[ -n "$backup_remote" ]]; then
        printf 'backup:  %s (encrypt=%s)\n' "$(store_backup_object_path "$backup_remote" "$backup_name" "$encrypt")" "$encrypt"
    else
        printf 'backup:  not configured\n'
    fi
}

store_cmd_sync() {
    local store_dir="${PASSWORD_STORE_DIR:-$HOME/.password-store}"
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
            --remote) [[ $# -ge 2 ]] || { desklets_err "desklet store sync: --remote requires a value"; return 2; }; remote="$2"; shift 2 ;;
            --mirrors=*) mirrors_raw="${1#*=}"; shift ;;
            --mirrors) [[ $# -ge 2 ]] || { desklets_err "desklet store sync: --mirrors requires a value"; return 2; }; mirrors_raw="$2"; shift 2 ;;
            --backup-remote=*) backup_remote="${1#*=}"; shift ;;
            --backup-remote) [[ $# -ge 2 ]] || { desklets_err "desklet store sync: --backup-remote requires a value"; return 2; }; backup_remote="$2"; shift 2 ;;
            --backup-name=*) backup_name="${1#*=}"; shift ;;
            --backup-name) [[ $# -ge 2 ]] || { desklets_err "desklet store sync: --backup-name requires a value"; return 2; }; backup_name="$2"; shift 2 ;;
            --backup) do_backup=1; shift ;;
            --no-backup) do_backup=0; shift ;;
            --encrypt) encrypt=1; shift ;;
            --no-encrypt) encrypt=0; shift ;;
            --quiet|-q) quiet=1; shift ;;
            --no-quiet) quiet=0; shift ;;
            -h|--help) store_sync_usage; return 0 ;;
            *)
                desklets_err "desklet store sync: unknown flag '$1'"
                return 2
                ;;
        esac
    done

    desklets_cli_require git flock

    local lock_file="$XDG_RUNTIME_DIR/desklets-pass-sync.lock"
    local sync_lock_fd
    exec {sync_lock_fd}>"$lock_file"
    if ! flock -n "$sync_lock_fd"; then
        exec {sync_lock_fd}>&-
        (( quiet == 1 )) || printf 'Sync already in progress\n'
        return 0
    fi

    if [[ ! -d "$store_dir/.git" ]]; then
        exec {sync_lock_fd}>&-
        if (( quiet == 1 )); then
            return 0
        fi
        desklets_err "Not a Git repository: $store_dir"
        return 1
    fi

    if ! git -C "$store_dir" remote get-url "$remote" >/dev/null 2>&1; then
        exec {sync_lock_fd}>&-
        if (( quiet == 1 )); then
            return 0
        fi
        desklets_err "Git remote '$remote' is not configured"
        return 1
    fi

    export GIT_TERMINAL_PROMPT=0
    export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"

    local branch
    branch="$(git -C "$store_dir" symbolic-ref --short HEAD 2>/dev/null || true)"
    if [[ -z "$branch" ]]; then
        exec {sync_lock_fd}>&-
        desklets_err "Detached HEAD in $store_dir; checkout a branch first"
        return 1
    fi

    if ! git -C "$store_dir" fetch --prune "$remote" >/dev/null 2>&1; then
        exec {sync_lock_fd}>&-
        desklets_err "Failed to fetch from '$remote'"
        return 1
    fi

    if git -C "$store_dir" show-ref --verify --quiet "refs/remotes/$remote/$branch"; then
        if ! git -C "$store_dir" pull --rebase --autostash "$remote" "$branch" >/dev/null 2>&1; then
            git -C "$store_dir" rebase --abort >/dev/null 2>&1 || true
            exec {sync_lock_fd}>&-
            desklets_err "Rebase conflict while pulling '$remote/$branch'; resolve manually in $store_dir"
            return 1
        fi
    fi

    if ! git -C "$store_dir" push -u "$remote" "$branch" >/dev/null 2>&1; then
        exec {sync_lock_fd}>&-
        desklets_err "Failed to push to '$remote'"
        return 1
    fi

    local mirrors=() failed_mirrors=() mirror
    mapfile -t mirrors < <(store_parse_mirrors "$mirrors_raw" "$remote")
    for mirror in "${mirrors[@]}"; do
        if ! git -C "$store_dir" remote get-url "$mirror" >/dev/null 2>&1; then
            failed_mirrors+=("$mirror(missing)")
            continue
        fi
        if ! git -C "$store_dir" push "$mirror" "$branch" >/dev/null 2>&1; then
            failed_mirrors+=("$mirror")
        fi
    done

    if (( ${#failed_mirrors[@]} > 0 )); then
        exec {sync_lock_fd}>&-
        desklets_err "Synced '$remote', but mirror push failed for: ${failed_mirrors[*]}"
        return 1
    fi

    local backup_note=""
    if (( do_backup == 1 )) && [[ -n "$backup_remote" ]]; then
        if ! store_run_backup "$store_dir" "$backup_remote" "$backup_name" "$encrypt"; then
            exec {sync_lock_fd}>&-
            return 1
        fi
        backup_note=" + backup"
    fi

    exec {sync_lock_fd}>&-

    if (( quiet == 0 )); then
        if (( ${#mirrors[@]} > 0 )); then
            printf 'Synced %s + %s mirror(s)%s\n' "$remote" "${#mirrors[@]}" "$backup_note"
        else
            printf 'Synced %s%s\n' "$remote" "$backup_note"
        fi
    fi
}

store_cmd_backup() {
    local store_dir="${PASSWORD_STORE_DIR:-$HOME/.password-store}"
    local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
    local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
    local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"
    local quiet=0

    while (( $# > 0 )); do
        case "$1" in
            --backup-remote=*) backup_remote="${1#*=}"; shift ;;
            --backup-remote) [[ $# -ge 2 ]] || { desklets_err "desklet store backup: --backup-remote requires a value"; return 2; }; backup_remote="$2"; shift 2 ;;
            --backup-name=*) backup_name="${1#*=}"; shift ;;
            --backup-name) [[ $# -ge 2 ]] || { desklets_err "desklet store backup: --backup-name requires a value"; return 2; }; backup_name="$2"; shift 2 ;;
            --encrypt) encrypt=1; shift ;;
            --no-encrypt) encrypt=0; shift ;;
            --quiet|-q) quiet=1; shift ;;
            --no-quiet) quiet=0; shift ;;
            -h|--help) store_backup_usage; return 0 ;;
            *)
                desklets_err "desklet store backup: unknown flag '$1'"
                return 2
                ;;
        esac
    done

    desklets_cli_require git flock

    local lock_file="$XDG_RUNTIME_DIR/desklets-pass-sync.lock"
    local sync_lock_fd
    exec {sync_lock_fd}>"$lock_file"
    if ! flock -n "$sync_lock_fd"; then
        exec {sync_lock_fd}>&-
        (( quiet == 1 )) || printf 'Sync already in progress\n'
        return 0
    fi

    if ! store_run_backup "$store_dir" "$backup_remote" "$backup_name" "$encrypt"; then
        exec {sync_lock_fd}>&-
        return 1
    fi
    exec {sync_lock_fd}>&-

    if (( quiet == 0 )); then
        local dest
        dest="$(store_backup_object_path "$backup_remote" "$backup_name" "$encrypt")"
        if [[ "$encrypt" == "1" ]]; then
            printf 'Encrypted backup uploaded to %s\n' "$dest"
        else
            printf 'Backup uploaded to %s\n' "$dest"
        fi
    fi
}

store_cmd_restore() {
    local backup_remote="${DESKLETS_PASS_BACKUP_REMOTE:-}"
    local backup_name="${DESKLETS_PASS_BACKUP_NAME:-password-store.bundle}"
    local encrypt="${DESKLETS_PASS_BACKUP_ENCRYPT:-1}"
    local quiet=0
    local dest_dir=""

    while (( $# > 0 )); do
        case "$1" in
            --backup-remote=*) backup_remote="${1#*=}"; shift ;;
            --backup-remote) [[ $# -ge 2 ]] || { desklets_err "desklet store restore: --backup-remote requires a value"; return 2; }; backup_remote="$2"; shift 2 ;;
            --backup-name=*) backup_name="${1#*=}"; shift ;;
            --backup-name) [[ $# -ge 2 ]] || { desklets_err "desklet store restore: --backup-name requires a value"; return 2; }; backup_name="$2"; shift 2 ;;
            --encrypt) encrypt=1; shift ;;
            --no-encrypt) encrypt=0; shift ;;
            --quiet|-q) quiet=1; shift ;;
            --no-quiet) quiet=0; shift ;;
            -h|--help) store_restore_usage; return 0 ;;
            --)
                shift
                while (( $# > 0 )); do
                    if [[ -n "$dest_dir" ]]; then
                        desklets_err "desklet store restore: unexpected positional argument '$1'"
                        return 2
                    fi
                    dest_dir="$1"
                    shift
                done
                break
                ;;
            -*)
                desklets_err "desklet store restore: unknown flag '$1'"
                return 2
                ;;
            *)
                if [[ -n "$dest_dir" ]]; then
                    desklets_err "desklet store restore: unexpected positional argument '$1'"
                    return 2
                fi
                dest_dir="$1"
                shift
                ;;
        esac
    done

    if [[ -z "$dest_dir" ]]; then
        desklets_err "desklet store restore: DEST directory is required"
        return 2
    fi
    [[ -n "$backup_remote" ]] || { desklets_err "DESKLETS_PASS_BACKUP_REMOTE (--backup-remote) is not set"; return 1; }
    desklets_cli_require git rclone

    if [[ -e "$dest_dir" ]]; then
        if [[ ! -d "$dest_dir" ]] || [[ -n "$(ls -A "$dest_dir" 2>/dev/null || true)" ]]; then
            desklets_err "Destination exists and is not empty: $dest_dir"
            return 1
        fi
    fi

    local tmp_dir src downloaded bundle
    tmp_dir="$(mktemp -d)"

    src="$(store_backup_object_path "$backup_remote" "$backup_name" "$encrypt")"
    downloaded="$tmp_dir/downloaded"
    if ! rclone copyto "$src" "$downloaded" >/dev/null 2>&1; then
        rm -rf -- "$tmp_dir"
        desklets_err "rclone download failed: $src"
        return 1
    fi

    if [[ "$encrypt" == "1" ]]; then
        if ! command -v gpg >/dev/null 2>&1; then
            rm -rf -- "$tmp_dir"
            desklets_err "Missing required command(s): gpg"
            return 1
        fi
        bundle="$tmp_dir/store.bundle"
        if ! gpg --batch --yes -d -o "$bundle" "$downloaded" >/dev/null 2>&1; then
            rm -rf -- "$tmp_dir"
            desklets_err "GPG decryption failed for $src"
            return 1
        fi
    else
        bundle="$downloaded"
    fi

    mkdir -p "$(dirname -- "$dest_dir")"
    if ! git clone "$bundle" "$dest_dir" >/dev/null 2>&1; then
        rm -rf -- "$tmp_dir"
        desklets_err "git clone failed from backup bundle"
        return 1
    fi
    rm -rf -- "$tmp_dir"

    (( quiet == 1 )) || printf 'Restored store to %s\n' "$dest_dir"
}

group_store_main() {
    if (( $# == 0 )); then
        store_usage
        return 0
    fi

    local cmd="$1"
    shift
    case "$cmd" in
        -h|--help) store_usage ;;
        describe) store_cmd_describe "$@" ;;
        sync) store_cmd_sync "$@" ;;
        backup) store_cmd_backup "$@" ;;
        restore) store_cmd_restore "$@" ;;
        *)
            desklets_err "desklet store: unknown command '$cmd'. Run 'desklet store --help' for usage."
            return 2
            ;;
    esac
}

#!/usr/bin/env bash
# Isolated offline CLI and UI smoke regression suite for desklets.
# Never touches real ~/.password-store or ~/.gnupg.

set -euo pipefail

readonly REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
readonly DESKLET="$REPO_DIR/cli/desklet"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

assert_eq() {
    local actual="$1"
    local expected="$2"
    local msg="$3"
    if [[ "$actual" != "$expected" ]]; then
        printf 'FAIL [%s]: expected %q, got %q\n' "$msg" "$expected" "$actual" >&2
        exit 1
    fi
}

assert_rc() {
    local expected_rc="$1"
    local msg="$2"
    shift 2
    local rc=0
    "$@" >/dev/null 2>&1 || rc=$?
    if (( rc != expected_rc )); then
        printf 'FAIL [%s]: expected exit %s, got %s\n' "$msg" "$expected_rc" "$rc" >&2
        exit 1
    fi
}

# 1. Syntax check across all shell files
bash -n \
    "$REPO_DIR/install.sh" \
    "$REPO_DIR/lib/common.sh" \
    "$REPO_DIR/cli/desklet" \
    "$REPO_DIR/cli/groups/secrets.sh" \
    "$REPO_DIR/cli/groups/otp.sh" \
    "$REPO_DIR/cli/groups/store.sh" \
    "$REPO_DIR/scripts/sync-readme.sh" \
    "$REPO_DIR/tests/test_cli.sh" \
    "$REPO_DIR/widgets/pass-menu/pass-menu" \
    "$REPO_DIR/widgets/pass-otp-menu/pass-otp-menu"

# 2. Help / usage and exit code 2 validation
assert_rc 0 "desklet bare" "$DESKLET"
assert_rc 0 "desklet --help" "$DESKLET" --help
assert_rc 0 "desklet secrets bare" "$DESKLET" secrets
assert_rc 0 "desklet secrets --help" "$DESKLET" secrets --help
assert_rc 0 "desklet secrets list --help" "$DESKLET" secrets list --help
assert_rc 0 "desklet otp bare" "$DESKLET" otp
assert_rc 0 "desklet otp --help" "$DESKLET" otp --help
assert_rc 0 "desklet otp code --help" "$DESKLET" otp code --help
assert_rc 0 "desklet store bare" "$DESKLET" store
assert_rc 0 "desklet store --help" "$DESKLET" store --help
assert_rc 0 "desklet store sync --help" "$DESKLET" store sync --help

assert_rc 2 "unknown group" "$DESKLET" unknown-group
assert_rc 2 "unknown secrets cmd" "$DESKLET" secrets nope
assert_rc 2 "unknown otp cmd" "$DESKLET" otp nope
assert_rc 2 "unknown store cmd" "$DESKLET" store nope
assert_rc 2 "unknown flag secrets list" "$DESKLET" secrets list --bogus
assert_rc 2 "unknown flag store sync" "$DESKLET" store sync --bogus
assert_rc 2 "create missing NAME" "$DESKLET" secrets create
assert_rc 2 "create bad length" "$DESKLET" secrets create foo --length=abc

# 3. Install symlinks (desklet + dkl alias + widgets) and verify dkl symlink works
BIN_TEST="$TMP_ROOT/bin"
"$REPO_DIR/install.sh" --dir "$BIN_TEST" >/dev/null
test -L "$BIN_TEST/desklet"
test -L "$BIN_TEST/dkl"
test -L "$BIN_TEST/pass-menu"
test -L "$BIN_TEST/pass-otp-menu"
assert_rc 0 "dkl --help" "$BIN_TEST/dkl" --help

# 4. Flag parsing (--flag=val, --flag val, --no-flag, rightmost wins)
STORE_PLAIN="$TMP_ROOT/plain-store"
mkdir -p "$STORE_PLAIN/2fa" "$STORE_PLAIN/work"
touch "$STORE_PLAIN/alpha.gpg" "$STORE_PLAIN/work/ssh.gpg" "$STORE_PLAIN/2fa/github.gpg" "$STORE_PLAIN/2fa/aws.gpg"

out_default="$(PASSWORD_STORE_DIR="$STORE_PLAIN" "$DESKLET" secrets list)"
assert_eq "$out_default" $'alpha\nwork/ssh' "secrets list default excludes 2fa"

out_all="$(PASSWORD_STORE_DIR="$STORE_PLAIN" "$DESKLET" secrets list --all)"
assert_eq "$out_all" $'2fa/aws\n2fa/github\nalpha\nwork/ssh' "secrets list --all"

out_rightmost="$(PASSWORD_STORE_DIR="$STORE_PLAIN" "$DESKLET" secrets list --all --no-all)"
assert_eq "$out_rightmost" $'alpha\nwork/ssh' "secrets list rightmost --no-all wins"

out_otp="$(PASSWORD_STORE_DIR="$STORE_PLAIN" "$DESKLET" otp list)"
assert_eq "$out_otp" $'aws\ngithub' "otp list"

# 5. Store describe, multi-mirror Git sync, mobile pull-rebase, rclone backup & restore
CLOUD_DIR="$TMP_ROOT/cloud"
mkdir -p "$CLOUD_DIR"
git init --bare "$TMP_ROOT/origin.git" >/dev/null
git init --bare "$TMP_ROOT/gitlab.git" >/dev/null

STORE_GIT="$TMP_ROOT/git-store"
git init -b main "$STORE_GIT" >/dev/null
git -C "$STORE_GIT" config user.name "Test"
git -C "$STORE_GIT" config user.email "test@example.com"
printf 'v1\n' > "$STORE_GIT/hello.txt"
git -C "$STORE_GIT" add hello.txt
git -C "$STORE_GIT" commit -m "init" >/dev/null
git -C "$STORE_GIT" remote add origin "$TMP_ROOT/origin.git"
git -C "$STORE_GIT" remote add gitlab "$TMP_ROOT/gitlab.git"

# Sync using spaced flags (--remote origin --mirrors gitlab) + rightmost override
sync_out="$(PASSWORD_STORE_DIR="$STORE_GIT" "$DESKLET" store sync --remote wrong --remote origin --mirrors gitlab --no-backup)"
assert_eq "$sync_out" "Synced origin + 1 mirror(s)" "store sync primary + mirror"
git --git-dir="$TMP_ROOT/origin.git" rev-parse --verify main >/dev/null
git --git-dir="$TMP_ROOT/gitlab.git" rev-parse --verify main >/dev/null

# Simulate mobile pushing commit to origin, then sync pulls & mirrors to gitlab
git clone "$TMP_ROOT/origin.git" "$TMP_ROOT/mobile" >/dev/null 2>&1
git -C "$TMP_ROOT/mobile" config user.name "Mobile"
git -C "$TMP_ROOT/mobile" config user.email "mobile@example.com"
printf 'mobile\n' > "$TMP_ROOT/mobile/from-mobile.txt"
git -C "$TMP_ROOT/mobile" add from-mobile.txt
git -C "$TMP_ROOT/mobile" commit -m "mobile commit" >/dev/null
git -C "$TMP_ROOT/mobile" push origin main >/dev/null 2>&1

PASSWORD_STORE_DIR="$STORE_GIT" "$DESKLET" store sync --mirrors=gitlab --backup --no-backup >/dev/null
test -f "$STORE_GIT/from-mobile.txt"
git --git-dir="$TMP_ROOT/gitlab.git" cat-file -e main:from-mobile.txt

# Describe output
desc_out="$(PASSWORD_STORE_DIR="$STORE_GIT" "$DESKLET" store describe --mirrors=gitlab --backup-remote="$CLOUD_DIR")"
grep -Fq "branch:  main" <<< "$desc_out"
grep -Fq "mirror:  gitlab" <<< "$desc_out"

# Backup & restore via rclone (--no-encrypt)
PASSWORD_STORE_DIR="$STORE_GIT" "$DESKLET" store backup --backup-remote="$CLOUD_DIR" --no-encrypt >/dev/null
test -f "$CLOUD_DIR/password-store.bundle"

RESTORED_DIR="$TMP_ROOT/restored"
"$DESKLET" store restore "$RESTORED_DIR" --backup-remote="$CLOUD_DIR" --no-encrypt >/dev/null
test -f "$RESTORED_DIR/hello.txt"
test -f "$RESTORED_DIR/from-mobile.txt"

# Quiet mode on non-git store exits 0 with empty stdout
quiet_out="$(PASSWORD_STORE_DIR="$STORE_PLAIN" "$DESKLET" store sync --quiet)"
assert_eq "$quiet_out" "" "store sync --quiet no-op on non-git"

# 6. Thin UI launcher cancel-exit smoke tests (non-git and git stores)
STUB_BIN="$TMP_ROOT/stub"
mkdir -p "$STUB_BIN"
cat > "$STUB_BIN/fuzzel" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$STUB_BIN/fuzzel"

PATH="$STUB_BIN:$PATH" PASSWORD_STORE_DIR="$STORE_PLAIN" DESKLETS_NOTIFY=0 "$BIN_TEST/pass-menu"
PATH="$STUB_BIN:$PATH" PASSWORD_STORE_DIR="$STORE_PLAIN" DESKLETS_NOTIFY=0 "$BIN_TEST/pass-otp-menu"
PATH="$STUB_BIN:$PATH" PASSWORD_STORE_DIR="$STORE_GIT" DESKLETS_NOTIFY=0 "$BIN_TEST/pass-menu"
PATH="$STUB_BIN:$PATH" PASSWORD_STORE_DIR="$STORE_GIT" DESKLETS_NOTIFY=0 "$BIN_TEST/pass-otp-menu"

# 7. Uninstall removes both canonical names and aliases
"$REPO_DIR/install.sh" --dir "$BIN_TEST" --uninstall >/dev/null
test ! -e "$BIN_TEST/desklet"
test ! -e "$BIN_TEST/dkl"
test ! -e "$BIN_TEST/pass-menu"
test ! -e "$BIN_TEST/pass-otp-menu"

printf 'ALL_CLI_TESTS_PASSED\n'

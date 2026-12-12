#!/usr/bin/env bash
# Isolated offline CLI, style, and UI smoke regression suite for desklets.
# Never touches real ~/.password-store or ~/.gnupg.

set -euo pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
readonly SCRIPT_PATH
REPO_DIR="$(cd "$(dirname "${SCRIPT_PATH}")/.." && pwd)"
readonly REPO_DIR
readonly DESKLET="${REPO_DIR}/cli/desklet"

TMP_ROOT="$(mktemp -d)"
readonly TMP_ROOT
trap 'rm -rf -- "${TMP_ROOT}"' EXIT

export XDG_RUNTIME_DIR="${TMP_ROOT}/run"
mkdir -p "${XDG_RUNTIME_DIR}"

assert_eq() {
  local actual="$1"
  local expected="$2"
  local msg="$3"

  if [[ "${actual}" != "${expected}" ]]; then
    printf 'FAIL [%s]: expected %q, got %q\n' "${msg}" "${expected}" "${actual}" >&2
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
    printf 'FAIL [%s]: expected exit %s, got %s\n' "${msg}" "${expected_rc}" "${rc}" >&2
    exit 1
  fi
}

main() {
  local shell_files=(
    "${REPO_DIR}/install.sh"
    "${REPO_DIR}/lib/common.sh"
    "${REPO_DIR}/cli/desklet"
    "${REPO_DIR}/cli/groups/secrets.sh"
    "${REPO_DIR}/cli/groups/otp.sh"
    "${REPO_DIR}/cli/groups/store.sh"
    "${REPO_DIR}/scripts/sync-readme.sh"
    "${REPO_DIR}/tests/test_cli.sh"
    "${REPO_DIR}/widgets/pass-menu/pass-menu"
    "${REPO_DIR}/widgets/pass-otp-menu/pass-otp-menu"
  )

  # 1. Per-file syntax & Google Shell Style static checks
  local sf
  for sf in "${shell_files[@]}"; do
    bash -n "${sf}"
  done
  if grep -En '^[[:space:]]*(readonly|local)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*="\$\(' "${shell_files[@]}"; then
    printf 'FAIL [style]: found readonly/local combined with command substitution\n' >&2
    exit 1
  fi
  if grep -n $'^\t' "${shell_files[@]}"; then
    printf 'FAIL [style]: found literal tab indentation\n' >&2
    exit 1
  fi

  # 2. Help / usage and exit code 2 validation
  assert_rc 0 "desklet bare" "${DESKLET}"
  assert_rc 0 "desklet --help" "${DESKLET}" --help
  assert_rc 0 "desklet secrets bare" "${DESKLET}" secrets
  assert_rc 0 "desklet secrets --help" "${DESKLET}" secrets --help
  assert_rc 0 "desklet secrets list --help" "${DESKLET}" secrets list --help
  assert_rc 0 "desklet otp bare" "${DESKLET}" otp
  assert_rc 0 "desklet otp --help" "${DESKLET}" otp --help
  assert_rc 0 "desklet otp code --help" "${DESKLET}" otp code --help
  assert_rc 0 "desklet store bare" "${DESKLET}" store
  assert_rc 0 "desklet store --help" "${DESKLET}" store --help
  assert_rc 0 "desklet store sync --help" "${DESKLET}" store sync --help

  assert_rc 2 "unknown group" "${DESKLET}" unknown-group
  assert_rc 2 "unknown secrets cmd" "${DESKLET}" secrets nope
  assert_rc 2 "unknown otp cmd" "${DESKLET}" otp nope
  assert_rc 2 "unknown store cmd" "${DESKLET}" store nope
  assert_rc 2 "unknown flag secrets list" "${DESKLET}" secrets list --bogus
  assert_rc 2 "unknown flag store sync" "${DESKLET}" store sync --bogus
  assert_rc 2 "create missing NAME" "${DESKLET}" secrets create
  assert_rc 2 "create bad length" "${DESKLET}" secrets create foo --length=abc
  assert_rc 2 "missing flag value" "${DESKLET}" secrets create foo --length

  # 3. Install symlinks (desklet, dpass, dotp, dstore, pass-menu, pass-otp-menu; not dkl)
  local bin_test="${TMP_ROOT}/bin"
  "${REPO_DIR}/install.sh" --dir "${bin_test}" >/dev/null
  test -L "${bin_test}/desklet"
  test -L "${bin_test}/dpass"
  test -L "${bin_test}/dotp"
  test -L "${bin_test}/dstore"
  test -L "${bin_test}/pass-menu"
  test -L "${bin_test}/pass-otp-menu"
  test ! -e "${bin_test}/dkl"

  grep -Fq "Usage: dpass COMMAND" <("${bin_test}/dpass" --help)
  grep -Fq "Usage: dotp COMMAND" <("${bin_test}/dotp" --help)
  grep -Fq "Usage: dstore COMMAND" <("${bin_test}/dstore" --help)
  assert_rc 2 "dpass unknown cmd" "${bin_test}/dpass" nope
  assert_rc 2 "dotp unknown cmd" "${bin_test}/dotp" nope
  assert_rc 2 "dstore unknown cmd" "${bin_test}/dstore" nope

  # Collision protection: refuse to overwrite or delete non-desklets files
  local collision_bin="${TMP_ROOT}/collision-bin"
  mkdir -p "${collision_bin}"
  printf '#!/bin/sh\necho keep\n' > "${collision_bin}/dpass"
  chmod +x "${collision_bin}/dpass"
  assert_rc 1 "install refuses non-symlink collision" "${REPO_DIR}/install.sh" --dir "${collision_bin}" desklet
  test -f "${collision_bin}/dpass"
  test ! -L "${collision_bin}/dpass"
  test ! -L "${collision_bin}/desklet"
  test ! -L "${collision_bin}/dotp"
  test ! -L "${collision_bin}/dstore"
  "${REPO_DIR}/install.sh" --dir "${collision_bin}" --uninstall >/dev/null 2>&1 || true
  test -f "${collision_bin}/dpass"

  # 4. Flag parsing, trailing slash, symlink root, exclude prefix, and directory rejection
  local store_plain="${TMP_ROOT}/plain-store"
  local store_link="${TMP_ROOT}/plain-link"
  mkdir -p "${store_plain}/2fa" "${store_plain}/work" "${store_plain}/tokens"
  touch "${store_plain}/alpha.gpg" "${store_plain}/work/ssh.gpg" \
    "${store_plain}/2fa/github.gpg" "${store_plain}/2fa/aws.gpg" \
    "${store_plain}/tokens/cloud.gpg"
  ln -s "${store_plain}" "${store_link}"

  local out_default out_slash out_link out_all out_empty_excl out_tokens_excl out_rightmost out_otp
  out_default="$(PASSWORD_STORE_DIR="${store_plain}" "${DESKLET}" secrets list)"
  assert_eq "${out_default}" $'alpha\ntokens/cloud\nwork/ssh' "secrets list default excludes 2fa"
  assert_eq "$(PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dpass" list)" \
    "${out_default}" "dpass list matches desklet secrets list"

  out_slash="$(PASSWORD_STORE_DIR="${store_plain}/" "${bin_test}/dpass" list)"
  assert_eq "${out_slash}" "${out_default}" "trailing slash store path produces clean relative names"

  out_link="$(PASSWORD_STORE_DIR="${store_link}" "${bin_test}/dpass" list)"
  assert_eq "${out_link}" "${out_default}" "symlinked store root lists entries"

  out_all="$(PASSWORD_STORE_DIR="${store_plain}" "${DESKLET}" secrets list --all)"
  assert_eq "${out_all}" $'2fa/aws\n2fa/github\nalpha\ntokens/cloud\nwork/ssh' "secrets list --all"

  out_empty_excl="$(PASSWORD_STORE_DIR="${store_plain}" DESKLETS_PASS_EXCLUDE_PREFIX="" "${bin_test}/dpass" list)"
  assert_eq "${out_empty_excl}" "${out_all}" "explicit empty DESKLETS_PASS_EXCLUDE_PREFIX shows all"

  out_tokens_excl="$(PASSWORD_STORE_DIR="${store_plain}" DESKLETS_OTP_SUBDIR="tokens" "${bin_test}/dpass" list)"
  assert_eq "${out_tokens_excl}" $'2fa/aws\n2fa/github\nalpha\nwork/ssh' "DESKLETS_OTP_SUBDIR=tokens auto-excludes tokens/"

  out_rightmost="$(PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dpass" list --all --no-all)"
  assert_eq "${out_rightmost}" "${out_default}" "dpass list rightmost --no-all wins"

  out_otp="$(PASSWORD_STORE_DIR="${store_plain}" "${DESKLET}" otp list)"
  assert_eq "${out_otp}" $'aws\ngithub' "otp list"
  assert_eq "$(PASSWORD_STORE_DIR="${store_plain}/" "${bin_test}/dotp" list)" \
    "${out_otp}" "dotp list with trailing slash matches desklet otp list"

  # Directory name must fail copy and delete instead of succeeding silently
  assert_rc 1 "dpass copy rejects directory name" env PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dpass" copy work
  assert_rc 1 "dpass delete rejects directory name" env PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dpass" delete work

  # 5. Actionable Google-style error diagnostics + bare rclone remote formatting
  local err_rc=0 err_text bare_desc
  err_text="$(PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dstore" sync 2>&1 >/dev/null)" || err_rc=$?
  assert_eq "${err_rc}" "1" "dstore sync on non-git exits 1"
  grep -Fq "dstore sync:" <<< "${err_text}"
  grep -Fq "pass git init" <<< "${err_text}"

  bare_desc="$(PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dstore" describe --backup-remote=ustcpan:)"
  grep -Fq "backup:  ustcpan:password-store.bundle.gpg" <<< "${bare_desc}"

  # 6. Store describe, multi-mirror Git sync, mobile pull-rebase, rclone backup & restore via dstore
  local cloud_dir="${TMP_ROOT}/cloud"
  local store_git="${TMP_ROOT}/git-store"
  mkdir -p "${cloud_dir}"
  git init --bare --initial-branch=main "${TMP_ROOT}/origin.git" >/dev/null
  git init --bare --initial-branch=main "${TMP_ROOT}/gitlab.git" >/dev/null

  git init -b main "${store_git}" >/dev/null
  git -C "${store_git}" config user.name "Test"
  git -C "${store_git}" config user.email "test@example.com"
  printf 'v1\n' > "${store_git}/hello.txt"
  git -C "${store_git}" add hello.txt
  git -C "${store_git}" commit -m "init" >/dev/null
  git -C "${store_git}" remote add origin "${TMP_ROOT}/origin.git"
  git -C "${store_git}" remote add gitlab "${TMP_ROOT}/gitlab.git"

  local sync_out
  sync_out="$(PASSWORD_STORE_DIR="${store_git}" "${bin_test}/dstore" sync --remote wrong --remote origin --mirrors gitlab --no-backup)"
  assert_eq "${sync_out}" "Synced origin + 1 mirror(s)" "dstore sync primary + mirror"
  git --git-dir="${TMP_ROOT}/origin.git" rev-parse --verify main >/dev/null
  git --git-dir="${TMP_ROOT}/gitlab.git" rev-parse --verify main >/dev/null

  git clone "${TMP_ROOT}/origin.git" "${TMP_ROOT}/mobile" >/dev/null 2>&1
  git -C "${TMP_ROOT}/mobile" config user.name "Mobile"
  git -C "${TMP_ROOT}/mobile" config user.email "mobile@example.com"
  printf 'mobile\n' > "${TMP_ROOT}/mobile/from-mobile.txt"
  git -C "${TMP_ROOT}/mobile" add from-mobile.txt
  git -C "${TMP_ROOT}/mobile" commit -m "mobile commit" >/dev/null
  git -C "${TMP_ROOT}/mobile" push origin main >/dev/null 2>&1

  PASSWORD_STORE_DIR="${store_git}" "${bin_test}/dstore" sync --mirrors=gitlab --backup --no-backup >/dev/null
  test -f "${store_git}/from-mobile.txt"
  git --git-dir="${TMP_ROOT}/gitlab.git" cat-file -e main:from-mobile.txt

  local desc_out
  desc_out="$(PASSWORD_STORE_DIR="${store_git}" "${bin_test}/dstore" describe --mirrors=gitlab --backup-remote="${cloud_dir}")"
  grep -Fq "branch:  main" <<< "${desc_out}"
  grep -Fq "mirror:  gitlab" <<< "${desc_out}"

  PASSWORD_STORE_DIR="${store_git}" "${bin_test}/dstore" backup --backup-remote="${cloud_dir}" --no-encrypt >/dev/null
  test -f "${cloud_dir}/password-store.bundle"

  local restored_dir="${TMP_ROOT}/restored"
  "${bin_test}/dstore" restore "${restored_dir}" --backup-remote="${cloud_dir}" --no-encrypt >/dev/null
  test -f "${restored_dir}/hello.txt"
  test -f "${restored_dir}/from-mobile.txt"
  assert_rc 2 "restored repo removes stale temp origin" git -C "${restored_dir}" remote get-url origin

  local quiet_out
  quiet_out="$(PASSWORD_STORE_DIR="${store_plain}" "${bin_test}/dstore" sync --quiet)"
  assert_eq "${quiet_out}" "" "dstore sync --quiet no-op on non-git"

  # 7. Clipboard failure propagation & large-list launcher Esc SIGPIPE regression
  local stub_bin="${TMP_ROOT}/stub"
  local large_store="${TMP_ROOT}/large-store"
  mkdir -p "${stub_bin}" "${large_store}"
  cat > "${stub_bin}/fuzzel" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  cat > "${stub_bin}/wl-copy" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "${stub_bin}/fuzzel" "${stub_bin}/wl-copy"

  local i
  for i in $(seq -w 1 500); do
    touch "${large_store}/site-${i}.gpg"
  done

  PATH="${stub_bin}:${PATH}" PASSWORD_STORE_DIR="${store_plain}" DESKLETS_NOTIFY=0 "${bin_test}/pass-menu"
  PATH="${stub_bin}:${PATH}" PASSWORD_STORE_DIR="${store_plain}" DESKLETS_NOTIFY=0 "${bin_test}/pass-otp-menu"
  PATH="${stub_bin}:${PATH}" PASSWORD_STORE_DIR="${store_git}" DESKLETS_NOTIFY=0 "${bin_test}/pass-menu"
  PATH="${stub_bin}:${PATH}" PASSWORD_STORE_DIR="${store_git}" DESKLETS_NOTIFY=0 "${bin_test}/pass-otp-menu"
  PATH="${stub_bin}:${PATH}" PASSWORD_STORE_DIR="${large_store}" DESKLETS_NOTIFY=0 "${bin_test}/pass-menu"

  assert_rc 1 "desklets_copy propagates wl-copy failure" bash -c \
    'PATH="$1" WAYLAND_DISPLAY=wayland-1 source "$2" && desklets_copy "secret" 0 "test"' \
    _ "${stub_bin}:${PATH}" "${REPO_DIR}/lib/common.sh"

  # 8. Uninstall removes all 6 symlinks cleanly
  "${REPO_DIR}/install.sh" --dir "${bin_test}" --uninstall >/dev/null
  test ! -e "${bin_test}/desklet"
  test ! -e "${bin_test}/dpass"
  test ! -e "${bin_test}/dotp"
  test ! -e "${bin_test}/dstore"
  test ! -e "${bin_test}/pass-menu"
  test ! -e "${bin_test}/pass-otp-menu"

  printf 'ALL_CLI_TESTS_PASSED\n'
}

main "$@"

#!/usr/bin/env bash
# Generate the Components table in README.md from cli/desklet.conf and widgets/*/desklet.conf (SSOT).

set -euo pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
readonly SCRIPT_PATH
REPO_DIR="$(cd "$(dirname "${SCRIPT_PATH}")/.." && pwd)"
readonly REPO_DIR
readonly README="${REPO_DIR}/README.md"
readonly START_MARKER="<!-- widgets:start -->"
readonly END_MARKER="<!-- widgets:end -->"

format_csv_tags() {
  local raw="$1"
  local out=""
  local normalized="${raw//,/ }"
  local item

  for item in ${normalized}; do
    [[ -n "${item}" ]] || continue
    if [[ -n "${out}" ]]; then
      out+=", \`${item}\`"
    else
      out="\`${item}\`"
    fi
  done
  printf '%s' "${out}"
}

main() {
  local mode="update"

  while (( $# > 0 )); do
    case "$1" in
      --check)
        mode="check"
        shift
        ;;
      -h|--help)
        cat <<'EOF'
Usage: ./scripts/sync-readme.sh [--check]

Synchronize the Components table in README.md from desklet.conf manifests.
  --check    Exit 1 if README.md is out of sync without modifying it
EOF
        return 0
        ;;
      *)
        printf 'sync-readme.sh: unknown option: %s\n' "$1" >&2
        return 2
        ;;
    esac
  done

  [[ -f "${README}" ]] || { printf 'sync-readme.sh: missing %s\n' "${README}" >&2; return 1; }
  grep -Fqx "${START_MARKER}" "${README}" || { printf 'sync-readme.sh: missing start marker in README.md\n' >&2; return 1; }
  grep -Fqx "${END_MARKER}" "${README}" || { printf 'sync-readme.sh: missing end marker in README.md\n' >&2; return 1; }

  local conf_files=()
  mapfile -d '' -t conf_files < <(
    [[ -f "${REPO_DIR}/cli/desklet.conf" ]] && printf '%s\0' "${REPO_DIR}/cli/desklet.conf"
    find "${REPO_DIR}/widgets" -mindepth 2 -maxdepth 2 -name 'desklet.conf' -print0 | LC_ALL=C sort -z
  )
  (( ${#conf_files[@]} > 0 )) || { printf 'sync-readme.sh: no desklet.conf manifests found\n' >&2; return 1; }

  local tmp_dir table_file out_file
  tmp_dir="$(mktemp -d)"
  table_file="${tmp_dir}/table.md"
  out_file="${tmp_dir}/README.md"

  {
    printf '| Component | Layer | Aliases | Platforms | Description | Dependencies |\n'
    printf '| :--- | :--- | :--- | :--- | :--- | :--- |\n'

    local conf name aliases layer platforms entry summary deps key val plat_fmt alias_fmt
    for conf in "${conf_files[@]}"; do
      name="" aliases="" layer="" platforms="" entry="" summary="" deps=""

      while IFS='=' read -r key val || [[ -n "${key}" ]]; do
        [[ -z "${key}" || "${key}" == \#* ]] && continue
        case "${key}" in
          name) name="${val}" ;;
          aliases) aliases="${val}" ;;
          layer) layer="${val}" ;;
          platforms) platforms="${val}" ;;
          entry) entry="${val}" ;;
          summary) summary="${val}" ;;
          deps) deps="${val}" ;;
        esac
      done < "${conf}"

      if [[ -z "${name}" || -z "${layer}" || -z "${platforms}" || -z "${entry}" || -z "${summary}" || -z "${deps}" ]]; then
        rm -rf -- "${tmp_dir}"
        printf 'sync-readme.sh: missing required fields in %s\n' "${conf}" >&2
        return 1
      fi
      if [[ ! -e "${REPO_DIR}/${entry}" ]]; then
        rm -rf -- "${tmp_dir}"
        printf 'sync-readme.sh: entry does not exist: %s\n' "${REPO_DIR}/${entry}" >&2
        return 1
      fi

      plat_fmt="$(format_csv_tags "${platforms}")"
      if [[ -n "${aliases}" ]]; then
        alias_fmt="$(format_csv_tags "${aliases}")"
      else
        alias_fmt="-"
      fi

      printf '| [`%s`](%s) | `%s` | %s | %s | %s | %s |\n' \
        "${name}" "${entry}" "${layer}" "${alias_fmt}" "${plat_fmt}" "${summary}" "${deps}"
    done
  } > "${table_file}"

  awk -v start="${START_MARKER}" -v end="${END_MARKER}" -v tfile="${table_file}" '
    $0 == start {
      print
      while ((getline line < tfile) > 0) print line
      close(tfile)
      skip = 1
      next
    }
    $0 == end {
      skip = 0
      print
      next
    }
    !skip { print }
  ' "${README}" > "${out_file}"

  if cmp -s "${README}" "${out_file}"; then
    rm -rf -- "${tmp_dir}"
    return 0
  fi

  if [[ "${mode}" == "check" ]]; then
    rm -rf -- "${tmp_dir}"
    printf 'README.md component table is out of sync with desklet.conf manifests. Run ./scripts/sync-readme.sh\n' >&2
    return 1
  fi

  mv -fT "${out_file}" "${README}"
  rm -rf -- "${tmp_dir}"
  printf 'Updated %s\n' "${README}"
}

main "$@"

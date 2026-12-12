#!/usr/bin/env bash
# Installer for desklets CLI and widgets (symlink-only SSOT).

set -euo pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
readonly SCRIPT_PATH
REPO_DIR="$(cd "$(dirname "${SCRIPT_PATH}")" && pwd)"
readonly REPO_DIR
readonly DEFAULT_BIN_DIR="${XDG_BIN_HOME:-${HOME}/.local/bin}"

usage() {
  cat <<'EOF'
Usage: ./install.sh [OPTIONS] [COMPONENT...]

Symlink desklets CLI and widgets from this repository into your PATH (default: ~/.local/bin).
Uses symlinks exclusively so the repository remains the single source of truth.

Options:
  --dir <path>   Target bin directory (default: $XDG_BIN_HOME or ~/.local/bin)
  --uninstall    Remove installed symlinks (canonical names and aliases)
  --list         List available components from desklet.conf manifests
  -h, --help     Show this help message

Examples:
  ./install.sh                       Link all Linux-supported components (desklet, dpass, dotp, dstore, widgets)
  ./install.sh desklet pass-menu     Link specific component(s)
  ./install.sh --dir ~/bin           Link into ~/bin
  ./install.sh --uninstall           Remove installed symlinks
EOF
}

discover_manifests() {
  [[ -f "${REPO_DIR}/cli/desklet.conf" ]] && printf '%s\0' "${REPO_DIR}/cli/desklet.conf"
  find "${REPO_DIR}/widgets" -mindepth 2 -maxdepth 2 -name 'desklet.conf' -print0 | LC_ALL=C sort -z
}

# Read metadata fields from a desklet.conf file into globals:
# _name, _aliases, _layer, _platforms, _entry, _summary
read_conf() {
  local conf="$1"
  local key val
  _name=""
  _aliases=""
  _layer="ui"
  _platforms=""
  _entry=""
  _summary=""

  while IFS='=' read -r key val || [[ -n "${key}" ]]; do
    [[ -z "${key}" || "${key}" == \#* ]] && continue
    case "${key}" in
      name) _name="${val}" ;;
      aliases) _aliases="${val}" ;;
      layer) _layer="${val}" ;;
      platforms) _platforms="${val}" ;;
      entry) _entry="${val}" ;;
      summary) _summary="${val}" ;;
    esac
  done < "${conf}"
}

split_csv() {
  local raw="$1"
  local normalized="${raw//,/ }"
  local item

  for item in ${normalized}; do
    [[ -n "${item}" ]] && printf '%s\n' "${item}"
  done
}

supports_platform() {
  local platforms="$1"
  local target="$2"
  local item

  while IFS= read -r item; do
    [[ "${item}" == "${target}" ]] && return 0
  done < <(split_csv "${platforms}")
  return 1
}

is_owned_symlink() {
  local path="$1"
  local target resolved

  [[ -L "${path}" ]] || return 1
  target="$(readlink "${path}" 2>/dev/null || true)"
  resolved="$(readlink -f "${path}" 2>/dev/null || true)"
  [[ "${target}" == "${REPO_DIR}/"* || "${resolved}" == "${REPO_DIR}/"* ]]
}

main() {
  local bin_dir="${DEFAULT_BIN_DIR}"
  local action="install"
  local requested=()
  local conf_files=()
  local conf alias_note

  while (( $# > 0 )); do
    case "$1" in
      --dir)
        if (( $# < 2 )); then
          printf 'install.sh: --dir requires a path.\n' >&2
          return 2
        fi
        bin_dir="$2"
        shift 2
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
        return 0
        ;;
      --)
        shift
        requested+=("$@")
        break
        ;;
      -*)
        printf 'install.sh: unknown option: %s\n' "$1" >&2
        usage >&2
        return 2
        ;;
      *)
        requested+=("$1")
        shift
        ;;
    esac
  done

  mapfile -d '' -t conf_files < <(discover_manifests)

  if [[ "${action}" == "list" ]]; then
    for conf in "${conf_files[@]}"; do
      read_conf "${conf}"
      alias_note=""
      if [[ -n "${_aliases}" ]]; then
        alias_note=" (aliases: ${_aliases})"
      fi
      printf '[%-3s] %-15s [%s]%s  %s\n' \
        "${_layer}" "${_name}" "${_platforms}" "${alias_note}" "${_summary}"
    done
    return 0
  fi

  local targets=()
  local explicit_request=0
  local req matched
  if (( ${#requested[@]} > 0 )); then
    explicit_request=1
    for req in "${requested[@]}"; do
      matched=""
      for conf in "${conf_files[@]}"; do
        read_conf "${conf}"
        if [[ "${_name}" == "${req}" ]]; then
          matched="${conf}"
          break
        fi
      done
      if [[ -n "${matched}" ]]; then
        targets+=("${matched}")
      else
        printf 'install.sh: unknown component: %s\n' "${req}" >&2
        return 1
      fi
    done
  else
    targets=("${conf_files[@]}")
  fi

  local link_name dest src
  if [[ "${action}" == "uninstall" ]]; then
    for conf in "${targets[@]}"; do
      read_conf "${conf}"
      while IFS= read -r link_name; do
        dest="${bin_dir}/${link_name}"
        if is_owned_symlink "${dest}"; then
          rm -f "${dest}"
          printf 'Removed %s\n' "${dest}"
        elif [[ -L "${dest}" || -e "${dest}" ]]; then
          printf 'Skipped non-desklets path: %s\n' "${dest}" >&2
        else
          printf 'Not installed: %s\n' "${dest}"
        fi
      done < <(printf '%s\n' "${_name}"; split_csv "${_aliases}")
    done
    return 0
  fi

  local install_sources=() install_destinations=()
  # Check every selected component and alias before creating any links.
  for conf in "${targets[@]}"; do
    read_conf "${conf}"
    if ! supports_platform "${_platforms}" "linux"; then
      if (( explicit_request == 1 )); then
        printf 'install.sh: warning: %s does not list linux support (platforms: %s), skipping.\n' \
          "${_name}" "${_platforms}" >&2
      fi
      continue
    fi

    src="${REPO_DIR}/${_entry}"
    if [[ ! -x "${src}" ]]; then
      printf 'install.sh: entrypoint is not executable: %s\n' "${src}" >&2
      return 1
    fi

    while IFS= read -r link_name; do
      dest="${bin_dir}/${link_name}"
      if [[ -L "${dest}" ]]; then
        if ! is_owned_symlink "${dest}"; then
          printf 'install.sh: refusing to overwrite unrelated symlink: %s\n' "${dest}" >&2
          return 1
        fi
      elif [[ -e "${dest}" ]]; then
        printf 'install.sh: refusing to overwrite existing non-symlink path: %s\n' "${dest}" >&2
        return 1
      fi
      install_sources+=("${src}")
      install_destinations+=("${dest}")
    done < <(printf '%s\n' "${_name}"; split_csv "${_aliases}")
  done

  mkdir -p "${bin_dir}"
  local i
  for i in "${!install_destinations[@]}"; do
    src="${install_sources[i]}"
    dest="${install_destinations[i]}"
    if is_owned_symlink "${dest}"; then
      ln -sTf "${src}" "${dest}"
    else
      ln -sT "${src}" "${dest}"
    fi
    printf 'Linked %s -> %s\n' "${dest}" "${src}"
  done
}

main "$@"

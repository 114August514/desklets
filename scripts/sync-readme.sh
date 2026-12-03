#!/usr/bin/env bash
# Generate the Widgets table in README.md from widgets/*/desklet.conf (SSOT).

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
README="$REPO_DIR/README.md"
START_MARKER="<!-- widgets:start -->"
END_MARKER="<!-- widgets:end -->"

mode="update"
while (( $# > 0 )); do
    case "$1" in
        --check)
            mode="check"
            shift
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./scripts/sync-readme.sh [--check]

Synchronize the Widgets table in README.md from widgets/*/desklet.conf.
  --check    Exit 1 if README.md is out of sync without modifying it
EOF
            exit 0
            ;;
        *)
            printf 'sync-readme.sh: unknown option: %s\n' "$1" >&2
            exit 2
            ;;
    esac
done

[[ -f "$README" ]] || { printf 'sync-readme.sh: missing %s\n' "$README" >&2; exit 1; }
grep -Fqx "$START_MARKER" "$README" || { printf 'sync-readme.sh: missing start marker in README.md\n' >&2; exit 1; }
grep -Fqx "$END_MARKER" "$README" || { printf 'sync-readme.sh: missing end marker in README.md\n' >&2; exit 1; }

mapfile -d '' -t conf_files < <(find "$REPO_DIR/widgets" -mindepth 2 -maxdepth 2 -name 'desklet.conf' -print0 | LC_ALL=C sort -z)
(( ${#conf_files[@]} > 0 )) || { printf 'sync-readme.sh: no widgets/*/desklet.conf found\n' >&2; exit 1; }

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
table_file="$tmp_dir/table.md"
out_file="$tmp_dir/README.md"

{
    printf '| Widget | Platforms | Description | Dependencies |\n'
    printf '| :--- | :--- | :--- | :--- |\n'

    for conf in "${conf_files[@]}"; do
        dir_name="$(basename "$(dirname "$conf")")"
        name="" platforms="" entry="" summary="" deps=""

        while IFS='=' read -r key val || [[ -n "$key" ]]; do
            [[ -z "$key" || "$key" == \#* ]] && continue
            case "$key" in
                name) name="$val" ;;
                platforms) platforms="$val" ;;
                entry) entry="$val" ;;
                summary) summary="$val" ;;
                deps) deps="$val" ;;
            esac
        done < "$conf"

        if [[ -z "$name" || -z "$platforms" || -z "$entry" || -z "$summary" || -z "$deps" ]]; then
            printf 'sync-readme.sh: missing required fields in %s\n' "$conf" >&2
            exit 1
        fi
        if [[ "$name" != "$dir_name" ]]; then
            printf 'sync-readme.sh: name (%s) != dir (%s) in %s\n' "$name" "$dir_name" "$conf" >&2
            exit 1
        fi
        if [[ ! -e "$REPO_DIR/$entry" ]]; then
            printf 'sync-readme.sh: entry does not exist: %s\n' "$REPO_DIR/$entry" >&2
            exit 1
        fi

        # Format comma-separated platforms as backticked tags
        IFS=',' read -r -a plat_arr <<< "$platforms"
        plat_fmt=""
        for p in "${plat_arr[@]}"; do
            p="${p#"${p%%[![:space:]]*}"}"
            p="${p%"${p##*[![:space:]]}"}"
            [[ -n "$p" ]] || continue
            if [[ -n "$plat_fmt" ]]; then
                plat_fmt+=", \`$p\`"
            else
                plat_fmt="\`$p\`"
            fi
        done

        printf '| [`%s`](%s) | %s | %s | %s |\n' "$name" "$entry" "$plat_fmt" "$summary" "$deps"
    done
} > "$table_file"

awk -v start="$START_MARKER" -v end="$END_MARKER" -v tfile="$table_file" '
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
' "$README" > "$out_file"

if cmp -s "$README" "$out_file"; then
    exit 0
fi

if [[ "$mode" == "check" ]]; then
    printf 'README.md widget table is out of sync with widgets/*/desklet.conf. Run ./scripts/sync-readme.sh\n' >&2
    exit 1
fi

mv -fT "$out_file" "$README"
printf 'Updated %s\n' "$README"

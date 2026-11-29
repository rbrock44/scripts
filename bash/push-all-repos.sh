#!/bin/bash
# Pushes every repo directly under c:/workspace whose current branch is ahead
# of its upstream. Repos that are behind/diverged or have no upstream are
# skipped and reported. Repos that are up to date are omitted entirely.
# Repos are pushed in parallel.
#
# Usage: push-all-repos.sh [-n|--dry-run]
#   -n, --dry-run   show what would be pushed without pushing

workspace_dir="/c/workspace"
max_jobs=8

dry_run=0
case "$1" in
    -n|--dry-run) dry_run=1 ;;
    "") ;;
    *) echo "usage: $(basename "$0") [-n|--dry-run]"; exit 1 ;;
esac

bold=$'\e[1m'
cyan=$'\e[36m'
green=$'\e[32m'
yellow=$'\e[33m'
red=$'\e[31m'
gray=$'\e[90m'
reset=$'\e[0m'

info()   { echo "  ${gray}$1${reset}"; }
ok()     { echo "  ${green}$1${reset}"; }
warn()   { echo "  ${yellow}$1${reset}"; }
error()  { echo "  ${red}$1${reset}"; }

# Per-machine settings live in settings.json next to this script. That file is
# gitignored so it stays unique to the machine - see settings.example.json for
# the template. ignoredRepos is a list of repo folder names (globs allowed)
# under $workspace_dir that this script skips entirely.
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
settings_file="$script_dir/settings.json"

read_ignored_repos='import json,sys;[print(name) for name in json.load(open(sys.argv[1],encoding="utf-8-sig")).get("ignoredRepos") or []]'

ignored_patterns=()
if [ -f "$settings_file" ]; then
    python_bin=""
    for candidate in python3 python py; do
        if command -v "$candidate" > /dev/null 2>&1; then
            python_bin="$candidate"
            break
        fi
    done

    if [ -z "$python_bin" ]; then
        warn "python not found, ignoring $settings_file"
    elif ! settings_output=$("$python_bin" -c "$read_ignored_repos" "$settings_file" 2>&1); then
        error "could not read $settings_file (invalid JSON?), ignoring it"
    else
        while IFS= read -r line; do
            line="${line%$'\r'}"
            [ -n "$line" ] && ignored_patterns+=("$line")
        done <<< "$settings_output"
    fi
fi

is_ignored() {
    local name="$1" pattern
    for pattern in "${ignored_patterns[@]}"; do
        # shellcheck disable=SC2053 - pattern is meant to glob
        [[ $name == $pattern ]] && return 0
    done
    return 1
}

tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT

push_repo() {
    local repo="$1"
    local repo_name out_file
    repo_name=$(basename "$repo")
    out_file="$tmp_dir/$repo_name"
    cd "$repo" || return

    local branch upstream
    branch=$(git rev-parse --abbrev-ref HEAD)
    upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)

    if [ -z "$upstream" ]; then
        {
            echo "${bold}${cyan}==> $repo_name${reset}"
            warn "$branch (no upstream), skipped"
        } > "$out_file"
        return
    fi

    local ahead_behind behind ahead
    ahead_behind=$(git rev-list --left-right --count "$upstream...HEAD" 2>/dev/null)
    behind=$(echo "$ahead_behind" | awk '{print $1}')
    ahead=$(echo "$ahead_behind" | awk '{print $2}')

    # Nothing to push
    [ "$ahead" -eq 0 ] && [ "$behind" -eq 0 ] && return

    {
        echo "${bold}${cyan}==> $repo_name${reset}"

        if [ "$ahead" -eq 0 ]; then
            info "$branch (behind $behind), nothing to push"
        elif [ "$behind" -gt 0 ]; then
            warn "$branch (ahead $ahead, behind $behind), skipped - pull first"
        elif [ "$dry_run" -eq 1 ]; then
            info "$branch (ahead $ahead), would push to $upstream"
        else
            local push_output
            if push_output=$(git push 2>&1); then
                ok "$branch pushed $ahead commit(s) to $upstream"
            else
                error "$branch push to $upstream failed"
                while IFS= read -r line; do
                    error "  $line"
                done <<< "$push_output"
            fi
        fi

        [ -n "$(git status --porcelain)" ] && warn "working tree dirty, uncommitted changes not pushed"
    } > "$out_file"
}

for repo in "$workspace_dir"/*/; do
    repo="${repo%/}"
    [ -d "$repo/.git" ] || continue
    is_ignored "$(basename "$repo")" && continue

    push_repo "$repo" &

    while [ "$(jobs -r -p | wc -l)" -ge "$max_jobs" ]; do
        wait -n
    done
done

wait

any_output=0
for repo in "$workspace_dir"/*/; do
    repo="${repo%/}"
    [ -d "$repo/.git" ] || continue
    is_ignored "$(basename "$repo")" && continue
    repo_name=$(basename "$repo")
    if [ -s "$tmp_dir/$repo_name" ]; then
        any_output=1
        cat "$tmp_dir/$repo_name"
    fi
done

if [ "$any_output" -eq 0 ]; then
    ok "Nothing to push, all repos are up to date."
fi

#!/usr/bin/env bash
# Sync upstream repos to the pinned SHAs in upstream.lock, then build the
# docker images. With --update, fetch each repo's branch tip instead and
# rewrite upstream.lock (no build). With --status, print divergence.
set -euo pipefail

cd "$(dirname "$0")"

export COMPOSE_PROJECT_NAME=wow-wotlk-playerbot-server

LOCK=upstream.lock
COMPOSE_ARGS=(
    -f upstream/azerothcore-wotlk/docker-compose.yml
    -f docker-compose.override.yml
)

usage() {
    cat <<EOF
Usage: $0 [--status | --update | --help]

  (no args)   Sync each upstream repo to its pinned SHA in $LOCK, then
              docker compose build the worldserver/authserver/db-import images.

  --status    Read-only: print pinned-vs-HEAD divergence per repo. Exits 0
              if everything matches and is clean, 1 otherwise.

  --update    Fetch each upstream branch tip, checkout the new SHA, and
              rewrite $LOCK. Does not build. Review the diff and commit
              before running ./build.sh to rebuild.

  --help      Show this message.
EOF
}

# --- helpers -----------------------------------------------------------------

is_dirty() {
    local path=$1
    ! git -C "$path" diff --quiet || ! git -C "$path" diff --cached --quiet
}

# Iterate manifest entries: read_lock <fn>; runs `fn path remote branch sha` per line.
read_lock() {
    local cb=$1
    local path remote branch sha
    while IFS=$'\t' read -r path remote branch sha; do
        [[ -z "${path:-}" || "$path" =~ ^[[:space:]]*# ]] && continue
        "$cb" "$path" "$remote" "$branch" "$sha"
    done < "$LOCK"
}

short() { printf '%s' "${1:0:12}"; }

# --- commands ----------------------------------------------------------------

cmd_sync_one() {
    local path=$1 remote=$2 branch=$3 sha=$4

    if [ ! -d "$path/.git" ]; then
        echo "  cloning $path ..."
        mkdir -p "$(dirname "$path")"
        git clone --branch "$branch" "$remote" "$path"
    fi

    # Reconcile origin URL with manifest (silent fixup for alias redirects, etc.)
    local current_url
    current_url=$(git -C "$path" remote get-url origin)
    if [ "$current_url" != "$remote" ]; then
        git -C "$path" remote set-url origin "$remote"
    fi

    # Fetch only if pinned SHA isn't already in local objects
    if ! git -C "$path" cat-file -e "$sha^{commit}" 2>/dev/null; then
        git -C "$path" fetch --quiet origin
    fi

    local current
    current=$(git -C "$path" rev-parse HEAD)
    if [ "$current" = "$sha" ]; then
        echo "  OK     $path @ $(short "$sha")"
        return 0
    fi

    if is_dirty "$path"; then
        echo "  ERROR  $path has uncommitted changes and needs $(short "$current") -> $(short "$sha"); refusing." >&2
        return 1
    fi

    git -C "$path" -c advice.detachedHead=false checkout --quiet "$sha"
    echo "  moved  $path: $(short "$current") -> $(short "$sha")"
}

cmd_status_one() {
    local path=$1 remote=$2 branch=$3 sha=$4
    local pinned head dirty state
    pinned=$(short "$sha")

    if [ ! -d "$path/.git" ]; then
        printf '  %-70s pinned %s  MISSING\n' "$path" "$pinned"
        EXIT_CODE=1
        return 0
    fi

    head=$(git -C "$path" rev-parse HEAD)
    if is_dirty "$path"; then
        dirty=dirty
    else
        dirty=clean
    fi

    if [ "$head" = "$sha" ]; then
        if [ "$dirty" = clean ]; then
            state=OK
        else
            state="DIRTY (head matches pinned, but tree has local edits)"
            EXIT_CODE=1
        fi
    else
        state="DIVERGED (head $(short "$head"), $dirty)"
        EXIT_CODE=1
    fi

    printf '  %-70s pinned %s  %s\n' "$path" "$pinned" "$state"
}

# --update writes new SHAs to a tmpfile and we mv it over the lock at the end.
NEW_LOCK=
cmd_update_one() {
    local path=$1 remote=$2 branch=$3 sha=$4

    if [ ! -d "$path/.git" ]; then
        echo "  cloning $path ..."
        mkdir -p "$(dirname "$path")"
        git clone --branch "$branch" "$remote" "$path"
    fi

    local current_url
    current_url=$(git -C "$path" remote get-url origin)
    if [ "$current_url" != "$remote" ]; then
        git -C "$path" remote set-url origin "$remote"
    fi

    if is_dirty "$path"; then
        echo "  ERROR  $path has uncommitted changes; refusing to update." >&2
        return 1
    fi

    git -C "$path" fetch --quiet origin "$branch"
    local new_sha
    new_sha=$(git -C "$path" rev-parse "origin/$branch")

    if [ "$new_sha" != "$sha" ]; then
        git -C "$path" -c advice.detachedHead=false checkout --quiet "$new_sha"
        echo "  bumped $path: $(short "$sha") -> $(short "$new_sha")"
    else
        echo "  OK     $path already at branch tip $(short "$new_sha")"
    fi

    printf '%s\t%s\t%s\t%s\n' "$path" "$remote" "$branch" "$new_sha" >> "$NEW_LOCK"
}

# --- entry -------------------------------------------------------------------

case "${1:-}" in
    -h|--help)
        usage
        ;;

    --status)
        EXIT_CODE=0
        echo "Repo status (pinned vs HEAD):"
        read_lock cmd_status_one
        exit "$EXIT_CODE"
        ;;

    --update)
        echo "Fetching branch tips and bumping $LOCK..."
        NEW_LOCK=$(mktemp -t upstream.lock.XXXXXX)
        trap 'rm -f "$NEW_LOCK"' EXIT
        # Preserve comments and structure from the original lock
        # by copying non-data lines verbatim, replacing data lines with bumped versions.
        # Simpler approach: emit header comments, then emit one bumped line per entry.
        awk '/^[[:space:]]*#|^[[:space:]]*$/' "$LOCK" > "$NEW_LOCK"
        echo "" >> "$NEW_LOCK"
        read_lock cmd_update_one
        mv "$NEW_LOCK" "$LOCK"
        trap - EXIT
        echo
        echo "Done. Review: git diff $LOCK"
        echo "Then rebuild: ./build.sh"
        ;;

    "")
        echo "Syncing upstream repos to pinned SHAs..."
        read_lock cmd_sync_one
        echo
        echo "Building docker images (ac-worldserver, ac-authserver, ac-db-import)..."
        docker compose "${COMPOSE_ARGS[@]}" build ac-worldserver ac-authserver ac-db-import
        echo
        echo "Done. Start with ./start.sh"
        ;;

    *)
        echo "Unknown argument: $1" >&2
        usage
        exit 1
        ;;
esac

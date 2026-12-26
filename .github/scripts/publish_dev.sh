#!/usr/bin/env bash
# Publishes a dev-build asset into the rolling `dev` pre-release.
#
# The release keeps exactly one asset per platform under a fixed name, so the
# download URL never changes and the asset list never grows. GitHub gives a
# replaced asset a new id and resets its download_count, so the downloads of the
# outgoing asset are accumulated into stats.json on the `dev-stats` branch
# before the replacement. The release notes show the running totals.
#
# Usage: publish_dev.sh <windows|android> <file>
set -euo pipefail

RELEASE_TAG="dev"
STATS_BRANCH="dev-stats"
STATS_FILE="stats.json"
STATS_API="repos/${GITHUB_REPOSITORY}/contents/${STATS_FILE}"

declare -A ASSET_NAMES=(
  [windows]="ItineraUrbis-windows-dev.zip"
  [android]="ItineraUrbis-android-dev.apk"
)

PLATFORM="$1"
FILE="$2"
NAME="${ASSET_NAMES[$PLATFORM]:?unknown platform: $PLATFORM}"
KNOWN_NAMES=$(printf '%s\n' "${ASSET_NAMES[@]}" | jq -R . | jq -s -c .)

# `downloads` is the total of every asset ever published. `asset_id` and
# `asset_count` record the asset that is currently in the release and how much
# of its download_count is already included in `downloads`. Keeping that pair
# makes the accounting idempotent: if a run is cancelled after this file is
# written but before the asset is replaced, the next run sees a different
# asset id and adds the new asset's count from scratch instead of counting the
# old asset's downloads twice.
DEFAULT_STATS='{"windows":{"downloads":0,"asset_id":0,"asset_count":0,"build":0,"updated_at":""},"android":{"downloads":0,"asset_id":0,"asset_count":0,"build":0,"updated_at":""}}'

# Sets STATS (contents of stats.json) and ASSETS (the release's assets array).
STATS=""
ASSETS=""

load_stats() {
  local response
  if response=$(gh api "${STATS_API}?ref=${STATS_BRANCH}" 2>/dev/null); then
    jq -r '.content' <<<"$response" | tr -d '\r\n' | base64 --decode
  else
    printf '%s' "$DEFAULT_STATS"
  fi
}

save_stats() {
  local content="$1" response sha="" args=()
  if response=$(gh api "${STATS_API}?ref=${STATS_BRANCH}" 2>/dev/null); then
    sha=$(jq -r '.sha' <<<"$response")
  fi
  args=(-X PUT "$STATS_API"
    -f "message=Update dev build download stats (build ${GITHUB_RUN_NUMBER})"
    -f "content=$(printf '%s\n' "$content" | base64 -w0)"
    -f "branch=${STATS_BRANCH}")
  [[ -n "$sha" ]] && args+=(-f "sha=${sha}")
  gh api "${args[@]}" >/dev/null
}

# Creates the stats branch from the current commit if it does not exist yet.
ensure_stats_branch() {
  if ! gh api "repos/${GITHUB_REPOSITORY}/git/ref/heads/${STATS_BRANCH}" >/dev/null 2>&1; then
    gh api "repos/${GITHUB_REPOSITORY}/git/refs" \
      -f "ref=refs/heads/${STATS_BRANCH}" -f "sha=${GITHUB_SHA}" >/dev/null
  fi
}

ensure_release() {
  if ! gh release view "$RELEASE_TAG" >/dev/null 2>&1; then
    gh release create "$RELEASE_TAG" \
      --target "$GITHUB_SHA" \
      --title "Dev build" \
      --notes "Automatic build from the master branch." \
      --prerelease
  fi
}

refresh_assets() {
  ASSETS=$(gh release view "$RELEASE_TAG" --json assets --jq '.assets')
}

# Deletes assets outside the two fixed names, so leftovers from the old
# run-numbered naming scheme do not pile up in the release.
prune_assets() {
  local name
  while IFS= read -r name; do
    name="${name%$'\r'}"
    if [[ -n "$name" ]]; then
      gh release delete-asset "$RELEASE_TAG" "$name" --yes
    fi
  done < <(jq -r --argjson known "$KNOWN_NAMES" \
    '.[] | select(.name as $n | $known | index($n) | not) | .name' <<<"$ASSETS")
}

# Total downloads of one platform, including the downloads the current asset
# has collected since it was last recorded.
total_downloads() {
  jq -r --arg p "$1" --arg name "${ASSET_NAMES[$1]}" --argjson assets "$ASSETS" '
    ([$assets[] | select(.name == $name)][0] // {}) as $a
    | .[$p] as $s
    | if $a.id != null and $a.id == $s.asset_id
      then $s.downloads + ($a.download_count - $s.asset_count)
      else $s.downloads + ($a.download_count // 0)
      end
  ' <<<"$STATS"
}

ensure_stats_branch
ensure_release

STATS=$(load_stats)
refresh_assets

# Downloads of the outgoing asset, counted before the replacement resets them.
TOTAL=$(total_downloads "$PLATFORM")

# The asset name is the uploaded file's basename, so stage a copy under the
# fixed name next to the built file.
ASSET_PATH="$(dirname "$FILE")/${NAME}"
[[ "$FILE" != "$ASSET_PATH" ]] && cp "$FILE" "$ASSET_PATH"
gh release upload "$RELEASE_TAG" "$ASSET_PATH" --clobber

refresh_assets
NEW_ID=$(jq -r --arg n "$NAME" '([.[] | select(.name == $n)][0] // {}) | .id // 0' <<<"$ASSETS")
prune_assets
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)

STATS=$(jq --arg p "$PLATFORM" --argjson total "$TOTAL" --argjson id "$NEW_ID" \
  --argjson build "$GITHUB_RUN_NUMBER" --arg now "$NOW" '
  .[$p].downloads = $total
  | .[$p].asset_id = $id
  | .[$p].asset_count = 0
  | .[$p].build = $build
  | .[$p].updated_at = $now
' <<<"$STATS")
save_stats "$STATS"

gh release edit "$RELEASE_TAG" \
  --title "Dev build #${GITHUB_RUN_NUMBER} ($(date -u +%Y-%m-%d\ %H:%M) UTC)" \
  --notes "Automatic build from the master branch.

Latest build: #${GITHUB_RUN_NUMBER} ($(date -u +%Y-%m-%d\ %H:%M) UTC)
Total downloads across all dev builds: Windows $(total_downloads windows), Android $(total_downloads android)."

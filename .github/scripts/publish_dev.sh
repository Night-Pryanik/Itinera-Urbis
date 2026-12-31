#!/usr/bin/env bash
# Publishes a dev-build asset into the rolling `dev` pre-release.
#
# The release keeps exactly one asset per platform under a fixed name, so the
# download URL never changes and the asset list never grows. GitHub gives a
# replaced asset a new id and resets its download_count, so the downloads of the
# outgoing asset are accumulated into stats.json on the `dev-stats` branch
# before the replacement. The release notes show the running totals.
#
# GitHub dates a release by the commit its tag points at, not by when the
# release was created or its assets were uploaded. The `dev` tag therefore
# moves to every published commit: the rolling pre-release stays dated by its
# latest build and sorts above older stable releases on the releases page.
# The release itself is kept (not recreated), so its assets and download
# counters survive. It is marked a pre-release so it never takes the "Latest"
# badge from a stable release.
#
# Usage: publish_dev.sh <windows|android> <file>
set -euo pipefail

RELEASE_TAG="dev"
RELEASE_API="repos/${GITHUB_REPOSITORY}/releases/tags/${RELEASE_TAG}"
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
# `asset_count` tie that total to one concrete asset: the asset whose
# download_count was already folded into `downloads` up to `asset_count`.
# The state is written in two steps around the replacement, so an interrupted
# run resumes without losing or double-counting downloads: first the outgoing
# asset's count is recorded while the asset is still in the release, then,
# after the upload, the state is pointed at the new asset with a zero base.
# A run that dies after the upload but before the second write leaves an asset
# id in the state that no longer exists; the next run then starts from the
# already accumulated total plus the new asset's full count.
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
  if ! gh api "$RELEASE_API" >/dev/null 2>&1; then
    gh release create "$RELEASE_TAG" \
      --target "$GITHUB_SHA" \
      --title "Dev build" \
      --notes "Automatic build from the master branch." \
      --prerelease
  fi
}

# Moves the `dev` tag to the published commit. A late publish from an older
# run must not drag the tag backwards, so the move is skipped when the tag
# already points at a newer commit.
move_release_tag() {
  local current sha_date tag_date
  current=$(gh api "repos/${GITHUB_REPOSITORY}/git/ref/tags/${RELEASE_TAG}" --jq '.object.sha')
  if [[ "$current" == "$GITHUB_SHA" ]]; then
    return 0
  fi
  sha_date=$(gh api "repos/${GITHUB_REPOSITORY}/commits/${GITHUB_SHA}" --jq '.commit.committer.date')
  tag_date=$(gh api "repos/${GITHUB_REPOSITORY}/commits/${current}" --jq '.commit.committer.date')
  if [[ "$sha_date" < "$tag_date" ]]; then
    return 0
  fi
  gh api -X PATCH "repos/${GITHUB_REPOSITORY}/git/refs/tags/${RELEASE_TAG}" \
    -f "sha=${GITHUB_SHA}" -F "force=true" >/dev/null
}

# Assets come from the REST API: gh's --json output has a string `id` and a
# camelCase `downloadCount`, while the state keys off the numeric asset id and
# `download_count` as documented for the API.
refresh_assets() {
  ASSETS=$(gh api "$RELEASE_API" | jq -c '.assets')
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

# Live asset of a platform as "<id> <download_count>", "0 0" when absent.
live_asset() {
  jq -rn --arg name "${ASSET_NAMES[$1]}" --argjson assets "$ASSETS" '
    ([$assets[] | select(.name == $name)][0] // {}) | "\(.id // 0) \(.download_count // 0)"
  '
}

ensure_stats_branch
ensure_release

STATS=$(load_stats)
refresh_assets
read -r CURRENT_ID CURRENT_COUNT < <(live_asset "$PLATFORM")

# Downloads of the outgoing asset, counted before the replacement resets them.
TOTAL=$(total_downloads "$PLATFORM")

# First write: fold the outgoing asset's count into the total while the asset
# is still in the release. An interruption after this point resumes from the
# recorded count instead of losing the asset's downloads.
STATS=$(jq --arg p "$PLATFORM" --argjson total "$TOTAL" \
  --argjson id "$CURRENT_ID" --argjson count "$CURRENT_COUNT" '
  .[$p].downloads = $total
  | .[$p].asset_id = $id
  | .[$p].asset_count = $count
' <<<"$STATS")
save_stats "$STATS"

# The asset name is the uploaded file's basename, so stage a copy under the
# fixed name next to the built file.
ASSET_PATH="$(dirname "$FILE")/${NAME}"
[[ "$FILE" != "$ASSET_PATH" ]] && cp "$FILE" "$ASSET_PATH"
gh release upload "$RELEASE_TAG" "$ASSET_PATH" --clobber

refresh_assets
NEW_ID=$(jq -r --arg n "$NAME" '([.[] | select(.name == $n)][0] // {}) | .id // 0' <<<"$ASSETS")
prune_assets
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# Second write: the state moves to the new asset, whose count starts from zero.
STATS=$(jq --arg p "$PLATFORM" --argjson id "$NEW_ID" \
  --argjson build "$GITHUB_RUN_NUMBER" --arg now "$NOW" '
  .[$p].asset_id = $id
  | .[$p].asset_count = 0
  | .[$p].build = $build
  | .[$p].updated_at = $now
' <<<"$STATS")
save_stats "$STATS"

gh release edit "$RELEASE_TAG" \
  --title "Dev build #${GITHUB_RUN_NUMBER} ($(date -u +%Y-%m-%d\ %H:%M) UTC)" \
  --notes "Automatic build from the master branch.

Latest build: #${GITHUB_RUN_NUMBER} ($(date -u +%Y-%m-%d\ %H:%M) UTC)
Total downloads across all dev builds: Windows $(total_downloads windows), Android $(total_downloads android)." \
  --prerelease
move_release_tag

#!/usr/bin/env bash
# Packages every WoWChinese/NativeLinks addon and publishes them as a single
# rolling "latest" GitHub Release. Triggered by push to master (whenever an
# addon folder changes) or manually via workflow_dispatch.
set -euo pipefail

TAG="latest"

# Read a "## Field: value" entry from a .toc, tolerating UTF-8 BOM and CRLF
toc_field() {
  sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$2" | grep -m1 "^## $1:" | sed "s/^## $1:[[:space:]]*//" || true
}

# ---------------------------------------------------------------------------
# 1. Discover every addon folder: WoWChinese/<Flavor>/<Addon>,
#    NativeLinks/<Flavor>/NativeLinks (globbed so new flavors are picked up
#    automatically, matching the CurseForge workflow's behavior).
# ---------------------------------------------------------------------------
declare -a ADDON_DIRS=()
for d in WoWChinese/*/*/; do
  d="${d%/}"
  addon="$(basename "$d")"
  [[ -f "$d/$addon.toc" ]] && ADDON_DIRS+=("$d")
done
for d in NativeLinks/*/NativeLinks/; do
  d="${d%/}"
  [[ -f "$d/NativeLinks.toc" ]] && ADDON_DIRS+=("$d")
done

if [[ ${#ADDON_DIRS[@]} -eq 0 ]]; then
  echo "::error::No addon folders found"; exit 1
fi
echo "Addons to package: ${ADDON_DIRS[*]}"

# ---------------------------------------------------------------------------
# 2. Package each addon into a zip (must contain the addon folder at its root)
# ---------------------------------------------------------------------------
mkdir -p /tmp/gh_release_out
rm -f /tmp/gh_release_out/*.zip
declare -a ZIP_PATHS=()

for dir in "${ADDON_DIRS[@]}"; do
  echo "::group::$dir"
  addon="$(basename "$dir")"
  flavor="$(basename "$(dirname "$dir")")"
  toc="$dir/$addon.toc"

  toc_version="$(toc_field Version "$toc")"
  title="$(toc_field Title "$toc")"
  [[ -z "$title" ]] && title="$addon"
  if [[ -z "$toc_version" ]]; then
    echo "::error::Could not parse Version from $toc"; exit 1
  fi

  # Display label e.g. "MoP 5.5.4.0". WoWeuCN tocs already carry the flavor
  # prefix in Version; NativeLinks tocs do not, so prepend the flavor folder
  # name for non-Retail builds.
  label="$toc_version"
  if [[ "$flavor" != "Retail" && "$toc_version" != *"$flavor"* ]]; then
    label="$flavor $toc_version"
  fi

  zip_name="${flavor}-${addon}-$(echo "$toc_version" | tr ' /' '--').zip"
  zip_path="/tmp/gh_release_out/$zip_name"
  (cd "$(dirname "$dir")" && zip -r -q "$zip_path" "$addon" -x '*.git*')
  echo "Packaged $zip_path ($(du -h "$zip_path" | cut -f1)) - $title $label"
  ZIP_PATHS+=("$zip_path")
  echo "::endgroup::"
done

# ---------------------------------------------------------------------------
# 3. Changelog: commits since the previous release's commit, else last commit
# ---------------------------------------------------------------------------
prev_sha="$(gh release view "$TAG" --json targetCommitish -q .targetCommitish 2>/dev/null || true)"
if [[ -n "$prev_sha" ]] && git cat-file -e "$prev_sha" 2>/dev/null; then
  changelog="$(git log --format='- %s' "$prev_sha..HEAD")"
else
  changelog="$(git log -1 --format='- %s')"
fi
[[ -z "$changelog" ]] && changelog="- Update"

release_title="Latest Build ($(date -u +'%Y-%m-%d %H:%M UTC'))"
notes="Automated build from $(git rev-parse --short HEAD).

$changelog"

# ---------------------------------------------------------------------------
# 4. Create or update the rolling release and (re)upload all addon zips
# ---------------------------------------------------------------------------
if gh release view "$TAG" >/dev/null 2>&1; then
  gh release edit "$TAG" --title "$release_title" --notes "$notes" --target "$(git rev-parse HEAD)"
else
  gh release create "$TAG" --title "$release_title" --notes "$notes" --target "$(git rev-parse HEAD)"
fi

gh release upload "$TAG" "${ZIP_PATHS[@]}" --clobber
echo "Uploaded ${#ZIP_PATHS[@]} addon zip(s) to release '$TAG'"

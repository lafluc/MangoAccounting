#!/bin/zsh
#
# Publishes the app built by build-release.sh as a GitHub release.
#
#   ./distribution/build-release.sh
#   ./distribution/publish-release.sh              # publish
#   ./distribution/publish-release.sh --dry-run    # print the notes and the commands, publish nothing
#
# The release notes are the section of CHANGELOG.md for the version being
# published (the heading "## [2.0] - ..." for version 2.0). If CHANGELOG.md has
# no such section, the notes fall back to a generic text.
#
# Every release carries the zip under the same file name, so the download link
# in README.md (releases/latest/download/<name>) always serves the newest one.
#
# With --dry-run, each safety check still runs. A check that would stop a real
# publish is reported as "would refuse" and the dry run goes on, so that one run
# shows everything that is wrong. Nothing is created, uploaded or pushed.

set -euo pipefail
cd "$(dirname "$0")/.."

REPO="lafluc/MangoAccounting"
BRANCH="main"
BUILD_DIR="build"
APP="$BUILD_DIR/export/MangoAccounting.app"
SOURCE_RECORD="$BUILD_DIR/source-commit"
CHANGELOG="CHANGELOG.md"
# Must stay the same across releases: README.md links to it by this name.
ASSET_NAME="MangoAccounting.zip"

dry_run=0
case "${1:-}" in
  "") ;;
  --dry-run) dry_run=1 ;;
  *) print -u2 "Unknown argument: $1 (expected --dry-run or nothing)"; exit 2 ;;
esac

problems=0
# A failed safety check: fatal for a real publish, reported for a dry run.
refuse() {
  if (( dry_run )); then
    print -u2 "would refuse: $1"
    problems=$((problems + 1))
  else
    print -u2 "$1"
    exit 1
  fi
}

# Prints the body of the "## [<version>]" section of the changelog, without the
# heading and without surrounding blank lines. Prints nothing if there is none.
changelog_section() {
  [[ -f "$CHANGELOG" ]] || return 0
  awk -v want="$1" '
    /^## \[/ {
      if (inside) exit
      heading = $0
      sub(/^## \[/, "", heading)
      sub(/\].*$/, "", heading)
      inside = (heading == want)
      next
    }
    inside { print }
  ' "$CHANGELOG" | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}' | sed '/./,$!d'
}

if [[ -d "$APP" && -f "$SOURCE_RECORD" ]]; then
  version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
  build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
  read -r built_commit built_state < "$SOURCE_RECORD"
else
  refuse "No finished build found. Run ./distribution/build-release.sh first."
  # Dry run only: read the version from the project, and say that nothing was built.
  version="$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' MangoAccounting.xcodeproj/project.pbxproj | sort -u | head -1)"
  build="$(sed -n 's/.*CURRENT_PROJECT_VERSION = \(.*\);/\1/p' MangoAccounting.xcodeproj/project.pbxproj | sort -u | head -1)"
  built_commit=""
  built_state=""
fi
tag="v$version"

# The published app has to match the code on GitHub: built from a clean tree,
# at the commit that is currently the tip of origin/main.
if [[ -n "$built_commit" ]]; then
  [[ "$built_state" == "clean" ]] \
    || refuse "The build was made with uncommitted changes. Commit them and rebuild."
  git fetch --quiet origin "$BRANCH"
  remote_commit="$(git rev-parse "origin/$BRANCH")"
  [[ "$built_commit" == "$remote_commit" ]] \
    || refuse "The build is from $built_commit, but origin/$BRANCH is at $remote_commit. Push, then rebuild."
fi

# The release is created by the active GitHub account of the gh CLI, so that
# account has to be the owner of the repository.
owner="${REPO%%/*}"
active_account="$(gh api user --jq .login 2>/dev/null || true)"
if [[ -z "$active_account" ]]; then
  refuse "Could not read the active GitHub account (gh api user failed). Check gh auth status."
elif [[ "$active_account" != "$owner" ]]; then
  refuse "The active GitHub account is $active_account, but $REPO belongs to $owner. Run: gh auth switch --user $owner"
fi

# The app has to be signed and intact. A Developer ID build must also carry the
# notarisation ticket, or a download opens with a warning on other Macs.
if [[ -d "$APP" ]]; then
  if ! codesign --verify --deep --strict "$APP" 2>/dev/null; then
    refuse "The signature of $APP is not valid (codesign --verify --deep --strict failed). Rebuild with ./distribution/build-release.sh."
  fi
  # Capture the output first: grep -q on a pipe exits at the first match, codesign
  # is then killed by SIGPIPE, and pipefail turns that into a failed test.
  signing_info="$(codesign -dv --verbose=2 "$APP" 2>&1 || true)"
  if grep -q '^Authority=Developer ID Application' <<< "$signing_info"; then
    xcrun stapler validate "$APP" >/dev/null 2>&1 \
      || refuse "$APP is signed with Developer ID but has no valid notarisation ticket. Notarise and staple it first (distribution/README.md, 'Notarising')."
  fi
fi

if gh release view "$tag" --repo "$REPO" >/dev/null 2>&1; then
  refuse "Release $tag already exists. Bump MARKETING_VERSION for a new release."
fi

generic_notes="Download $ASSET_NAME below. For installation, including the one-time macOS security prompt, see https://github.com/$REPO#download-and-install"
notes="$(changelog_section "$version")"
if [[ -n "$notes" ]]; then
  notes="$notes"$'\n\n'"$generic_notes"
  notes_source="the [$version] section of $CHANGELOG"
else
  notes="$generic_notes"
  notes_source="the generic text ($CHANGELOG has no [$version] section)"
  print -u2 "Warning: $CHANGELOG has no [$version] section; using the generic release notes."
fi

if (( dry_run )); then
  print "DRY RUN: nothing will be created, uploaded or pushed.\n"
  print "Would publish MangoAccounting $version (build $build) as $tag, from ${built_commit:-<no build>}"
  print "Release notes come from $notes_source:\n"
  print -r -- "$notes" | sed 's/^/    /'
  print "\nPlanned commands:"
  print "  ditto -c -k --keepParent $APP <staging>/$ASSET_NAME"
  print "  gh release create $tag <staging>/$ASSET_NAME --repo $REPO --target ${built_commit:-<built commit>} --title \"MangoAccounting $version\" --notes <the notes above>"
  if (( problems )); then
    print "\n$problems check(s) would stop a real publish (see 'would refuse' above)."
  else
    print "\nAll checks passed: a real publish would go ahead."
  fi
  exit 0
fi

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto -c -k --keepParent "$APP" "$stage/$ASSET_NAME"

print "Publishing MangoAccounting $version (build $build) as $tag, from $built_commit"
gh release create "$tag" "$stage/$ASSET_NAME" \
  --repo "$REPO" \
  --target "$built_commit" \
  --title "MangoAccounting $version" \
  --notes "$notes"

print "\nLatest download: https://github.com/$REPO/releases/latest/download/$ASSET_NAME"

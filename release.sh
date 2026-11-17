#!/usr/bin/env bash
# Upload the APK you just built to GitHub Releases and print what to paste in the admin panel.
# Usage (from the project folder, after flutter build apk ...):
#   bash release.sh 1.1.0 2 "What is new in this version"
# Needs the GitHub CLI:  sudo pacman -S github-cli   then   gh auth login
set -e
VER="$1"; CODE="$2"; NOTES="${3:-RGC Routine $1}"
REPO="${REPO:-bayazid-bit/rgc-routine-releases}"
APK="build/app/outputs/flutter-apk/app-release.apk"

[ -n "$VER" ] && [ -n "$CODE" ] || { echo 'Usage: bash release.sh <version> <build-number> "notes"'; exit 1; }
command -v gh >/dev/null || { echo "Install the GitHub CLI first: sudo pacman -S github-cli, then run: gh auth login"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Not logged in to GitHub. Run: gh auth login"; exit 1; }
[ -f "$APK" ] || { echo "APK not found. Build it first with flutter build apk --release ..."; exit 1; }

NAME="rgc-routine-$VER-$CODE.apk"
TAG="v$VER-$CODE"
cp "$APK" "/tmp/$NAME"
SHA=$(sha256sum "/tmp/$NAME" | cut -d' ' -f1)

# create the public releases repository the first time
if ! gh repo view "$REPO" >/dev/null 2>&1; then
  echo "Creating public repository $REPO ..."
  gh repo create "$REPO" --public --add-readme --description "RGC Routine app downloads"
fi

gh release create "$TAG" "/tmp/$NAME" --repo "$REPO" --title "RGC Routine $VER" --notes "$NOTES"
URL="https://github.com/$REPO/releases/download/$TAG/$NAME"

echo
echo "Uploaded. Now open the admin panel > App download and enter:"
echo "  Version name : $VER"
echo "  Version code : $CODE"
echo "  APK link     : $URL"
echo "  SHA-256      : $SHA"
echo "Then press Save."

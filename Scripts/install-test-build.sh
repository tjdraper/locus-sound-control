#!/usr/bin/env bash
#
# Builds a notarized copy of the working tree without releasing it, swaps it in for the copy in
# /Applications, and opens it. This app needs no permission grants, but several things only behave
# correctly in a real installed, signed build: launch at login, the Sparkle update flow, Gatekeeper,
# and the offer to move to Applications. A Debug build from Xcode exercises none of them.
#
# Needs the same one-time setup as release.sh, apart from the Sparkle key (see Scripts/README.md).

set -euo pipefail

readonly PROJECT="Locus Sound Control.xcodeproj"
readonly SCHEME="Locus Sound Control"
readonly APP_NAME="Locus Sound Control"
readonly ARTIFACT_NAME="LocusSoundControl"

# The team's App Store Connect API key, shared with the other apps' release scripts.
readonly ASC_OP_ITEM="${LOCUS_ASC_OP_ITEM:-op://Private/Apple Developer Account Admin Key}"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly REPO_ROOT="$PWD"
readonly WORK_DIR="$REPO_ROOT/build/test-build"
readonly ARCHIVE="$WORK_DIR/$ARTIFACT_NAME.xcarchive"
readonly EXPORT_DIR="$WORK_DIR/export"
readonly EXPORTED_APP="$EXPORT_DIR/$APP_NAME.app"
readonly ZIP="$WORK_DIR/$ARTIFACT_NAME.zip"
readonly INSTALLED_APP="/Applications/$APP_NAME.app"
readonly INSTALLED_BINARY="$INSTALLED_APP/Contents/MacOS/$APP_NAME"

fail() {
    echo "error: $*" >&2
    exit 1
}

step() {
    echo
    echo "==> $*"
}

step "Checking prerequisites"

security find-identity -v -p codesigning | grep -q "Developer ID Application" \
    || fail "no Developer ID Application certificate in the keychain (see Scripts/README.md)"

command -v op >/dev/null \
    || fail "the 1Password CLI is missing; install it with 'brew install 1password-cli' (see Scripts/README.md)"

# notarytool only takes the key as a file, so it's written somewhere private for the length of the
# run and removed on the way out, however the run ends.
ASC_KEY_DIR="$(mktemp -d)"
readonly ASC_KEY_DIR
trap 'rm -rf "$ASC_KEY_DIR"' EXIT

ASC_KEY_ID="$(op read "$ASC_OP_ITEM/Key ID")" || fail "couldn't read the Key ID from $ASC_OP_ITEM"
ASC_ISSUER_ID="$(op read "$ASC_OP_ITEM/Issuer ID")" || fail "couldn't read the Issuer ID from $ASC_OP_ITEM"
readonly ASC_KEY_ID ASC_ISSUER_ID
readonly ASC_KEY_PATH="$ASC_KEY_DIR/AuthKey_$ASC_KEY_ID.p8"
op read --out-file "$ASC_KEY_PATH" "$ASC_OP_ITEM/AuthKey_$ASC_KEY_ID.p8" >/dev/null \
    || fail "couldn't read AuthKey_$ASC_KEY_ID.p8 from $ASC_OP_ITEM"
readonly NOTARY_KEY=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")

# Apple's reason is the only clue to most refusals, such as an agreement waiting to be accepted.
if ! notary_check="$(xcrun notarytool history "${NOTARY_KEY[@]}" --output-format json 2>&1)"; then
    echo "$notary_check" >&2
    fail "Apple's notary service turned down the API key in $ASC_OP_ITEM (see Scripts/README.md)"
fi

# Checked here rather than where it is used, because that is on the far side of notarization.
command -v trash >/dev/null \
    || fail "the 'trash' command is missing; install it with 'brew install trash'"

rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"

step "Archiving"
xcodebuild archive \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates

step "Exporting a Developer ID build"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$REPO_ROOT/Scripts/ExportOptions.plist" \
    -exportPath "$EXPORT_DIR" \
    -allowProvisioningUpdates

step "Notarizing (this waits for Apple)"
# Plain `zip` drops the symlinks and extended attributes that a signed bundle needs.
ditto -c -k --keepParent "$EXPORTED_APP" "$ZIP"
xcrun notarytool submit "$ZIP" "${NOTARY_KEY[@]}" --wait

step "Stapling"
xcrun stapler staple "$EXPORTED_APP"
spctl --assess --type exec --verbose=2 "$EXPORTED_APP"

step "Quitting the installed copy"
# Matched by path so a Debug copy running from Xcode, which has the same bundle ID, is left alone.
if pkill -TERM -f "^$INSTALLED_BINARY"; then
    for _ in {1..50}; do
        pgrep -f "^$INSTALLED_BINARY" >/dev/null || break
        sleep 0.1
    done
    pgrep -f "^$INSTALLED_BINARY" >/dev/null && fail "the installed copy did not quit"
fi

step "Replacing $INSTALLED_APP"
[[ -e "$INSTALLED_APP" ]] && trash "$INSTALLED_APP"
ditto "$EXPORTED_APP" "$INSTALLED_APP"

step "Opening"
open "$INSTALLED_APP"

echo
echo "Installed and opened a notarized build of the working tree."

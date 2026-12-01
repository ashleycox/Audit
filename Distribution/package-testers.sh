#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
product_dir="${AUDIT_RELEASE_DIRECTORY:-$project_dir/build/distribution}"
archive="${AUDIT_ARCHIVE_PATH:-$product_dir/AUdit.xcarchive}"
mkdir -p "$product_dir"
stage="$(mktemp -d "$product_dir/.staging.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
source "$project_dir/Distribution/signing-settings.sh"
load_signing_settings "$project_dir" "$stage"
# Validate packaging requirements before starting the archive or export.
: "${AUDIT_INSTALLER_IDENTITY:?Set AUDIT_INSTALLER_IDENTITY in Configuration/Signing.local.xcconfig or the environment.}"
: "${AUDIT_NOTARY_PROFILE:?Set AUDIT_NOTARY_PROFILE in Configuration/Signing.local.xcconfig or the environment.}"
if [[ ! -d "$archive" ]]; then
    xcodebuild -project "$project_dir/AUdit.xcodeproj" -scheme AUdit \
        -configuration Release -destination 'generic/platform=macOS' \
        -archivePath "$archive" -allowProvisioningUpdates archive
fi

write_export_options "$project_dir/Distribution/export-developer-id.plist" "$stage/Export.plist" export
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$stage/export" \
    -exportOptionsPlist "$stage/Export.plist" -allowProvisioningUpdates
app="$stage/export/AUdit.app"
# Check the export's distribution authority before packaging. A locally signed app could pass a
# basic signature integrity check.
verify_developer_id_app "$app"
package="$stage/AUdit.pkg"
productbuild --component "$app" /Applications --sign "$AUDIT_INSTALLER_IDENTITY" --timestamp "$package"
pkgutil --check-signature "$package"
xcrun notarytool submit "$package" --keychain-profile "$AUDIT_NOTARY_PROFILE" --wait \
    --output-format json > "$stage/notarisation.json"
# Continue to stapling only after Apple accepts this submission. A successful command invocation
# does not by itself mean acceptance.
if [[ "$(plutil -extract status raw "$stage/notarisation.json")" != "Accepted" ]]; then
    cat "$stage/notarisation.json" >&2
    exit 1
fi
xcrun stapler staple "$package"
xcrun stapler validate "$package"
spctl --assess --type install --verbose=4 "$package"
mv "$package" "$product_dir/AUdit.pkg"
echo "Verified installer: $product_dir/AUdit.pkg"

#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="${AUDIT_RELEASE_DIRECTORY:-$project_dir/build/distribution}"
mkdir -p "$output_dir"
stage="$(mktemp -d "$output_dir/.archive.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
# Resolve automatic signing from the same Release settings used to build the archive.
source "$project_dir/Distribution/signing-settings.sh"
load_signing_settings "$project_dir" "$stage"
archive="${AUDIT_ARCHIVE_PATH:-$stage/AUdit.xcarchive}"
if [[ ! -d "$archive" ]]; then
    xcodebuild -project "$project_dir/AUdit.xcodeproj" -scheme AUdit -configuration Release \
        -destination 'generic/platform=macOS' -archivePath "$archive" -allowProvisioningUpdates archive
fi

write_export_options "$project_dir/Distribution/export-developer-id.plist" "$stage/Notarise.plist" upload
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$stage/Notarise.plist" \
    -exportPath "$stage/submission" -allowProvisioningUpdates

# Poll the archive's existing notarisation submission. Retry only the pending state and surface all
# other export errors.
for ((attempt=1; attempt<=90; attempt++)); do
    if xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$stage/ticketed" \
        -allowProvisioningUpdates > "$stage/export.log" 2>&1; then
        break
    fi
    cat "$stage/export.log" >&2
    if ! grep -Ei 'processing and not ready|still (being )?process(ed|ing)' "$stage/export.log" >/dev/null; then
        exit 1
    fi
    if [[ $attempt -eq 90 ]]; then exit 1; fi
    sleep 20
done
app="$stage/ticketed/AUdit.app"
if xattr -p com.apple.FinderInfo "$app" >/dev/null 2>&1; then
    xattr -d com.apple.FinderInfo "$app"
fi
verify_developer_id_app "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=4 "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/AUdit-Testers.zip"
mv "$stage/AUdit-Testers.zip" "$output_dir/AUdit-Testers.zip"
echo "Verified archive at $output_dir/AUdit-Testers.zip"

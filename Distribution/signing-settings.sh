# Source this from the packaging scripts. Read the effective project settings through Xcode
# so archive and export use the same team, including any local xcconfig overrides.
load_signing_settings() {
    local project_dir="$1" staging_dir="$2"
    local settings="$staging_dir/SigningSettings.json"
    xcodebuild -project "$project_dir/AUdit.xcodeproj" -target AUdit -configuration Release \
        -showBuildSettings -json > "$settings" || return

    AUDIT_EXPORT_TEAM="$(plutil -extract 0.buildSettings.DEVELOPMENT_TEAM raw -expect string "$settings" 2>/dev/null || true)"
    if [[ ! "$AUDIT_EXPORT_TEAM" =~ ^[A-Z0-9]{10}$ ]]; then
        echo 'Set a Team ID in Configuration/Signing.local.xcconfig before packaging. See docs/build-and-distribution.md.' >&2
        return 1
    fi
    if [[ "$(plutil -extract 0.buildSettings.ENABLE_HARDENED_RUNTIME raw -expect string "$settings")" != YES ]]; then
        echo 'The Release app must use the hardened runtime for Developer ID packaging.' >&2
        return 1
    fi
    # Preserve explicit environment overrides. Only the Keychain profile name belongs in the
    # build settings. notarytool reads its credentials separately from Keychain.
    AUDIT_INSTALLER_IDENTITY="${AUDIT_INSTALLER_IDENTITY:-$(plutil -extract 0.buildSettings.AUDIT_INSTALLER_IDENTITY raw -expect string "$settings" 2>/dev/null || true)}"
    AUDIT_NOTARY_PROFILE="${AUDIT_NOTARY_PROFILE:-$(plutil -extract 0.buildSettings.AUDIT_NOTARY_PROFILE raw -expect string "$settings" 2>/dev/null || true)}"
    rm "$settings"
}

write_export_options() {
    local template="$1" options="$2" destination="$3"
    cp "$template" "$options"
    plutil -insert teamID -string "$AUDIT_EXPORT_TEAM" "$options"
    plutil -replace destination -string "$destination" "$options"
}

verify_developer_id_app() {
    local app="$1" signature
    codesign --verify --deep --strict "$app" || return
    signature="$(codesign -dvvv "$app" 2>&1)" || return
    if ! grep -q '^Authority=Developer ID Application:' <<< "$signature" ||
       ! grep -Fxq "TeamIdentifier=$AUDIT_EXPORT_TEAM" <<< "$signature" ||
       ! grep -Eq '^CodeDirectory .*flags=.*\([^)]*runtime' <<< "$signature"; then
        echo 'The exported app needs a hardened Developer ID Application signature from the configured team.' >&2
        return 1
    fi
}

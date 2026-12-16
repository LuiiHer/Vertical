#!/bin/bash
# Sourced by the app and DMG packagers. A completed job still has to be accepted.
submit_for_notarization() {
    local artifact="$1" profile="$2" result status
    result="$(xcrun notarytool submit "$artifact" --keychain-profile "$profile" --wait --output-format json)" || return
    printf '%s\n' "$result"
    status="$(printf '%s' "$result" | /usr/bin/plutil -extract status raw -o - -)" || return
    if [ "$status" != Accepted ]; then
        echo "Error: Apple notarization returned $status. Use the submission ID above with notarytool log." >&2
        return 1
    fi
}

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=""
configuration=""
sign_mode="adhoc"
sign_identity=""
ubo_archive=""
ubol_stock_zip=""
redist_ubol=0
skip_ubol="${VERTICAL_SKIP_UBOL:-0}"
app_version="${VERTICAL_VERSION:-0.1.0}"
build_number="${VERTICAL_BUILD_NUMBER:-40}"
feed_url="${VERTICAL_SPARKLE_FEED_URL:-}"
public_ed_key="${VERTICAL_SPARKLE_PUBLIC_ED_KEY:-}"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --configuration)
            shift
            configuration="${1:-}"
            case "$configuration" in debug|release) ;; *) printf 'Expected debug or release.\n' >&2; exit 2 ;; esac
            ;;
        --version)
            shift
            app_version="${1:-}"
            ;;
        --build-number)
            shift
            build_number="${1:-}"
            ;;
        --feed-url)
            shift
            feed_url="${1:-}"
            ;;
        --public-ed-key)
            shift
            public_ed_key="${1:-}"
            ;;
        --ubo-qa)
            shift
            qa_root=${1:?Expected a new absolute QA directory}
            [[ "$qa_root" = /* ]] || exit 2
            mkdir "$qa_root"
            mode="--ubo-qa"
            ;;
        --ubo-upstream)
            shift
            ubo_archive=${1:?Expected the pinned MV2 ZIP}
            ;;
        --isolated)
            mode="--isolated"
            ;;
        --stable-dev-sign)
            sign_mode="stable-dev"
            ;;
        --sign-identity)
            shift
            sign_mode="explicit"
            sign_identity="${1:-}"
            [ -n "$sign_identity" ] || { printf 'Falta identidad para --sign-identity\n' >&2; exit 2; }
            ;;
        --without-ubol)
            skip_ubol=1
            redist_ubol=0
            ;;
        --with-redistributable-ubol)
            redist_ubol=1
            skip_ubol=0
            ;;
        --ubol-stock-zip)
            shift
            ubol_stock_zip="${1:-}"
            [ -n "$ubol_stock_zip" ] || { printf 'Missing path for --ubol-stock-zip\n' >&2; exit 2; }
            skip_ubol=0
            redist_ubol=0
            ;;
        *)
            printf 'Uso: %s [--isolated | --ubo-qa <new-directory>] [--configuration debug|release] [--version X.Y.Z] [--build-number N] [--feed-url URL] [--public-ed-key KEY] [--stable-dev-sign | --sign-identity <id>] [--without-ubol | --with-redistributable-ubol | --ubol-stock-zip <safari.zip>]\n' "$0" >&2
            exit 2
            ;;
    esac
    shift
done

if ! [[ "$app_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Error: CFBundleShortVersionString must be numeric X.Y.Z (got: %s).\n' "$app_version" >&2
    exit 2
fi
if ! [[ "$build_number" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Error: CFBundleVersion must be a positive monotonic integer (got: %s).\n' "$build_number" >&2
    exit 2
fi
if [[ -n "$feed_url" || -n "$public_ed_key" ]]; then
    python3 - "$feed_url" "$public_ed_key" <<'PYVALIDATE'
import base64
import binascii
import sys
from urllib.parse import urlsplit

feed, key = sys.argv[1:]
try:
    url = urlsplit(feed)
    valid = (url.scheme == "https" and url.hostname and not url.username and
             not url.password and not url.fragment and not any(c.isspace() for c in feed)
             and len(base64.b64decode(key, validate=True)) == 32)
except (ValueError, binascii.Error):
    valid = False
if not valid:
    raise SystemExit("Update configuration requires an HTTPS feed and a 32-byte EdDSA public key.")
PYVALIDATE
fi

case "$mode" in
    --ubo-qa)
        build_args=(--scratch-path "$qa_root/swift" -Xswiftc -DVERTICAL_ISOLATED_BUILD -Xswiftc -DVERTICAL_UBO_QA)
        app="$qa_root/Vertical uBO Lab.app"
        bundle_id="com.vertical.webkit.ubo-qa.$(uuidgen | tr '[:upper:]' '[:lower:]')"
        app_name="Vertical uBO Lab"
        url_type=""
        doc_types=""
        ;;
    --isolated)
        build_args=(--scratch-path .build-isolated -Xswiftc -DVERTICAL_ISOLATED_BUILD)
        app="$PWD/build/Vertical Alpha QA.app"
        bundle_id="com.vertical.webkit.qa"
        app_name="Vertical Alpha QA"
        url_type='<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Web site URL</string><key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array><key>LSHandlerRank</key><string>Alternate</string></dict></array>'
        doc_types=""
        ;;
    "")
        build_args=()
        app="$PWD/build/Vertical Alpha Native.app"
        bundle_id="com.vertical.webkit"
        app_name="Vertical Alpha"
        url_type='<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Web site URL</string><key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array><key>LSHandlerRank</key><string>Alternate</string></dict><dict><key>CFBundleURLName</key><string>com.vertical.webkit.open</string><key>CFBundleURLSchemes</key><array><string>vertical-alpha</string></array></dict></array>'
        doc_types='<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>PDF Document</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array><string>com.adobe.pdf</string></array></dict></array>'
        ;;
esac

if [ -n "$configuration" ]; then
    build_args+=(-c "$configuration")
    if [ "$mode" = "--isolated" ]; then
        app="$PWD/build/$configuration/Vertical Alpha QA.app"
    fi
fi

resolved_sign="-"
case "$sign_mode" in
    adhoc)
        resolved_sign="-"
        ;;
    stable-dev)
        detected=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development:/{hash=$2} END{print hash}')
        if [ -n "$detected" ]; then
            resolved_sign="$detected"
        else
            printf 'Error: no valid Apple Development signing identity found; --stable-dev-sign refuses ad-hoc fallback.\n' >&2
            exit 1
        fi
        ;;
    explicit)
        resolved_sign="$sign_identity"
        ;;
esac

if [ -n "$ubo_archive" ]; then
    printf '%s  %s\n' e76a1912426caa7b8679ad11dd140d1529c23db22ddbe892b6f901e9b7763456 "$ubo_archive" | shasum -a 256 -c -
    build_args+=(-Xswiftc -DVERTICAL_UBO)
fi

swift build ${build_args[@]+"${build_args[@]}"}
bin_path="$(swift build ${build_args[@]+"${build_args[@]}"} --show-bin-path)"
binary="$bin_path/Vertical"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$binary" "$app/Contents/MacOS/Vertical"
if ! otool -l "$app/Contents/MacOS/Vertical" | grep -q '@executable_path/../Frameworks'; then
    install_name_tool -add_rpath '@executable_path/../Frameworks' "$app/Contents/MacOS/Vertical"
fi

scratch_root="$(dirname "$(dirname "$bin_path")")"
sparkle_fw=""
for candidate in \
    "$bin_path/Sparkle.framework" \
    "$scratch_root/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
    ".build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
    ".build-isolated/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
do
    if [ -d "$candidate" ]; then
        sparkle_fw="$candidate"
        break
    fi
done
if [ -z "$sparkle_fw" ]; then
    printf 'Error: Sparkle.framework not found in SwiftPM build artifacts.\n' >&2
    exit 1
fi
rm -rf "$app/Contents/Frameworks/Sparkle.framework"
ditto "$sparkle_fw" "$app/Contents/Frameworks/Sparkle.framework"

cp Sources/Vertical/defaults.json "$app/Contents/Resources/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Resources/AppIcons Resources/NewTabLogos "$app/Contents/Resources/"
[ -d Resources/SiteIcons ] && cp -R Resources/SiteIcons "$app/Contents/Resources/"
cp -R Resources/en.lproj Resources/es.lproj "$app/Contents/Resources/"
cp Resources/ContentRules.json Resources/ContentRules-LICENSE.txt "$app/Contents/Resources/"
legal="$app/Contents/Resources/Legal"
mkdir -p "$legal/licenses"
cp LICENSE COPYRIGHT.md THIRD_PARTY_NOTICES.md "$legal/"
cp licenses/Search-MIT.txt licenses/Vane-MIT.txt licenses/Sparkle-MIT.txt "$legal/licenses/"
cp docs/release-component-inventory.md "$legal/"
if [ "$skip_ubol" -eq 1 ]; then
    printf '[BUILD] Omitting BundledExtensions/ubol-stock (--without-ubol): built-in OfflineContentRules (Resources/ContentRules.json) remains active.\n'
elif [ "$redist_ubol" -eq 1 ] && [ -x Extensions/uBOL-Redistributable/build-redistributable.sh ]; then
    mkdir -p "$app/Contents/Resources/BundledExtensions"
    Extensions/uBOL-Redistributable/build-redistributable.sh "$app/Contents/Resources/BundledExtensions/ubol-stock"
elif [ -x Extensions/uBOL-Stock/build-stock.sh ]; then
    mkdir -p "$app/Contents/Resources/BundledExtensions"
    if [ -n "$ubol_stock_zip" ]; then
        Extensions/uBOL-Stock/build-stock.sh --from-zip "$ubol_stock_zip" "$app/Contents/Resources/BundledExtensions/ubol-stock"
    else
        Extensions/uBOL-Stock/build-stock.sh "$app/Contents/Resources/BundledExtensions/ubol-stock"
    fi
fi
if [ -n "$ubo_archive" ]; then
    package_stage=$(mktemp -d)
    trap 'rm -rf "$package_stage"' EXIT
    unzip -q "$ubo_archive" -d "$package_stage"
    python3 Scripts/ubo-qa/adapt.py "$package_stage/uBlock0.chromium"
    cat Scripts/ubo-qa/adapt.py Scripts/ubo-qa/policy.js Scripts/ubo-qa/projection.js | shasum -a 256 | awk '{print $1}' > "$package_stage/uBlock0.chromium/vertical-revision"
    cp -R "$package_stage/uBlock0.chromium" "$app/Contents/Resources/"
    cp docs/ubo-mv2-candidate.md "$app/Contents/Resources/"
fi

sparkle_plist=""
if [ -n "$feed_url" ]; then
    escaped_feed="$(python3 -c 'import sys; from xml.sax.saxutils import escape; print(escape(sys.argv[1]))' "$feed_url")"
    sparkle_plist+="<key>SUFeedURL</key><string>$escaped_feed</string>"
fi
if [ -n "$public_ed_key" ]; then
    sparkle_plist+="<key>SUPublicEDKey</key><string>$public_ed_key</string>"
fi

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleExecutable</key><string>Vertical</string>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleName</key><string>$app_name</string>
<key>CFBundleDisplayName</key><string>$app_name</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$app_version</string>
<key>CFBundleVersion</key><string>$build_number</string>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>com.vertical.webkit.tab-transfer</string>
<key>UTTypeDescription</key><string>Vertical Tab Transfer</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
<key>NSHighResolutionCapable</key><true/>
<key>NSCameraUsageDescription</key><string>Allow a website to use your camera when you choose.</string>
<key>NSMicrophoneUsageDescription</key><string>Allow a website to use your microphone when you choose.</string>
<key>NSLocationUsageDescription</key><string>Allow a website to request your location when you choose.</string>
<key>SUEnableAutomaticChecks</key><false/>
<key>SUEnableSystemProfiling</key><false/>
<key>SUAutomaticallyUpdate</key><false/>
<key>SUAllowsAutomaticUpdates</key><true/>
$sparkle_plist
$url_type
$doc_types
</dict></plist>
PLIST

# Sign nested Sparkle components inside-out before signing the outer app bundle.
sparkle_ver="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
for xpc in "$sparkle_ver/XPCServices/"*.xpc; do
    [ -d "$xpc" ] && codesign --force --sign "$resolved_sign" "$xpc"
done
[ -d "$sparkle_ver/Updater.app" ] && codesign --force --sign "$resolved_sign" "$sparkle_ver/Updater.app"
[ -f "$sparkle_ver/Autoupdate" ] && codesign --force --sign "$resolved_sign" "$sparkle_ver/Autoupdate"
codesign --force --sign "$resolved_sign" "$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign "$resolved_sign" "$app"
codesign --verify --deep --strict "$app"
printf 'SIGN_IDENTITY=%s\n' "$resolved_sign"
printf '%s\n' "$app"

#!/bin/bash
#MISE description="Bundles the CLI for fork releases (supports both signed and unsigned builds)"

set -e

SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
source $MISE_PROJECT_ROOT/mise/utilities/setup.sh

# Color codes
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

print_status() {
    echo -e "${GREEN}▶ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠ $1${NC}"
}

# Configuration
BUILD_DIRECTORY=$MISE_PROJECT_ROOT/build
TMP_DIR=$(mktemp -d)
trap "rm -rf $TMP_DIR" EXIT
DERIVED_DATA_PATH=$TMP_DIR/derived-data
XCODE_WORKSPACE_PATH=$MISE_PROJECT_ROOT/Tuist.xcworkspace

# Check if signing is enabled (requires APPLE_CERTIFICATE_BASE64 to be set)
SIGNING_ENABLED=false
if [ -n "$APPLE_CERTIFICATE_BASE64" ] && [ -n "$APPLE_TEAM_ID" ]; then
    SIGNING_ENABLED=true
    print_status "Code signing ENABLED - will sign and notarize"
else
    print_warning "Code signing DISABLED - building unsigned binary"
    print_warning "Users will need to run: xattr -d com.apple.quarantine tuist"
fi

# Setup keychain for signing (only in CI with signing enabled)
if [ "$SIGNING_ENABLED" = true ] && [ "${CI:-}" = "true" ]; then
    print_status "Setting up keychain for signing..."
    KEYCHAIN_PATH=$TMP_DIR/keychain.keychain
    KEYCHAIN_PASSWORD=$(uuidgen)
    
    security create-keychain -p $KEYCHAIN_PASSWORD $KEYCHAIN_PATH
    security set-keychain-settings -lut 21600 $KEYCHAIN_PATH
    security default-keychain -s $KEYCHAIN_PATH
    security unlock-keychain -p $KEYCHAIN_PASSWORD $KEYCHAIN_PATH
    
    # Import certificate from base64 environment variable
    echo "$APPLE_CERTIFICATE_BASE64" | base64 -d > $TMP_DIR/certificate.p12
    security import $TMP_DIR/certificate.p12 -P "$APPLE_CERTIFICATE_PASSWORD" -A
    
    CERTIFICATE_NAME="Developer ID Application: ${APPLE_DEVELOPER_NAME} (${APPLE_TEAM_ID})"
fi

echo "$(format_section "Cleaning previous build")"
rm -rf $MISE_PROJECT_ROOT/Tuist.xcodeproj
rm -rf $MISE_PROJECT_ROOT/Tuist.xcworkspace
rm -rf $BUILD_DIRECTORY
mkdir -p $BUILD_DIRECTORY

echo "$(format_section "Building CLI")"

echo "$(format_subsection "Generating Xcode project")"
TUIST_FORCE_STATIC_LINKING=1 tuist generate --no-binary-cache --path $MISE_PROJECT_ROOT --no-open

echo "$(format_subsection "Building tuist executable")"
xcodebuild \
    -configuration Release \
    -workspace $XCODE_WORKSPACE_PATH \
    -scheme tuist \
    -derivedDataPath $DERIVED_DATA_PATH \
    -destination generic/platform=macOS \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="\"\"" \
    CODE_SIGN_ENTITLEMENTS="\"\"" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO

mv $DERIVED_DATA_PATH/Build/Products/Release/tuist $BUILD_DIRECTORY/tuist

echo "$(format_subsection "Building ProjectDescription framework")"
tuist generate --no-open --no-binary-cache --path $MISE_PROJECT_ROOT

xcrun xcodebuild \
    -workspace $XCODE_WORKSPACE_PATH \
    -scheme ProjectDescription \
    -derivedDataPath $DERIVED_DATA_PATH \
    -configuration Release \
    -destination platform=macOS \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES \
    ARCHS='arm64 x86_64' \
    ONLY_ACTIVE_ARCH=NO \
    clean build

rsync -a $DERIVED_DATA_PATH/Build/Products/Release/ProjectDescription.framework $BUILD_DIRECTORY/
rsync -a $DERIVED_DATA_PATH/Build/Products/Release/ProjectDescription.framework.dSYM $BUILD_DIRECTORY/ 2>/dev/null || true

echo "$(format_subsection "Copying templates")"
cp -r $MISE_PROJECT_ROOT/cli/Templates $BUILD_DIRECTORY/Templates

echo "$(format_section "Bundling")"

(
    cd $BUILD_DIRECTORY || exit 1

    if [ "$SIGNING_ENABLED" = true ]; then
        echo "$(format_subsection "Signing binaries")"
        /usr/bin/codesign --sign "$CERTIFICATE_NAME" --timestamp --options runtime --verbose tuist
        /usr/bin/codesign --sign "$CERTIFICATE_NAME" --timestamp --options runtime --verbose ProjectDescription.framework

        echo "$(format_subsection "Notarizing")"
        zip -q -r --symlinks "notarization-bundle.zip" tuist ProjectDescription.framework

        RAW_JSON=$(xcrun notarytool submit "notarization-bundle.zip" \
            --apple-id "$APPLE_ID" \
            --team-id "$APPLE_TEAM_ID" \
            --password "$APPLE_ID_PASSWORD" \
            --output-format json)
        echo "$RAW_JSON"
        SUBMISSION_ID=$(echo "$RAW_JSON" | jq -r '.id')
        echo "Submission ID: $SUBMISSION_ID"

        while true; do
            STATUS=$(xcrun notarytool info "$SUBMISSION_ID" \
                --apple-id "$APPLE_ID" \
                --team-id "$APPLE_TEAM_ID" \
                --password "$APPLE_ID_PASSWORD" \
                --output-format json | jq -r '.status')

            case $STATUS in
                "Accepted")
                    echo -e "${GREEN}Notarization succeeded!${NC}"
                    break
                    ;;
                "In Progress")
                    echo "Notarization in progress... waiting 30 seconds"
                    sleep 30
                    ;;
                "Invalid"|"Rejected")
                    echo "Notarization failed with status: $STATUS"
                    xcrun notarytool log "$SUBMISSION_ID" \
                        --apple-id "$APPLE_ID" \
                        --team-id "$APPLE_TEAM_ID" \
                        --password "$APPLE_ID_PASSWORD"
                    exit 1
                    ;;
                *)
                    echo "Unknown status: $STATUS"
                    exit 1
                    ;;
            esac
        done
        rm "notarization-bundle.zip"
    fi

    echo "$(format_subsection "Creating tuist.zip")"
    zip -q -r --symlinks tuist.zip tuist ProjectDescription.framework ProjectDescription.framework.dSYM Templates 2>/dev/null || \
    zip -q -r --symlinks tuist.zip tuist ProjectDescription.framework Templates

    echo "$(format_subsection "Creating ProjectDescription.xcframework.zip")"
    xcodebuild -create-xcframework -framework ProjectDescription.framework -output ProjectDescription.xcframework
    zip -q -r --symlinks ProjectDescription.xcframework.zip ProjectDescription.xcframework

    echo "$(format_subsection "Cleaning up intermediate files")"
    rm -rf tuist ProjectDescription.framework ProjectDescription.xcframework ProjectDescription.framework.dSYM Templates 2>/dev/null || true

    echo "$(format_subsection "Generating checksums")"
    : > SHASUMS256.txt
    : > SHASUMS512.txt

    for file in *.zip; do
        if [ -f "$file" ]; then
            echo "$(shasum -a 256 "$file" | awk '{print $1}') ./$file" >> SHASUMS256.txt
            echo "$(shasum -a 512 "$file" | awk '{print $1}') ./$file" >> SHASUMS512.txt
        fi
    done

    echo ""
    print_status "Build complete! Artifacts in $BUILD_DIRECTORY:"
    ls -la
)

if [ "$SIGNING_ENABLED" = false ]; then
    echo ""
    print_warning "REMINDER: Binary is unsigned. Users must run:"
    print_warning "  xattr -d com.apple.quarantine tuist"
    print_warning "  xattr -d com.apple.quarantine ProjectDescription.framework"
fi

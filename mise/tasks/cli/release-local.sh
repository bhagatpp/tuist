#!/bin/bash
#MISE description="Build signed CLI locally and publish to GitHub Releases"

set -e

source $MISE_PROJECT_ROOT/mise/utilities/setup.sh

# Color codes
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[1;36m'
NC='\033[0m'

print_status() { echo -e "${GREEN}▶ $1${NC}"; }
print_warning() { echo -e "${YELLOW}⚠ $1${NC}"; }
print_error() { echo -e "${RED}✖ $1${NC}"; }
print_header() { echo -e "${CYAN}═══════════════════════════════════════${NC}"; echo -e "${CYAN}  $1${NC}"; echo -e "${CYAN}═══════════════════════════════════════${NC}"; }

# =============================================================================
# FORK CONFIGURATION - Edit these values for your fork
# =============================================================================
FORK_REMOTE="origin"                                    # Your fork's remote name
UPSTREAM_REMOTE="upstream"                              # Upstream tuist/tuist remote
UPSTREAM_URL="https://github.com/tuist/tuist.git"       # Upstream repo URL
FORK_URL="https://github.com/bhagatpp/tuist.git"        # Your fork's URL

# Commits to cherry-pick on top of upstream (in order)
# Add your custom commits here - they will be applied in order
CUSTOM_COMMITS=(
    "45dcb08d941334cf8fd08b6ef10bbe221496e831"  # fix: test targets are not generated for local SPMs
)
# =============================================================================

# Parse arguments
VERSION=""
SKIP_BUILD=false
SKIP_SYNC=false
DRY_RUN=false

usage() {
    echo "Usage: $0 --version VERSION [--skip-build] [--skip-sync] [--dry-run]"
    echo ""
    echo "Options:"
    echo "  --version VERSION   Upstream Tuist version to base release on (e.g., 4.135.0)"
    echo "  --skip-build        Skip building, just upload existing artifacts"
    echo "  --skip-sync         Skip syncing with upstream (use current branch state)"
    echo "  --dry-run           Show what would be done without doing it"
    echo ""
    echo "This script will:"
    echo "  1. Checkout upstream tag (e.g., 4.135.0)"
    echo "  2. Cherry-pick your custom commits on top"
    echo "  3. Build, sign, and create a GitHub release"
    echo ""
    echo "Example:"
    echo "  mise run cli:release-local --version 4.135.0"
    exit 1
}

while [[ "$#" -gt 0 ]]; do
    case $1 in
        --version) VERSION="$2"; shift ;;
        --skip-build) SKIP_BUILD=true ;;
        --skip-sync) SKIP_SYNC=true ;;
        --dry-run) DRY_RUN=true ;;
        -h|--help) usage ;;
        *) ;;
    esac
    shift
done

if [ -z "$VERSION" ]; then
    print_error "Version is required"
    usage
fi

TAG_NAME="fork-$VERSION"
UPSTREAM_TAG="$VERSION"
BUILD_DIRECTORY=$MISE_PROJECT_ROOT/build

print_header "Local Release: $TAG_NAME"
echo "  Based on upstream: $UPSTREAM_TAG"
echo "  Custom commits: ${#CUSTOM_COMMITS[@]}"
echo ""

# Check prerequisites
print_status "Checking prerequisites..."

if ! command -v gh &> /dev/null; then
    print_error "GitHub CLI (gh) is required. Install with: brew install gh"
    exit 1
fi

if ! gh auth status &> /dev/null; then
    print_error "Not authenticated with GitHub. Run: gh auth login"
    exit 1
fi

# Setup remotes
print_status "Setting up git remotes..."
if ! git remote get-url "$UPSTREAM_REMOTE" &> /dev/null; then
    git remote add "$UPSTREAM_REMOTE" "$UPSTREAM_URL"
    print_status "Added upstream remote: $UPSTREAM_URL"
fi

# Signing configuration
# For internal/organization use, signing is optional
# Set SIGN_BINARIES=true and configure below if you want signed builds
SIGN_BINARIES=false
NOTARIZE=false

if [ "$SIGN_BINARIES" = true ]; then
    print_status "Looking for signing identity..."
    SIGNING_IDENTITY=$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed 's/.*"\(.*\)".*/\1/')
    
    if [ -z "$SIGNING_IDENTITY" ]; then
        print_warning "No Developer ID Application certificate found"
        SIGN_BINARIES=false
    else
        print_status "Found: $SIGNING_IDENTITY"
    fi
else
    print_status "Building unsigned (for internal use)"
fi

if [ "$DRY_RUN" = true ]; then
    echo ""
    print_header "DRY RUN - Would perform:"
    echo "  Upstream version: $UPSTREAM_TAG"
    echo "  Fork tag: $TAG_NAME"
    echo "  Custom commits to apply: ${#CUSTOM_COMMITS[@]}"
    for commit in "${CUSTOM_COMMITS[@]}"; do
        echo "    - $commit"
    done
    echo "  Signed: $SIGN_BINARIES (for internal use, signing not required)"
    exit 0
fi

# =============================================================================
# SYNC WITH UPSTREAM AND APPLY CUSTOM COMMITS
# =============================================================================
if [ "$SKIP_SYNC" = false ]; then
    print_header "Syncing with Upstream"
    
    # Save current branch
    ORIGINAL_BRANCH=$(git rev-parse --abbrev-ref HEAD)
    
    # Fetch upstream
    print_status "Fetching upstream..."
    git fetch "$UPSTREAM_REMOTE" --tags --quiet
    
    # Check if upstream tag exists
    if ! git rev-parse "$UPSTREAM_TAG" &> /dev/null; then
        print_error "Upstream tag '$UPSTREAM_TAG' not found!"
        print_status "Available recent tags:"
        git tag -l | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -10
        exit 1
    fi
    
    # Create a release branch
    RELEASE_BRANCH="release/$TAG_NAME"
    print_status "Creating release branch: $RELEASE_BRANCH"
    
    # Delete existing release branch if it exists
    git branch -D "$RELEASE_BRANCH" 2>/dev/null || true
    
    # Create new branch from upstream tag
    git checkout -b "$RELEASE_BRANCH" "$UPSTREAM_TAG"
    
    # Fetch fork to get custom commits
    print_status "Fetching fork for custom commits..."
    if git remote get-url fork &> /dev/null; then
        git fetch fork --quiet
    else
        git remote add fork "$FORK_URL"
        git fetch fork --quiet
    fi
    
    # Apply custom commits
    if [ ${#CUSTOM_COMMITS[@]} -gt 0 ]; then
        print_status "Applying ${#CUSTOM_COMMITS[@]} custom commit(s)..."
        
        for commit in "${CUSTOM_COMMITS[@]}"; do
            print_status "Cherry-picking: $commit"
            
            # Try to cherry-pick
            if git cherry-pick "$commit" --no-commit; then
                git commit -m "$(git log -1 --format=%B $commit)" --no-verify
                echo -e "  ${GREEN}✓ Applied successfully${NC}"
            else
                echo ""
                print_error "Failed to cherry-pick commit: $commit"
                print_warning "There may be conflicts. Options:"
                echo "  1. Resolve conflicts manually, then run: git cherry-pick --continue"
                echo "  2. Skip this commit: git cherry-pick --skip"
                echo "  3. Abort and try again: git cherry-pick --abort"
                echo ""
                print_warning "After resolving, re-run with --skip-sync to continue the build"
                exit 1
            fi
        done
        
        echo ""
        print_status "All custom commits applied successfully!"
    fi
    
    echo ""
    print_status "Release branch ready: $RELEASE_BRANCH"
    echo "  Base: $UPSTREAM_TAG"
    echo "  + ${#CUSTOM_COMMITS[@]} custom commit(s)"
else
    print_warning "Skipping upstream sync (using current branch state)"
fi

# Build
if [ "$SKIP_BUILD" = false ]; then
    print_header "Building CLI"
    
    TMP_DIR=$(mktemp -d)
    trap "rm -rf $TMP_DIR" EXIT
    DERIVED_DATA_PATH=$TMP_DIR/derived-data
    XCODE_WORKSPACE_PATH=$MISE_PROJECT_ROOT/Tuist.xcworkspace
    
    # Update version
    print_status "Updating version to $VERSION..."
    sed -i '' -e "s/@TaskLocal public static var version: String! = \".*\"/@TaskLocal public static var version: String! = \"$VERSION\"/" \
        "cli/Sources/TuistSupport/Constants.swift"
    sed -i '' "s/tuist = \".*\"/tuist = \"$VERSION\"/" mise.toml
    
    # Clean
    print_status "Cleaning previous build..."
    rm -rf $MISE_PROJECT_ROOT/Tuist.xcodeproj
    rm -rf $MISE_PROJECT_ROOT/Tuist.xcworkspace
    rm -rf $BUILD_DIRECTORY
    mkdir -p $BUILD_DIRECTORY
    
    # Generate and build
    print_status "Generating Xcode project..."
    TUIST_FORCE_STATIC_LINKING=1 tuist generate --no-binary-cache --path $MISE_PROJECT_ROOT --no-open
    
    print_status "Building tuist executable..."
    xcodebuild \
        -configuration Release \
        -workspace $XCODE_WORKSPACE_PATH \
        -scheme tuist \
        -derivedDataPath $DERIVED_DATA_PATH \
        -destination generic/platform=macOS \
        ONLY_ACTIVE_ARCH=NO \
        CODE_SIGN_IDENTITY="\"\"" \
        CODE_SIGNING_ALLOWED=NO
    
    mv $DERIVED_DATA_PATH/Build/Products/Release/tuist $BUILD_DIRECTORY/tuist
    
    print_status "Building ProjectDescription framework..."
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
    cp -r $MISE_PROJECT_ROOT/cli/Templates $BUILD_DIRECTORY/Templates
    
    # Sign
    if [ "$SIGN_BINARIES" = true ]; then
        print_status "Signing binaries..."
        cd $BUILD_DIRECTORY
        /usr/bin/codesign --sign "$SIGNING_IDENTITY" --timestamp --options runtime --verbose tuist
        /usr/bin/codesign --sign "$SIGNING_IDENTITY" --timestamp --options runtime --verbose ProjectDescription.framework
        
        # Notarize
        if [ "$NOTARIZE" = true ]; then
            print_status "Submitting for notarization..."
            zip -q -r --symlinks "notarization-bundle.zip" tuist ProjectDescription.framework
            
            xcrun notarytool submit "notarization-bundle.zip" \
                --apple-id "$APPLE_ID" \
                --team-id "$APPLE_TEAM_ID" \
                --password "$APPLE_PASSWORD" \
                --wait
            
            rm "notarization-bundle.zip"
            print_status "Notarization complete!"
        fi
        cd $MISE_PROJECT_ROOT
    fi
    
    # Bundle
    print_status "Creating archives..."
    cd $BUILD_DIRECTORY
    
    zip -q -r --symlinks tuist.zip tuist ProjectDescription.framework Templates
    xcodebuild -create-xcframework -framework ProjectDescription.framework -output ProjectDescription.xcframework
    zip -q -r --symlinks ProjectDescription.xcframework.zip ProjectDescription.xcframework
    
    # Cleanup intermediate files
    rm -rf tuist ProjectDescription.framework ProjectDescription.xcframework Templates
    
    # Checksums
    print_status "Generating checksums..."
    : > SHASUMS256.txt
    : > SHASUMS512.txt
    for file in *.zip; do
        echo "$(shasum -a 256 "$file" | awk '{print $1}') ./$file" >> SHASUMS256.txt
        echo "$(shasum -a 512 "$file" | awk '{print $1}') ./$file" >> SHASUMS512.txt
    done
    
    cd $MISE_PROJECT_ROOT
fi

# Verify artifacts exist
print_status "Verifying artifacts..."
for file in tuist.zip ProjectDescription.xcframework.zip SHASUMS256.txt SHASUMS512.txt; do
    if [ ! -f "$BUILD_DIRECTORY/$file" ]; then
        print_error "Missing artifact: $file"
        exit 1
    fi
done
echo "  $(ls -la $BUILD_DIRECTORY/)"

# Create tag
print_header "Publishing to GitHub"

print_status "Creating tag $TAG_NAME..."
git tag -f "$TAG_NAME"

print_status "Pushing tag..."
git push origin "$TAG_NAME" --force

# Create release
print_status "Creating GitHub Release..."

RELEASE_NOTES="Fork release based on Tuist $VERSION

**Custom patches applied:**
- fix: test targets are not generated for local SPMs

## Installation

\`\`\`bash
curl -L https://github.com/bhagatpp/tuist/releases/download/$TAG_NAME/tuist.zip -o tuist.zip
unzip tuist.zip

# Remove quarantine (required for unsigned binaries)
xattr -d com.apple.quarantine tuist
xattr -d com.apple.quarantine ProjectDescription.framework

sudo mv tuist /usr/local/bin/
\`\`\`"

gh release create "$TAG_NAME" \
    --title "$VERSION" \
    --notes "$RELEASE_NOTES" \
    "$BUILD_DIRECTORY/tuist.zip" \
    "$BUILD_DIRECTORY/ProjectDescription.xcframework.zip" \
    "$BUILD_DIRECTORY/SHASUMS256.txt" \
    "$BUILD_DIRECTORY/SHASUMS512.txt"

print_header "Release Complete!"
echo ""
print_status "Release URL: https://github.com/bhagatpp/tuist/releases/tag/$TAG_NAME"
echo ""

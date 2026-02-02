# Fork Release Guide

This document explains how to release your fork of Tuist with your custom patches applied on top of upstream releases.

## Quick Start (Recommended: Local Signed Release)

The easiest way to create a release with your patches applied:

```bash
# One command does everything:
# 1. Syncs with upstream Tuist 4.135.0
# 2. Applies your custom commits on top
# 3. Builds, signs, notarizes
# 4. Publishes to GitHub Releases
mise run cli:release-local --version 4.135.0
```

**Prerequisites:**
- GitHub CLI: `brew install gh && gh auth login`
- Developer ID certificate in your Keychain (optional, for signed builds)

## How It Works

Your fork maintains custom patches that are automatically applied on top of any upstream Tuist release:

```
Upstream Tuist 4.135.0
         │
         ▼
    Your patches (cherry-picked)
         │
         ▼
    fork-4.135.0 release
```

### Custom Commits

The following commits are automatically applied (configured in `mise/tasks/cli/release-local.sh`):

| Commit | Description |
|--------|-------------|
| `45dcb08d941334cf8fd08b6ef10bbe221496e831` | fix: test targets are not generated for local SPMs |

To add more patches, edit the `CUSTOM_COMMITS` array in the script.

## Release Methods

### Method 1: Local Release (Recommended)

Build locally with your keychain certificates and publish to GitHub:

```bash
# Full release: sync with upstream, apply patches, build, sign, publish
mise run cli:release-local --version 4.135.0

# Dry run to see what would happen
mise run cli:release-local --version 4.135.0 --dry-run

# Skip sync if you've already prepared the branch
mise run cli:release-local --version 4.135.0 --skip-sync

# Skip build if you already have artifacts
mise run cli:release-local --version 4.135.0 --skip-build
```

The script will:
1. Fetch upstream Tuist and checkout the specified version tag
2. Cherry-pick your custom commits on top
3. Auto-detect your Developer ID certificate from Keychain
4. Prompt for Apple ID and App-Specific Password (for notarization)
5. Build, sign, and create the GitHub release

### Handling Cherry-Pick Conflicts

If a cherry-pick fails due to conflicts:

```bash
# 1. Resolve conflicts in your editor
# 2. Stage resolved files
git add <resolved-files>

# 3. Continue the cherry-pick
git cherry-pick --continue

# 4. Re-run release with --skip-sync
mise run cli:release-local --version 4.135.0 --skip-sync
```

### Adding New Custom Commits

To add a new patch to your fork:

1. Make your changes and commit them to your fork
2. Get the commit hash: `git log -1 --format=%H`
3. Edit `mise/tasks/cli/release-local.sh` and add to the `CUSTOM_COMMITS` array:

```bash
CUSTOM_COMMITS=(
    "45dcb08d941334cf8fd08b6ef10bbe221496e831"  # fix: test targets for local SPMs
    "your-new-commit-hash"                       # your new fix
)
```

Commits are applied in order, so add dependencies first.

### Method 2: CI Release (via Git Tag)

Push a tag with the `fork-` prefix to trigger GitHub Actions:

```bash
git tag fork-4.135.0
git push origin --tags
```

> **Note**: CI builds are unsigned unless you configure GitHub Secrets. CI does NOT auto-sync with upstream - you must prepare the branch manually first.

### Method 3: CI Manual Trigger

1. Go to **Actions** → **Fork Release**
2. Click **Run workflow**
3. Enter the version (e.g., `4.135.0`)
4. Click **Run workflow**

### Method 4: Build Only (No Release)

Build locally without publishing:

```bash
# Install dependencies
tuist install

# Run the build script
mise run cli:bundle-fork

# Artifacts will be in ./build/
ls build/
# tuist.zip
# ProjectDescription.xcframework.zip
# SHASUMS256.txt
# SHASUMS512.txt
```

## Signed vs Unsigned Builds

### Unsigned Builds (Default)

Without Apple Developer credentials, binaries are unsigned. Users must run:

```bash
xattr -d com.apple.quarantine tuist
xattr -d com.apple.quarantine ProjectDescription.framework
```

### Signed Builds (Optional)

To enable code signing and notarization:

1. **Get an Apple Developer Account** ($99/year at developer.apple.com)

2. **Create a Developer ID Certificate**:
   - Go to developer.apple.com → Certificates, Identifiers & Profiles
   - Create a "Developer ID Application" certificate
   - Download and install in Keychain Access
   - Export as .p12 file

3. **Create an App-Specific Password**:
   - Go to appleid.apple.com → Security → App-Specific Passwords
   - Generate a password for "Tuist Notarization"

4. **Configure GitHub Secrets** in your fork's settings:

   | Secret Name | Description |
   |-------------|-------------|
   | `APPLE_CERTIFICATE_BASE64` | Base64-encoded .p12 file: `base64 -i certificate.p12 \| pbcopy` |
   | `APPLE_CERTIFICATE_PASSWORD` | Password used when exporting the .p12 |
   | `APPLE_ID` | Your Apple ID email |
   | `APPLE_ID_PASSWORD` | App-Specific Password (NOT your Apple ID password) |
   | `APPLE_TEAM_ID` | 10-character Team ID from developer.apple.com |
   | `APPLE_DEVELOPER_NAME` | Name on certificate (e.g., "John Doe" or "My Company") |

Once configured, the workflow automatically detects the secrets and produces signed builds.

## Syncing with Upstream

### Automatic (via release-local)

The `release-local` script handles syncing automatically:

```bash
# This automatically:
# 1. Fetches upstream
# 2. Checks out the specified version tag
# 3. Cherry-picks your custom commits
mise run cli:release-local --version 4.135.0
```

### Manual (for development)

If you need to manually sync for development:

```bash
# Add upstream remote (one time)
git remote add upstream https://github.com/tuist/tuist.git

# Fetch and checkout a specific version
git fetch upstream --tags
git checkout -b my-feature upstream/4.135.0

# Apply your patches
git cherry-pick 45dcb08d941334cf8fd08b6ef10bbe221496e831
```

## Internal Distribution via mise

### Setup (One-time per machine)

Install the custom mise plugin:

```bash
# Install from your fork
mise plugin install tuist-fork https://github.com/bhagatpp/tuist.git --path mise-plugin
```

### Usage

```bash
# List available versions
mise list-all tuist-fork

# Install a specific version
mise install tuist-fork@4.135.0

# Use in current project
mise use tuist-fork@4.135.0

# Or set globally
mise use -g tuist-fork@4.135.0
```

### Project Configuration

Add to your project's `.mise.toml`:

```toml
[tools]
tuist-fork = "4.135.0"
```

Team members just run `mise install` and they get your forked version automatically.

## Version Naming

Use the `fork-` prefix to distinguish from upstream:

- `fork-4.135.0` - Based on Tuist 4.135.0
- `fork-4.135.0-custom.1` - Custom patch version

## Installation (for Users)

### Unsigned Binary

```bash
curl -L https://github.com/bhagatpp/tuist/releases/download/fork-X.Y.Z/tuist.zip -o tuist.zip
unzip tuist.zip

# Required for unsigned binaries
xattr -d com.apple.quarantine tuist
xattr -d com.apple.quarantine ProjectDescription.framework

sudo mv tuist /usr/local/bin/
sudo mv ProjectDescription.framework /usr/local/lib/
```

### Signed Binary

```bash
curl -L https://github.com/bhagatpp/tuist/releases/download/fork-X.Y.Z/tuist.zip -o tuist.zip
unzip tuist.zip
sudo mv tuist /usr/local/bin/
sudo mv ProjectDescription.framework /usr/local/lib/
```

## Troubleshooting

### Build fails with "tuist: command not found"

Install Tuist first using mise:
```bash
mise install tuist
```

### Xcode version mismatch

The workflow uses the Xcode version from `.xcode-version-releases`. Update this file if needed.

### Notarization fails

- Verify your App-Specific Password is correct
- Check that your Developer ID certificate is valid
- Ensure your Apple ID has accepted the latest agreements

## Files Modified

| File | Purpose |
|------|---------|
| `mise/tasks/cli/bundle-fork.sh` | Build script for fork releases |
| `.github/workflows/fork-release.yml` | GitHub Actions workflow |
| `FORK-RELEASE.md` | This documentation |

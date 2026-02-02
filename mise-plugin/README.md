# mise-tuist-fork

A mise plugin for installing the Tuist fork from [bhagatpp/tuist](https://github.com/bhagatpp/tuist).

## Installation

### Option 1: Install from GitHub (Recommended)

```bash
mise plugin install tuist-fork https://github.com/bhagatpp/tuist.git --path mise-plugin
```

### Option 2: Install locally

```bash
mise plugin install tuist-fork /path/to/tuist/mise-plugin
```

## Usage

```bash
# List available versions
mise list-all tuist-fork

# Install a specific version
mise install tuist-fork@4.135.0

# Use in current shell
mise use tuist-fork@4.135.0

# Set as global default
mise use -g tuist-fork@4.135.0
```

## Project Configuration

Add to your project's `.mise.toml`:

```toml
[tools]
tuist-fork = "4.135.0"
```

Or `.tool-versions`:

```
tuist-fork 4.135.0
```

## Notes

- Versions correspond to upstream Tuist versions (e.g., `4.135.0` = fork-4.135.0)
- The plugin automatically removes macOS quarantine attributes
- Includes custom patches for test target generation in local SPMs

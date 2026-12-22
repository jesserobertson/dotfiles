# CI/CD Testing Configuration

This document explains how the dotfiles handle CI/CD environments where certain dependencies (like 1Password) are not available.

## Problem

Some dotfile templates use 1Password to securely inject secrets:
- `.aws/config` - Uses `onepasswordDocument` for AWS credentials
- `.gitconfig` - Uses `onepasswordDocument` for git configuration

These templates require the 1Password CLI (`op`) to be available, but in CI environments (GitHub Actions, GitLab CI, etc.), we don't have access to 1Password vaults.

## Solution

The dotfiles automatically detect CI environments and gracefully skip 1Password-dependent features:

### 1. CI Detection (`scripts/install-prereqs.sh`)

`run_before_00-install-prereqs.sh.tmpl` calls `scripts/install-prereqs.sh`, which detects CI environments using standard environment variables:
- `CI` - Generic CI indicator
- `GITHUB_ACTIONS` - GitHub Actions
- `GITLAB_CI` - GitLab CI

When CI is detected, 1Password CLI installation is skipped entirely. (On Linux it's skipped anyway, since there is no Homebrew cask for it.)

### 2. Conditional File Ignore (`.chezmoiignore.tmpl`)

A templated ignore file conditionally excludes 1Password-dependent files when CI is detected
*or* when the `op` CLI isn't installed (`.has1password`, set in `.chezmoi.toml.tmpl`):

```bash
{{- if or (not .has1password) (env "CI") (env "GITHUB_ACTIONS") (env "GITLAB_CI") }}
.aws/config
.gitconfig
{{ end -}}
```

**Result:**
- **Local development**: All files are applied, 1Password CLI is used for secrets
- **CI environment, or no `op` installed**: 1Password-dependent files are skipped, no secrets required

Note the CI variables are checked even if `op` is present, so a CI image that happens to ship `op`
still skips them.

## Testing

You can test CI behavior locally:

```bash
# Test that files are ignored in CI
env CI=true chezmoi apply --dry-run

# Test that chezmoi ignore works
env CI=true chezmoi execute-template < .chezmoiignore.tmpl
```

## Adding New 1Password Templates

When adding new templates that use 1Password (`onepasswordDocument`, `onepasswordRead`, etc.):

1. Add the file path to the 1Password conditional block in `.chezmoiignore.tmpl`
2. Ensure the template has a sensible fallback or default value if possible
3. Document the 1Password dependency in this file

Example:
```tmpl
{{- if or (not .has1password) (env "CI") (env "GITHUB_ACTIONS") (env "GITLAB_CI") }}
.aws/config
.gitconfig
.ssh/config  # <-- Add new 1Password-dependent file here
{{ end -}}
```

## CI/CD Workflows

### GitHub Actions

The `.github/workflows/test-dotfiles.yml` workflow automatically sets `GITHUB_ACTIONS=true`, so no additional configuration is needed.

It currently runs on Ubuntu and Windows. macOS jobs were removed in December 2026 (no Macs in use);
macOS support is untested. Re-add the jobs from git history if that changes.

### Local Testing Without 1Password

To simulate CI behavior locally without 1Password:

```bash
# Set CI env var
export CI=true

# Run chezmoi as normal
chezmoi apply

# Unset when done
unset CI
```

## Limitations

Files skipped in CI:
- `.aws/config` - AWS credentials won't be configured
- `.gitconfig` - Git user configuration won't be set

This is acceptable for CI as these are environment-specific settings that aren't needed for build/test operations.

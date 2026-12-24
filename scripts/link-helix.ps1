# Helix on Windows reads %APPDATA%\helix and ignores XDG_CONFIG_HOME, so point
# that folder at the chezmoi-managed ~/.config/helix.
# A junction, not a symlink: symlinks need admin rights or Developer Mode.
$ErrorActionPreference = "Stop"

if (-not $IsWindows) {
    Write-Host "Not Windows, skipping."
    exit 0
}

$target = Join-Path $HOME ".config" "helix"
$link = Join-Path $env:APPDATA "helix"

if (-not (Test-Path $target)) {
    throw "$target does not exist; apply the dotfiles first"
}

$item = Get-Item $link -Force -ErrorAction SilentlyContinue
if ($item) {
    if ($item.LinkType) {
        if ("$($item.Target)" -eq $target) {
            Write-Host "Helix config already linked"
            exit 0
        }
        # Removes the link only, never what it points at.
        $item.Delete()
    }
    else {
        # A real folder: keep it, since it may hold settings that are nowhere else.
        $backup = "$link.bak-$(Get-Date -Format yyyyMMdd-HHmmss)"
        Move-Item $link $backup
        Write-Host "Moved the existing folder to $backup"
    }
}

New-Item -ItemType Junction -Path $link -Target $target | Out-Null
Write-Host "Linked $link -> $target"

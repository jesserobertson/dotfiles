$ErrorActionPreference = "Stop"

Write-Host "Installing Helix node-based language servers..."

if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
    throw "npm not found. Install nodejs-lts first."
}

# typescript stays on 6: typescript-language-server needs tsserver, gone in 7.
npm install --global `
    bash-language-server `
    fish-lsp `
    typescript@6 `
    typescript-language-server `
    vscode-langservers-extracted

Write-Host "Verifying..."

Get-Command bash-language-server -ErrorAction Stop | Out-Null
Get-Command typescript-language-server -ErrorAction Stop | Out-Null
Get-Command vscode-json-language-server -ErrorAction Stop | Out-Null

# fish-lsp binary name depends on package version
if (-not (Get-Command fish-lsp -ErrorAction SilentlyContinue)) {
    Write-Warning "fish-lsp not currently on PATH"
}

Write-Host "Node language servers installed"

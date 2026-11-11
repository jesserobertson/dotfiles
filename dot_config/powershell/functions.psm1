
function Set-EnvDefault
{
    <#
    .SYNOPSIS
        Sets an environment variable to a default path if not already defined.
    .PARAMETER Name
        The environment variable name (e.g. 'XDG_DATA_HOME').
    .PARAMETER Default
        Path segments to join as the default value (e.g. @($HOME, '.local', 'share')).
    .EXAMPLE
        $DataHome = Set-EnvDefault XDG_DATA_HOME @($HOME, '.local', 'share')
    #>
    param([string]$Name, [string[]]$Default)
    if (-not (Get-Item "env:$Name" -ErrorAction SilentlyContinue))
    {
        Set-Item "env:$Name" ([IO.Path]::Combine($Default))
    }
    (Get-Item "env:$Name").Value
}

function Add-EnvPath
{
    <#
    .SYNOPSIS
        Prepends a directory to PATH if not already present.
    .PARAMETER Path
        The directory to add to the front of PATH.
    .EXAMPLE
        Add-EnvPath "$HOME\.local\bin"
    #>
    param([string]$Path)
    $current = $env:PATH -split ';'
    if (-not ($current | Where-Object { $_ -ieq $Path }))
    {
        $env:PATH = "$Path;" + $env:PATH
    }
}

function Test-Administrator
{
    <#
    .SYNOPSIS
        Returns true if the current session is running as Administrator.
    .EXAMPLE
        if (Test-Administrator) { Write-Host "Elevated" }
    #>
    $CurrentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $AdministratorRole = [Security.Principal.WindowsBuiltInRole] "Administrator"
    ([Security.Principal.WindowsPrincipal]$CurrentUser).IsInRole($AdministratorRole)
}

function Get-MessageOfTheDay
{
    <#
    .SYNOPSIS
        Displays system info plus once-per-day update summaries (scoop/winget/chezmoi).
        On a cache hit the full output is immediate. On a cache miss the header prints
        instantly and the slow checks run in a background job; the results are flushed
        above the next prompt via Set-ShellIntegration. Use -Force to refresh mid-day.
    .PARAMETER Force
        Bypass the cache, run synchronously, and show output immediately.
    .EXAMPLE
        Get-MessageOfTheDay
        Get-MessageOfTheDay -Force
    #>
    param([switch]$Force)

    $stateHome = if ($env:XDG_STATE_HOME) { $env:XDG_STATE_HOME } else { [IO.Path]::Combine($HOME, '.local', 'state') }
    $stateDir  = [IO.Path]::Combine($stateHome, 'powershell')
    $today     = Get-Date -Format 'yyyy-MM-dd'
    $cacheFile = [IO.Path]::Combine($stateDir, "motd_$today.txt")
    $dash = '.' * $Host.UI.RawUI.WindowSize.Width

    if (-not $Force -and (Test-Path $cacheFile))
    {
        if (Get-Command fastfetch -ErrorAction SilentlyContinue) { fastfetch } else { Write-Host "$dash`n- Hostname: $env:COMPUTERNAME`n- User: $env:USERDOMAIN\$env:USERNAME`n- Date: $(Get-Date)`n" -NoNewline }
        Write-Host (Get-Content $cacheFile -Raw) -NoNewline
        return
    }

    # Cache miss: print header immediately, run slow checks in background
    if (Get-Command fastfetch -ErrorAction SilentlyContinue) { fastfetch } else { Write-Host "$dash`n- Hostname: $env:COMPUTERNAME`n- User: $env:USERDOMAIN\$env:USERNAME`n- Date: $(Get-Date)`n" -NoNewline }

    if ($global:motdJob)
    {
        $global:motdJob | Stop-Job -ErrorAction SilentlyContinue
        $global:motdJob | Remove-Job -Force -ErrorAction SilentlyContinue
        $global:motdJob = $null
    }

    $motdScript    = [IO.Path]::Combine($PSScriptRoot, 'motd-update.ps1')
    $global:motdJob = Start-ThreadJob -FilePath $motdScript -ArgumentList $dash, $cacheFile, $stateDir

    if ($Force)
    {
        # Force: block until done and display immediately
        $completedJob = $global:motdJob | Wait-Job
        if ($completedJob.State -eq 'Failed')
        {
            Write-Warning "MOTD update failed: $($completedJob.ChildJobs[0].JobStateInfo.Reason.Message)"
        }
        $body = $completedJob | Receive-Job
        $global:motdJob | Remove-Job -Force -ErrorAction SilentlyContinue
        $global:motdJob = $null
        if ($body) { Write-Host $body -NoNewline }
    }
    # else: Set-ShellIntegration's Prompt hook flushes the job above the next prompt
}

# Feed a directory to zoxide's database without making `cd` wait for it. A synchronous
# `zoxide add` cost ~470ms per cd on Windows: the scoop shim launches the real exe (two
# process spawns) and we blocked on both. Launch the real exe directly and don't wait.
function Add-ZoxideEntry
{
    param([string]$Path)
    if (-not $script:ZoxideExe)
    {
        $cmd = Get-Command zoxide -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $cmd) { return }
        $exe = $cmd.Source
        $shim = [IO.Path]::ChangeExtension($exe, '.shim')
        if (Test-Path $shim)
        {
            $target = (Select-String -Path $shim -Pattern '^\s*path\s*=\s*"?([^"]+?)"?\s*$').Matches.Groups[1].Value
            if ($target -and (Test-Path $target)) { $exe = $target }
        }
        $script:ZoxideExe = $exe
    }
    try
    {
        $psi = [System.Diagnostics.ProcessStartInfo]::new($script:ZoxideExe)
        foreach ($a in 'add', '--', $Path) { $psi.ArgumentList.Add($a) }
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        [System.Diagnostics.Process]::Start($psi).Dispose()
    } catch
    {
        & zoxide add -- $Path   # fall back to the synchronous call
    }
}

function Set-LocationButBetter
{
    <#
    .SYNOPSIS
        Enhanced cd that uses Push-Location, handles dotdot depth (e.g. '....'), navigates to file's parent, and integrates with zoxide.
    .PARAMETER Path
        Destination path, a dotdot string (e.g. '....'), or '-' to go back.
    .EXAMPLE
        cd ~/Projects
        cd ....          # go up 3 levels
        cd -             # go back
    #>
    param (
        [Parameter(
            ValueFromPipeline,
            ValueFromPipelineByPropertyName
        )]
        $Path
    )

    process
    {
        if ($MyInvocation.BoundParameters.Count -eq 0)
        {
            $Path = $HOME
        }
        # N dots = N-1 levels up: '..' = 1, '...' = 2, '....' = 3, etc.
        if ($Path -match '^\.{2,}$')
        {
            $depth = $Path.Length
            $path = Get-Location
            for ($i = 1; $i -lt $depth; $i++)
            {
                $path = (Split-Path $path -Parent)
            }
            Push-Location $path
        } elseif ($Path -eq '-')
        {
            Pop-Location
        } else
        {
            $resolvedPath = Resolve-Path $Path -ErrorAction SilentlyContinue
            if ($null -eq $resolvedPath)
            {
                # $local: keeps Write-Error non-terminating even when Pester sets $ErrorActionPreference='Stop'
                $local:ErrorActionPreference = 'Continue'
                Write-Error "Cannot find path '$Path' because it does not exist."
                return
            }
            if ([System.IO.File]::Exists($resolvedPath.Path))
            {
                Push-Location (Split-Path $resolvedPath.Path -Parent)
            } else
            {
                Push-Location $resolvedPath.Path
            }
        }
        # Feed the new location to zoxide's database
        if ($global:__zoxide_initialized)
        {
            $cwd = (Get-Location).ProviderPath
            if ($null -ne $cwd)
            {
                Add-ZoxideEntry $cwd
            }
        }
    }
}

Set-Alias -Name cd -Value Set-LocationButBetter -Option AllScope -Scope Global -Force
Set-Alias -Name .. -Value Set-LocationButBetter
Set-Alias -Name ... -Value Set-LocationButBetter

# Zoxide integration — check once per session, integrate with Push-Location stack
if (-not $global:__zoxide_initialized -and (Get-Command zoxide -ErrorAction SilentlyContinue))
{
    $global:__zoxide_initialized = $true
    $zoxideCmd = Get-Command 'zoxide' -ErrorAction SilentlyContinue
    $zoxideMtime = (Get-Item $zoxideCmd.Source).LastWriteTimeUtc.Ticks
    $zoxideCacheHome = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { [IO.Path]::Combine($HOME, '.cache') }
    $zoxideCache = [IO.Path]::Combine($zoxideCacheHome, 'powershell', "zoxide_init_$zoxideMtime.ps1")
    if (-not (Test-Path $zoxideCache))
    {
        $cacheDir = Split-Path $zoxideCache
        if (-not (Test-Path $cacheDir)) { [void](New-Item -ItemType Directory -Path $cacheDir -Force) }
        Get-ChildItem $cacheDir -Filter 'zoxide_init_*.ps1' | Remove-Item -Force
        zoxide init powershell --no-cmd --hook none | Set-Content -Path $zoxideCache
    }
    . $zoxideCache
    # Override __zoxide_cd to use Push-Location and feed zoxide's database
    function global:__zoxide_cd($dir, $literal)
    {
        if ($dir -eq '-')
        {
            Pop-Location
        } elseif ($literal)
        {
            Push-Location -LiteralPath $dir -ErrorAction Stop
        } else
        {
            Push-Location -Path $dir -ErrorAction Stop
        }
        $cwd = (Get-Location).ProviderPath
        if ($null -ne $cwd)
        {
            Add-ZoxideEntry $cwd
        }
    }
    Set-Alias -Name z -Value __zoxide_z -Option AllScope -Scope Global -Force
    Set-Alias -Name zi -Value __zoxide_zi -Option AllScope -Scope Global -Force
}

function Switch-Prompt
{
    <#
    .SYNOPSIS
        Cycles through or sets the active prompt theme.
    .PARAMETER Prompt
        Name of the prompt to switch to. Omit to cycle to the next one.
    .PARAMETER NoShellIntegration
        Skip re-applying terminal shell integration after switching.
    .EXAMPLE
        Switch-Prompt
        Switch-Prompt Starship
    #>
    param(
        [Parameter(Position = 0)]
        [ValidateSet('Simple', 'Starship', 'StarshipShort', 'Original', 'OldPrompt')]
        [string]$Prompt,
        [switch]
        $NoShellIntegration
    )
    $current = $global:Prompts.Current
    if ([string]::IsNullOrEmpty($Prompt))
    {
        [array]$keys = $global:Prompts.Keys | Where-Object { $_ -ne 'Current' }
        try
        {
            $currentIndex = $keys.IndexOf($current)
        } catch
        {
            Write-Debug "Current prompt '$($current)' not found in keys. Defaulting to 'Simple'."
            $currentIndex = 0
        }
        Write-Debug "Current Prompt: $($current) at index $currentIndex"
        $next = $currentIndex + 1
        if ($next -ge $keys.Count)
        {
            Write-Debug "Wrapping around to the first prompt"
            $next = 0
        }
        $Prompt = $keys[$next]
    }
    $global:Prompts.Current = $Prompt
    $function:prompt = $global:Prompts.$Prompt
    if (-not $NoShellIntegration)
    {
        Set-ShellIntegration -TerminalProgram $global:term_app -NoOriginalReset
    }
}

# Reference:
# https://devblogs.microsoft.com/commandline/shell-integration-in-the-windows-terminal/
# Forked from https://gist.github.com/mdgrs-mei/1599cb07ef5bc67125ebffba9c8f1e37
function Set-ShellIntegration
{
    param
    (
        [ValidateSet('', 'WindowsTerminal', 'ITerm2', 'WezTerm', 'vscode')]
        [String]$TerminalProgram = $global:term_app,
        [switch]$NoOriginalReset
    )

    # Restore hooked functions in case this script is executed accidentally twice
    if ($global:shellIntegrationGlobals -and -not $NoOriginalReset)
    {
        $function:global:PSConsoleHostReadLine = $global:shellIntegrationGlobals.originalPSConsoleHostReadLine
        $function:global:Prompt = $global:shellIntegrationGlobals.originalPrompt
    }

    $global:shellIntegrationGlobals = @{
        terminalProgram = $TerminalProgram
        originalPSConsoleHostReadLine = $function:global:PSConsoleHostReadLine
        originalPrompt = $function:global:Prompt
        lastCommand = $null

        getExitCode = {
            param ($lastCommandStatus)
            if ($lastCommandStatus -eq $true)
            {
                return 0
            }

            if ($Error[0])
            {
                $lastHistory = Get-History -Count 1
                $isPowerShellError = $Error[0].InvocationInfo.HistoryId -eq $lastHistory.Id
            }

            if ($isPowerShellError)
            {
                return 1
            } else
            {
                return $LastExitCode
            }
        }
    }

    $function:global:PSConsoleHostReadLine = {
        $commandExecuted = "$([char]27)]133;C$([char]7)"
        $command = $global:shellIntegrationGlobals.originalPSConsoleHostReadLine.Invoke()

        $commandExecuted | Write-Host -NoNewline
        $command

        $global:shellIntegrationGlobals.lastCommand = $command
    }

    $function:global:Prompt = {
        $lastCommandStatus = $?

        # Flush async MOTD output above the prompt once the background job finishes
        if ($global:motdJob -and $global:motdJob.State -in 'Completed', 'Failed')
        {
            $body = Receive-Job $global:motdJob -ErrorAction SilentlyContinue
            if ($body) { Write-Host $body }
            Remove-Job $global:motdJob -Force -ErrorAction SilentlyContinue
            $global:motdJob = $null
        }

        if ($global:shellIntegrationGlobals.lastCommand)
        {
            $exitCode = $global:shellIntegrationGlobals.getExitCode.Invoke($lastCommandStatus)
            $commandFinished = "$([char]27)]133;D;$exitCode$([char]7)"
        } else
        {
            $commandFinished = "$([char]27)]133;D$([char]7)"
        }

        $currentLocation = $ExecutionContext.SessionState.Path.CurrentLocation
        switch ($global:shellIntegrationGlobals.terminalProgram)
        {
            'WindowsTerminal'
            {
                $setWorkingDirectory = "$([char]27)]9;9;`"$currentLocation`"$([char]7)"
            }
            'ITerm2'
            {
                $setWorkingDirectory = "$([char]27)]1337;CurrentDir=$currentLocation$([char]7)"
            }
            'WezTerm'
            {
                $provider_path = $currentLocation.ProviderPath -replace "\\", "/"
                $setWorkingDirectory = "$([char]27)]7;file://${env:COMPUTERNAME}/${provider_path}$([char]27)\"
            }
        }

        $promptStarted = "$([char]27)]133;A$([char]7)"
        $commandStarted = "$([char]27)]133;B$([char]7)"
        $prompt = $global:shellIntegrationGlobals.originalPrompt.Invoke()

        $commandFinished + $promptStarted + $setWorkingDirectory + $prompt + $commandStarted
    }
}

function Measure-StartupTime
{
    <#
    .SYNOPSIS
        Times each step of the interactive profile to identify slow components.
        Note: module timings reflect re-import cost; open a fresh terminal for cold-load numbers.
    .EXAMPLE
        Measure-StartupTime
    #>
    $psdir = Split-Path $PROFILE.CurrentUserCurrentHost

    function tw($label, $block)
    {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        & $block
        $sw.Stop()
        [pscustomobject]@{ Step = $label; Ms = $sw.ElapsedMilliseconds }
    }

    $results = @(
        (tw 'Import functions.psm1'  { Import-Module "$psdir/functions.psm1" -Force -ErrorAction SilentlyContinue })
        (tw 'Import gittools.psm1'   { Import-Module "$psdir/gittools.psm1"  -Force -ErrorAction SilentlyContinue })
        (tw 'Import PSReadLine'      { Import-Module PSReadLine -ErrorAction SilentlyContinue })
        (tw 'chezmoi completion'     { if (gcm chezmoi -ea 0) { chezmoi completion powershell | Out-Null } })
        (tw 'gh completion'          { if (gcm gh -ea 0)      { gh completion -s powershell   | Out-Null } })
        (tw 'starship init'          { if (gcm starship -ea 0) { & starship init powershell   | Out-Null } })
        (tw 'scoop status'           { if (gcm scoop -ea 0)   { scoop status 2>$null          | Out-Null } })
        (tw 'winget upgrade'         { if (gcm winget -ea 0)  { winget upgrade 2>$null        | Out-Null } })
        (tw 'chezmoi status'         { if (gcm chezmoi -ea 0) { chezmoi status                | Out-Null } })
    )

    $results | Sort-Object Ms -Descending | Format-Table -AutoSize
    "Total: $(($results | Measure-Object Ms -Sum).Sum) ms"
}

# Claude Code project rename helpers (private to the module)
function Get-EncodedPath([string]$Path) {
    [regex]::Replace($Path, '[^A-Za-z0-9]', '-')
}

# Regex matching the old root in any spelling Claude writes (C:\x, C:\\x as JSON
# escapes, C:/x, /c/x), capturing everything before the leaf as group 1.
function New-RootPattern([string]$Path) {
    $drive = $Path.Substring(0, 1)
    $parts = $Path.Substring(3).Split('\', [StringSplitOptions]::RemoveEmptyEntries)
    $leaf = $parts[-1]
    $parents = if ($parts.Count -gt 1) { $parts[0..($parts.Count - 2)] } else { @() }
    $sep = '(?:\\{1,2}|/)'
    $prefix = "(?:$drive`:|/$drive)$sep"
    foreach ($segment in $parents) { $prefix += [regex]::Escape($segment) + $sep }
    "(?i)($prefix)$([regex]::Escape($leaf))(?![A-Za-z0-9_-])"
}

# Rewrite a text file in place (streaming), preserving its mtime. Only lines containing
# $Needle are passed to the $Rewrite callback, which maps a line to its replacement.
function Update-TextFile([string]$File, [scriptblock]$Rewrite, [string]$Needle, [switch]$Backup) {
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $info = Get-Item -LiteralPath $File
    $temp = "$File.rename-tmp"
    $changed = 0
    $reader = [System.IO.StreamReader]::new($File, $utf8)
    $writer = [System.IO.StreamWriter]::new($temp, $false, $utf8)
    try {
        while ($null -ne ($line = $reader.ReadLine())) {
            if ($line.IndexOf($Needle, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $new = & $Rewrite $line
                if ($new -ne $line) { $changed++; $line = $new }
            }
            $writer.Write($line); $writer.Write("`n")
        }
    } finally { $reader.Dispose(); $writer.Dispose() }
    if ($changed -eq 0) { Remove-Item -LiteralPath $temp; return 0 }
    if ($Backup) { Copy-Item -LiteralPath $File -Destination "$File.pre-rename.bak" -Force }
    $times = $info.LastWriteTimeUtc
    Move-Item -LiteralPath $temp -Destination $File -Force
    (Get-Item -LiteralPath $File).LastWriteTimeUtc = $times
    return $changed
}

function Rename-ClaudeProject
{
    <#
    .SYNOPSIS
        Rename a project directory (and every Claude Code worktree under it) without
        losing its Claude Code conversations.

    .DESCRIPTION
        PowerShell take on https://github.com/captivus/claude-mv that also covers
        nested directories such as .claude\worktrees\<slug>.

        Claude Code keeps history per working directory in
        ~\.claude\projects\<encoded-path>, where the encoded path is the directory
        path with every non-alphanumeric character replaced by '-'. Renaming a
        directory on disk therefore orphans its conversations. This command:

          1. Finds every ~\.claude\projects folder for the old root, its worktrees
             and any other nested directory, confirming each one by the "cwd" recorded
             in its sessions (so a sibling such as C:\Developer\goethite-old is left
             alone).
          2. Renames the directory on disk and runs `git worktree repair` so linked
             worktrees still find the main repository.
          3. Renames each project folder and rewrites the "cwd" of every session line,
             preserving file timestamps so the session list keeps its order.
          4. Rewrites the old path in ~\.claude.json, ~\.claude\history.jsonl and
             ~\.claude\settings.json (backups are kept next to each).

        Nothing is touched until preflight passes. Always run with -DryRun first.

        WARNING: this moves directories and edits ~\.claude.json. Close every Claude
        Code session, and every terminal or editor open under OldPath, before running
        it for real; running sessions hold the directory open and rewrite the config.
        If the directory rename is blocked by a lock, nothing else has been changed.

    .PARAMETER OldPath
        Existing project directory to rename (the repository root). Required, with
        no default, because the command is destructive.

    .PARAMETER NewName
        New name for the directory: a bare folder name with no path separators. The
        directory stays in the same parent. Required.

    .PARAMETER DryRun
        Print the directory rename, the conversation folders to move and the
        worktrees to repair, then stop without changing anything.

    .PARAMETER Yes
        Continue without the prompt that appears when claude processes are running.
        Use only when you know those processes are unrelated to OldPath.

    .EXAMPLE
        Rename-ClaudeProject C:\Developer\goethite nimbus -DryRun

        Show what renaming goethite to nimbus would do, without changing anything.

    .EXAMPLE
        Rename-ClaudeProject C:\Developer\goethite nimbus

        Rename the directory and carry its conversations across. Afterwards, start
        Claude Code in C:\Developer\nimbus and check that /resume lists the history.

    .NOTES
        Not handled: directories inside the repository (crates, python packages),
        worktree folders whose own name contains the old name, old paths inside message
        text (resuming only needs "cwd"), and build caches such as target\ and Python
        virtualenvs, which hold absolute paths and rebuild on demand.
        Backups of ~\.claude.json, history.jsonl and settings.json are saved beside
        each as *.pre-rename.bak.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string]$OldPath,

        [Parameter(Mandatory, Position = 1)]
        [ValidatePattern('^[^\\/:]+$')]
        [string]$NewName,


        [switch]$DryRun,
        [switch]$Yes
    )

    $ErrorActionPreference = 'Stop'
    $utf8 = [System.Text.UTF8Encoding]::new($false)

    # ---- Preflight ----------------------------------------------------------------

    $oldRoot = (Resolve-Path -LiteralPath $OldPath).Path.TrimEnd('\')
    $parent = Split-Path $oldRoot -Parent
    $newRoot = Join-Path $parent $NewName
    $leaf = Split-Path $oldRoot -Leaf
    if (Test-Path -LiteralPath $newRoot) { throw "Target already exists: $newRoot" }

    $claudeDir = Join-Path $HOME '.claude'
    $projects = Join-Path $claudeDir 'projects'
    $oldPrefix = Get-EncodedPath $oldRoot
    $newPrefix = Get-EncodedPath $newRoot
    $pattern = New-RootPattern $oldRoot
    $swap = [System.Text.RegularExpressions.MatchEvaluator] { param($m) $m.Groups[1].Value + $NewName }

    # Project folders for the root and everything nested under it, confirmed by cwd.
    $plan = @()
    foreach ($dir in Get-ChildItem -LiteralPath $projects -Directory) {
        if ($dir.Name -ne $oldPrefix -and -not $dir.Name.StartsWith("$oldPrefix-")) { continue }
        $cwd = $null
        foreach ($session in Get-ChildItem -LiteralPath $dir.FullName -Filter *.jsonl -File | Select-Object -First 5) {
            foreach ($line in Get-Content -LiteralPath $session.FullName -TotalCount 60) {
                if ($line -match '"cwd":"((?:[^"\\]|\\.)*)"') { $cwd = ('"' + $Matches[1] + '"') | ConvertFrom-Json; break }
            }
            if ($cwd) { break }
        }
        if ($cwd) {
            $normal = $cwd -replace '^/([a-z])/', '${1}:\' -replace '/', '\'
            $inside = $normal.TrimEnd('\') -ieq $oldRoot -or $normal.StartsWith("$oldRoot\", [StringComparison]::OrdinalIgnoreCase)
            if (-not $inside) { Write-Host "skip  $($dir.Name) (cwd $cwd is outside $oldRoot)" -ForegroundColor Yellow; continue }
        } else {
            Write-Host "note  $($dir.Name) has no session cwd to verify; including it by name" -ForegroundColor Yellow
        }
        $newProject = $newPrefix + $dir.Name.Substring($oldPrefix.Length)
        if ($newProject.Length -gt 200) { Write-Warning "$newProject exceeds 200 chars; Claude hashes long names, so this folder may not be found." }
        if (Test-Path -LiteralPath (Join-Path $projects $newProject)) { throw "Project folder already exists: $newProject" }
        $plan += [pscustomobject]@{ Old = $dir.Name; New = $newProject; Path = $dir.FullName }
    }

    $worktrees = @(Get-ChildItem -LiteralPath (Join-Path $oldRoot '.claude\worktrees') -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName '.git') })

    Write-Host "`nRename   $oldRoot  ->  $newRoot"
    Write-Host "Projects $($plan.Count) conversation folder(s) to move"
    $plan | ForEach-Object { Write-Host "         $($_.Old) -> $($_.New)" }
    Write-Host "Worktrees $($worktrees.Count) to repair with git"

    if ($DryRun) { Write-Host "`nDry run: nothing changed."; return }

    $running = @(Get-Process -Name claude -ErrorAction SilentlyContinue)
    if ($running -and -not $Yes) {
        Write-Warning "$($running.Count) claude process(es) are running. They hold $oldRoot open and rewrite ~\.claude.json."
        if ((Read-Host 'Close them first. Continue anyway? (y/N)') -notmatch '^[yY]') { return }
    }

    Push-Location $parent
    try {
    # ---- Rename the directory and repair git ---------------------------------------

    try { Move-Item -LiteralPath $oldRoot -Destination $newRoot }
    catch { throw "Could not rename $oldRoot (a terminal, editor, rust-analyzer or cargo may hold it open). Nothing else was changed. $_" }
    Write-Host "renamed directory"

    if ($worktrees) {
        $repaired = @($worktrees | ForEach-Object { Join-Path $newRoot ".claude\worktrees\$($_.Name)" })
        git -C $newRoot worktree repair @repaired
        Write-Host "repaired $($worktrees.Count) worktree(s)"
    }

    # ---- Move conversations --------------------------------------------------------

    foreach ($item in $plan) {
        $target = Join-Path $projects $item.New
        Move-Item -LiteralPath $item.Path -Destination $target
        $rewritten = 0
        foreach ($file in Get-ChildItem -LiteralPath $target -Filter *.jsonl -File -Recurse) {
            $rewritten += Update-TextFile $file.FullName -Needle $leaf -Rewrite {
                param($line)
                [regex]::Replace($line, '("cwd":")((?:[^"\\]|\\.)*)(")', {
                    param($m) $m.Groups[1].Value + [regex]::Replace($m.Groups[2].Value, $pattern, $swap) + $m.Groups[3].Value
                })
            }
        }
        Write-Host "moved $($item.Old) ($rewritten cwd line(s) rewritten)"
    }

    # ---- Global files that name the path -------------------------------------------

    $globalFiles = @(
        @{ File = Join-Path $HOME '.claude.json';            Label = '~\.claude.json' }
        @{ File = Join-Path $claudeDir 'history.jsonl';       Label = 'history.jsonl' }
        @{ File = Join-Path $claudeDir 'settings.json';       Label = 'settings.json' }
    )
    foreach ($entry in $globalFiles) {
        if (-not (Test-Path -LiteralPath $entry.File)) { continue }
        $count = Update-TextFile $entry.File -Needle $leaf -Backup -Rewrite {
            param($line) [regex]::Replace($line, $pattern, $swap)
        }
        Write-Host "patched $($entry.Label) ($count line(s))"
    }

    Write-Host "`nDone. Open Claude Code in $newRoot and run /resume to confirm the history is there."
    Write-Host "Not handled: build caches (target\, Python virtualenvs) hold absolute paths and rebuild on demand;"
    Write-Host "prose in settings.json and memory files that says 'goethite' is left for you to edit."
    } finally {
        try { Pop-Location -ErrorAction Stop } catch { }
    }
}
Export-ModuleMember -Function Add-ZoxideEntry, Add-EnvPath, Set-EnvDefault, Get-MessageOfTheDay, Test-Administrator, Set-LocationButBetter, Switch-Prompt, Set-ShellIntegration, Measure-StartupTime, Rename-ClaudeProject
Export-ModuleMember -Alias cd, .., ...

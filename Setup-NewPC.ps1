<#
.SYNOPSIS
    Bootstraps a fresh Windows install with winget packages.

.DESCRIPTION
    Installs a curated set of applications via winget, grouped into categories.
    Toggle categories on/off using the switches below, or edit the package
    arrays directly to add/remove individual apps.

    Then sets up the workspace: always clones `scripts` and `ai-config`, offers
    the rest of the repos as a checklist, points the PowerShell profile and
    ~/.bashrc at the copies in `scripts` (so a git pull updates every PC), and,
    when Claude Code is installed, adds the hooks from `ai-config`.

    On a dev PC (DevTools and AI hooks on) it also schedules the prompt-queue
    runner from `ai-config`, which works prompts queued with `later` once
    Claude tokens are back. Home, media, and business PCs leave it out - run
    those with -IncludeDevTools:$false, or -IncludeQueueRunner:$false.

    Package IDs were derived from `winget list` on rbrock44's existing machine.
    Trim/expand the lists to taste.

.EXAMPLE
    .\Setup-NewPC.ps1
    Installs Core, Browsers, DevTools, and Utilities (the defaults).

.EXAMPLE
    .\Setup-NewPC.ps1 -IncludeGaming -IncludeCommunication
    Also installs gaming launchers and chat apps.

.EXAMPLE
    .\Setup-NewPC.ps1 -IncludeDevTools:$false
    Home, media, or business PC: no dev tools, so no prompt-queue runner either.

.EXAMPLE
    .\Setup-NewPC.ps1 -WhatIf
    Shows what would be installed without installing anything.

.EXAMPLE
    .\Setup-NewPC.ps1 -CloneRepos All
    Skips the interactive checklist and clones every repo under $GitHubUser
    into $WorkspaceDir. -CloneRepos None skips repo cloning entirely.

.EXAMPLE
    irm https://raw.githubusercontent.com/rbrock44/scripts/master/Setup-NewPC.ps1 | iex
    Downloads and runs the script directly on a brand-new PC that doesn't
    have this repo cloned yet, using every default. Run from an elevated
    PowerShell prompt. `irm | iex` can't take parameters - see below for
    passing switches without cloning first.

.EXAMPLE
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/rbrock44/scripts/master/Setup-NewPC.ps1))) -IncludeGaming -IncludeCommunication
    Same download-and-run, but with parameters. Wrapping the downloaded
    script in a scriptblock and invoking it with & lets you pass any of
    this script's switches without saving it to disk first.

.EXAMPLE
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/rbrock44/scripts/master/Setup-NewPC.ps1))) -CloneRepos All
    Download-and-run that also clones every repo under $GitHubUser into
    $WorkspaceDir, skipping the interactive checklist.

.EXAMPLE
    & ([scriptblock]::Create((irm https://raw.githubusercontent.com/rbrock44/scripts/master/Setup-NewPC.ps1))) -WhatIf
    Download-and-run in preview mode - shows what would be installed/cloned
    without doing it.
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$IncludeCore = $true,
    [switch]$IncludeBrowsers = $true,
    [switch]$IncludeDevTools = $true,
    [switch]$IncludeUtilities = $true,
    [switch]$IncludeCommunication,
    [switch]$IncludeGaming,

    [switch]$IncludeRepoSetup = $true,
    [string]$GitHubUser = 'rbrock44',
    [string]$WorkspaceDir = 'C:\workspace',
    [ValidateSet('Prompt', 'All', 'None')]
    [string]$CloneRepos = 'Prompt',

    [switch]$IncludeShellSetup = $true,
    [switch]$IncludeAiHooks = $true,
    # Dev PCs only: also skipped whenever -IncludeDevTools or -IncludeAiHooks is off.
    [switch]$IncludeQueueRunner = $true
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Package catalog (Name = winget Id)
# ---------------------------------------------------------------------------

$Categories = [ordered]@{
    Core = [ordered]@{
        Enabled  = $IncludeCore
        Packages = [ordered]@{
            '7-Zip'              = '7zip.7zip'
            'PowerShell 7'       = 'Microsoft.PowerShell'
            'Windows Terminal'   = 'Microsoft.WindowsTerminal'
            'PowerToys'          = 'Microsoft.PowerToys'
            'Oh My Posh'         = 'JanDeDobbeleer.OhMyPosh'
            'VLC media player'   = 'VideoLAN.VLC'
            'Obsidian'           = 'Obsidian.Obsidian'
            'Kodi'               = 'XBMCFoundation.Kodi'
        }
    }

    Browsers = [ordered]@{
        Enabled  = $IncludeBrowsers
        Packages = [ordered]@{
            'Mozilla Firefox' = 'Mozilla.Firefox'
        }
    }

    DevTools = [ordered]@{
        Enabled  = $IncludeDevTools
        Packages = [ordered]@{
            'Git'                  = 'Git.Git'
            'GitHub CLI'           = 'GitHub.cli'
            'Visual Studio Code'   = 'Microsoft.VisualStudioCode'
            'Windows Subsystem for Linux' = 'Microsoft.WSL'
            'NVM for Windows'      = 'CoreyButler.NVMforWindows'
            'Python 3.12'          = 'Python.Python.3.12'
            'Docker Desktop'       = 'Docker.DockerDesktop'
            'DBeaver Community'    = 'DBeaver.DBeaver.Community'
        }
    }

    Utilities = [ordered]@{
        Enabled  = $IncludeUtilities
        Packages = [ordered]@{
            'Notepad++'            = 'Notepad++.Notepad++'
            'PuTTY'                = 'PuTTY.PuTTY'
        }
    }

    Communication = [ordered]@{
        Enabled  = $IncludeCommunication
        Packages = [ordered]@{
            'Discord'         = 'Discord.Discord'
        }
    }

    Gaming = [ordered]@{
        Enabled  = $IncludeGaming
        Packages = [ordered]@{
            'Steam'                = 'Valve.Steam'
            'Epic Games Launcher'  = 'EpicGames.EpicGamesLauncher'
        }
    }
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Test-WingetAvailable {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        throw "winget was not found. Install 'App Installer' from the Microsoft Store, then re-run this script."
    }
}

function Test-PackageInstalled {
    param([Parameter(Mandatory)][string]$Id)
    $result = winget list --id $Id --exact --accept-source-agreements 2>$null
    return ($LASTEXITCODE -eq 0) -and ($result -match [regex]::Escape($Id))
}

function Install-WingetPackage {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Id
    )

    if (Test-PackageInstalled -Id $Id) {
        Write-Host "  [skip]    $Name ($Id) already installed" -ForegroundColor DarkGray
        return
    }

    if ($PSCmdlet.ShouldProcess("$Name ($Id)", "winget install")) {
        Write-Host "  [install] $Name ($Id)" -ForegroundColor Cyan
        winget install --id $Id --exact --silent `
            --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "  Failed to install $Name ($Id) - exit code $LASTEXITCODE"
        }
    }
}

function Test-GhAvailable {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Warning "  GitHub CLI (gh) not found - skipping repo checklist. Install it via the DevTools category and re-run."
        return $false
    }
    $null = gh auth status 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Warning "  gh is not authenticated - run 'gh auth login' then re-run to select repos to clone."
        return $false
    }
    return $true
}

function Invoke-GitClone {
    param(
        [Parameter(Mandatory)][string]$RepoUrl,
        [Parameter(Mandatory)][string]$Destination
    )

    $repoName = Split-Path $Destination -Leaf

    if (Test-Path $Destination) {
        Write-Host "  [skip]    $repoName already cloned" -ForegroundColor DarkGray
        return
    }

    if ($PSCmdlet.ShouldProcess($repoName, "git clone")) {
        Write-Host "  [clone]   $repoName" -ForegroundColor Cyan
        git clone --quiet $RepoUrl $Destination
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "  Failed to clone $repoName - exit code $LASTEXITCODE"
        }
    }
}

# Interactive terminal checklist: Up/Down to move, Space to toggle the repo
# under the cursor, A/N as shortcuts for select-all/select-none, Enter to
# continue. -CloneRepos All/None bypass this entirely for non-interactive runs.
function Show-RepoChecklist {
    param(
        [Parameter(Mandatory)][string[]]$Items,
        [string]$Title = 'Select repos to clone'
    )

    if ($Items.Count -eq 0) { return @() }

    $selected = [System.Collections.Generic.HashSet[int]]::new()
    0..($Items.Count - 1) | ForEach-Object { [void]$selected.Add($_) }
    $cursor = 0
    $originalCursorVisible = [Console]::CursorVisible
    [Console]::CursorVisible = $false

    try {
        :selectionLoop while ($true) {
            Clear-Host
            Write-Host $Title -ForegroundColor Yellow
            Write-Host "  Up/Down move   Space toggle   A select all   N select none   Enter continue`n" -ForegroundColor DarkGray

            for ($i = 0; $i -lt $Items.Count; $i++) {
                $box = if ($selected.Contains($i)) { '[x]' } else { '[ ]' }
                $prefix = if ($i -eq $cursor) { '>' } else { ' ' }
                $color = if ($i -eq $cursor) { 'Cyan' } else { 'White' }
                Write-Host ("$prefix $box $($Items[$i])") -ForegroundColor $color
            }

            $key = [Console]::ReadKey($true)
            switch ($key.Key) {
                'UpArrow'   { $cursor = [Math]::Max(0, $cursor - 1) }
                'DownArrow' { $cursor = [Math]::Min($Items.Count - 1, $cursor + 1) }
                'Spacebar'  {
                    if ($selected.Contains($cursor)) { [void]$selected.Remove($cursor) }
                    else { [void]$selected.Add($cursor) }
                }
                'A' { 0..($Items.Count - 1) | ForEach-Object { [void]$selected.Add($_) } }
                'N' { $selected.Clear() }
                'Enter' { break selectionLoop }
            }
        }
    } finally {
        [Console]::CursorVisible = $originalCursorVisible
        Clear-Host
    }

    $result = @()
    for ($i = 0; $i -lt $Items.Count; $i++) {
        if ($selected.Contains($i)) { $result += $Items[$i] }
    }
    return $result
}

# Writes a file as UTF-8 without a BOM. Windows PowerShell's Set-Content adds one,
# and bash reads a BOM as part of the first command.
function Write-PlainFile {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content
    )
    $dir = Split-Path $Path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding $false))
}

function Backup-File {
    param([Parameter(Mandatory)][string]$Path)
    $backup = "$Path.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -Path $Path -Destination $backup
    Write-Host "            backed up to $backup" -ForegroundColor DarkGray
}

# Replaces a shell profile with a short loader for the repo copy. A profile that
# already loads the repo copy is left alone; anything else is backed up first.
function Install-ProfileLoader {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Content
    )

    if (-not (Test-Path $Source)) {
        Write-Warning "  $Source not found - skipping $Name"
        return
    }
    if ((Test-Path $Path) -and ((Get-Content -Path $Path -Raw) -eq $Content)) {
        Write-Host "  [skip]    $Name already loads the scripts repo" -ForegroundColor DarkGray
        return
    }

    if ($PSCmdlet.ShouldProcess($Path, "point $Name at $Source")) {
        Write-Host "  [link]    $Name -> $Source" -ForegroundColor Cyan
        if (Test-Path $Path) { Backup-File -Path $Path }
        Write-PlainFile -Path $Path -Content $Content
    }
}

function Install-ShellProfiles {
    $psSource  = Join-Path $WorkspaceDir 'scripts\powershell\Microsoft.PowerShell_profile.ps1'
    # PowerShell 7's profile, even when this script runs under Windows PowerShell 5.1.
    $psProfile = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Microsoft.PowerShell_profile.ps1'
    Install-ProfileLoader -Name 'PowerShell profile' -Path $psProfile -Source $psSource `
        -Content "# Loads the shared profile from the scripts repo so a git pull updates every PC.`n. `"$psSource`"`n"

    $bashSource = Join-Path $WorkspaceDir 'scripts\bash\.bashrc'
    $bashPath   = '/' + $bashSource.Substring(0, 1).ToLower() + ($bashSource.Substring(2) -replace '\\', '/')
    Install-ProfileLoader -Name '~/.bashrc' -Path (Join-Path $env:USERPROFILE '.bashrc') -Source $bashSource `
        -Content "# Loads the shared bashrc from the scripts repo so a git pull updates every PC.`n[ -f $bashPath ] && . $bashPath`n"

    # Git Bash starts a login shell, which reads ~/.bash_profile - that has to source ~/.bashrc.
    $bashProfile = Join-Path $env:USERPROFILE '.bash_profile'
    if (-not (Test-Path $bashProfile)) {
        if ($PSCmdlet.ShouldProcess($bashProfile, 'create')) {
            Write-Host "  [create]  ~/.bash_profile" -ForegroundColor Cyan
            Write-PlainFile -Path $bashProfile -Content "test -f ~/.profile && . ~/.profile`ntest -f ~/.bashrc && . ~/.bashrc`n"
        }
    }
}

# Copies ai-config's Claude hook scripts into ~/.claude/hooks and adds any hook
# entries from ai-config's settings.json that ~/.claude/settings.json is missing.
# Merges rather than overwrites - Claude Code and wmux write their own entries there.
function Install-ClaudeHooks {
    $claudeHome = Join-Path $env:USERPROFILE '.claude'
    if (-not (Test-Path $claudeHome) -and -not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Write-Host "  [skip]    Claude Code not installed - re-run after installing it to add the hooks" -ForegroundColor DarkGray
        return
    }

    $repoClaude = Join-Path $WorkspaceDir 'ai-config\claude'
    if (-not (Test-Path $repoClaude)) {
        Write-Warning "  $repoClaude not found - skipping Claude hooks"
        return
    }

    $hookDir = Join-Path $claudeHome 'hooks'
    Get-ChildItem -Path (Join-Path $repoClaude 'hooks') -File | Where-Object Name -ne '.gitkeep' | ForEach-Object {
        $target = Join-Path $hookDir $_.Name
        if ((Test-Path $target) -and (Get-FileHash $target).Hash -eq (Get-FileHash $_.FullName).Hash) {
            Write-Host "  [skip]    hooks/$($_.Name) up to date" -ForegroundColor DarkGray
        } elseif ($PSCmdlet.ShouldProcess($target, 'copy hook')) {
            Write-Host "  [copy]    hooks/$($_.Name)" -ForegroundColor Cyan
            if (-not (Test-Path $hookDir)) { New-Item -ItemType Directory -Path $hookDir -Force | Out-Null }
            Copy-Item -Path $_.FullName -Destination $target -Force
        }
    }

    $repoSettings = Get-Content -Path (Join-Path $repoClaude 'settings.json') -Raw | ConvertFrom-Json
    if (-not $repoSettings.PSObject.Properties['hooks']) { return }

    $settingsPath = Join-Path $claudeHome 'settings.json'
    $settings = if (Test-Path $settingsPath) { Get-Content -Path $settingsPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
    if (-not $settings.PSObject.Properties['hooks']) {
        $settings | Add-Member -NotePropertyName hooks -NotePropertyValue ([pscustomobject]@{})
    }

    $added = @()
    foreach ($hookEvent in $repoSettings.hooks.PSObject.Properties) {
        if (-not $settings.hooks.PSObject.Properties[$hookEvent.Name]) {
            $settings.hooks | Add-Member -NotePropertyName $hookEvent.Name -NotePropertyValue @()
        }
        $existing = @($settings.hooks.($hookEvent.Name) | ForEach-Object { $_.hooks } | ForEach-Object { $_.command })
        foreach ($entry in $hookEvent.Value) {
            $missing = @($entry.hooks | Where-Object { $existing -notcontains $_.command })
            if ($missing.Count -gt 0) {
                $settings.hooks.($hookEvent.Name) = @($settings.hooks.($hookEvent.Name)) + $entry
                $added += "$($hookEvent.Name): $($missing[0].command)"
            }
        }
    }

    if ($added.Count -eq 0) {
        Write-Host "  [skip]    settings.json already has every ai-config hook" -ForegroundColor DarkGray
        return
    }
    if ($PSCmdlet.ShouldProcess($settingsPath, "add $($added.Count) hook(s)")) {
        if (Test-Path $settingsPath) { Backup-File -Path $settingsPath }
        Write-PlainFile -Path $settingsPath -Content ($settings | ConvertTo-Json -Depth 32)
        $added | ForEach-Object { Write-Host "  [hook]    $_" -ForegroundColor Cyan }
    }
}

# Schedules ai-config's prompt-queue runner (task `prompt-queue-runner`, every 30 min).
# It starts `claude -p` only when prompts queued with `later` are waiting, so idle runs cost nothing.
function Install-QueueRunner {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Write-Host "  [skip]    Claude Code not installed - re-run after installing it to schedule the runner" -ForegroundColor DarkGray
        return
    }
    if (-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
        Write-Host "  [skip]    PowerShell 7 (pwsh) not found - open a new terminal after it installs and re-run" -ForegroundColor DarkGray
        return
    }
    $runner = Join-Path $WorkspaceDir 'ai-config\prompt-queue\run-queue.ps1'
    if (-not (Test-Path $runner)) {
        Write-Warning "  $runner not found - skipping prompt-queue runner"
        return
    }
    if (Get-ScheduledTask -TaskName 'prompt-queue-runner' -ErrorAction SilentlyContinue) {
        Write-Host "  [skip]    scheduled task prompt-queue-runner already exists" -ForegroundColor DarkGray
        return
    }
    if ($PSCmdlet.ShouldProcess('prompt-queue-runner', 'register scheduled task')) {
        & pwsh -NoProfile -ExecutionPolicy Bypass -File $runner -Install -Workspace $WorkspaceDir
        Write-Host "  [task]    prompt-queue-runner every 30 minutes" -ForegroundColor Cyan
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

Test-WingetAvailable

Write-Host "`nWinget New-PC Setup" -ForegroundColor Green
Write-Host "====================`n"

foreach ($categoryName in $Categories.Keys) {
    $category = $Categories[$categoryName]
    if (-not $category.Enabled) {
        Write-Host "Skipping category: $categoryName (disabled)" -ForegroundColor DarkGray
        continue
    }

    Write-Host "Category: $categoryName" -ForegroundColor Yellow
    foreach ($name in $category.Packages.Keys) {
        Install-WingetPackage -Name $name -Id $category.Packages[$name]
    }
    Write-Host ""
}

# ---------------------------------------------------------------------------
# Workspace repo setup
# ---------------------------------------------------------------------------

if ($IncludeRepoSetup) {
    Write-Host "Workspace repo setup" -ForegroundColor Yellow

    if (-not (Test-Path $WorkspaceDir)) {
        New-Item -ItemType Directory -Path $WorkspaceDir -Force | Out-Null
    }

    # Always cloned - the shell profiles and AI hooks below come from these two.
    $coreRepos = @('scripts', 'ai-config')
    foreach ($repoName in $coreRepos) {
        Invoke-GitClone -RepoUrl "https://github.com/$GitHubUser/$repoName.git" -Destination (Join-Path $WorkspaceDir $repoName)
    }

    if (Test-GhAvailable) {
        $repoNames = gh repo list $GitHubUser --limit 500 --json name --jq '.[].name' 2>$null |
            Where-Object { $coreRepos -notcontains $_ } | Sort-Object

        if (-not $repoNames) {
            Write-Warning "  No repos found for $GitHubUser (or the request failed) - skipping."
        } else {
            $toClone = switch ($CloneRepos) {
                'All'    { $repoNames }
                'None'   { @() }
                default  { Show-RepoChecklist -Items $repoNames -Title "Select repos to clone into $WorkspaceDir" }
            }

            if ($toClone.Count -eq 0) {
                Write-Host "  No repos selected." -ForegroundColor DarkGray
            } else {
                foreach ($repoName in $toClone) {
                    Invoke-GitClone -RepoUrl "https://github.com/$GitHubUser/$repoName.git" -Destination (Join-Path $WorkspaceDir $repoName)
                }
            }
        }
    }

    Write-Host ""
}

if ($IncludeShellSetup) {
    Write-Host "Shell profiles" -ForegroundColor Yellow
    Install-ShellProfiles
    Write-Host ""
}

if ($IncludeAiHooks) {
    Write-Host "Claude Code hooks" -ForegroundColor Yellow
    Install-ClaudeHooks
    Write-Host ""
}

if ($IncludeQueueRunner -and $IncludeDevTools -and $IncludeAiHooks) {
    Write-Host "Prompt-queue runner" -ForegroundColor Yellow
    Install-QueueRunner
    Write-Host ""
}

Write-Host "Done. Some apps may need a sign-in or reboot to finish setup." -ForegroundColor Green

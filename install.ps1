#Requires -Version 5.1
<#
.SYNOPSIS
    Windows counterpart of install.sh: Git config, a minimal PowerShell
    profile snippet, and the global AI configuration (opencode + Claude Code).

.DESCRIPTION
    Linux-only pieces are deliberately not ported: Bash startup, Vim, tmux
    and fonts. For those, install WSL Ubuntu and run ./install.sh inside it.

    Directories are linked with NTFS junctions (mklink /J semantics via
    New-Item -ItemType Junction), which need no administrator rights and no
    Developer Mode. Single files are hardlinked when possible and copied
    when a hardlink is refused (for example across volumes) -- re-run this
    script after editing a copied source file. Nothing the user already has
    is overwritten without a backup under %USERPROFILE%\.setting_backup_<timestamp>\.

    opencode reads %USERPROFILE%\.config\opencode on Windows too (the same
    ~/.config/opencode as on Linux, moved only by XDG_CONFIG_HOME or
    OPENCODE_CONFIG_DIR); it does NOT read %APPDATA%\opencode. Claude Code
    reads %USERPROFILE%\.claude (or $CLAUDE_CONFIG_DIR).

    This script never installs packages. Missing tools are reported with the
    winget command to run, mirroring .kilo/suggest-tools.sh on Linux.

.PARAMETER DryRun
    Print what would change without touching the filesystem.

.EXAMPLE
    irm https://raw.githubusercontent.com/vodkavn/dotfiles/master/install.ps1 | iex
    .\install.ps1 -DryRun
    .\install.ps1

.NOTES
    Exit codes: 0 = done, 1 = at least one link step failed, 2 = wrong OS.
#>
param(
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$script:Failures = 0
$script:Timestamp = Get-Date -Format 'yyyyMMddHHmm'
$script:BackupRoot = Join-Path $HOME ".setting_backup_$($script:Timestamp)"

# Invoked through the one-liner (irm ... | iex) there is no script file and
# no $PSScriptRoot, and `exit` would close the user's PowerShell session, so
# stopping means `return` instead. Run as a file, exit codes carry the result.
$script:InvokedViaIex = [string]::IsNullOrEmpty($PSScriptRoot)

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    Write-Host 'This is the Windows installer. On Linux/WSL run ./install.sh instead.'
    if (-not $script:InvokedViaIex) { exit 2 } else { return }
}

# Repository root. As a file, it is the folder holding this script. Through
# the one-liner there is no file, so bootstrap the checkout first, exactly
# like the clone/update block at the top of install.sh: clone into
# $HOME\.dotfiles when missing, fast-forward update an existing checkout,
# and continue with the checkout as-is when the update is refused (local
# changes win over a failed pull; nothing here is force-reset). The clone
# intentionally happens even with -DryRun, again like install.sh; DryRun
# governs the configuration links below, not obtaining the repository.
# Submodules are not fetched: they carry the Linux Vim plugins, unused here.
if ($script:InvokedViaIex) {
    $repoDest = Join-Path $HOME '.dotfiles'
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Write-Host 'git is needed to obtain the dotfiles repository. Install it first, then re-run:'
        Write-Host '  winget install --id Git.Git -e'
        return
    }
    if (-not (Test-Path -LiteralPath (Join-Path $repoDest '.git'))) {
        Write-Host ("Cloning dotfiles to " + $repoDest + "...")
        & git clone https://github.com/vodkavn/dotfiles.git $repoDest
        if ($LASTEXITCODE -ne 0) {
            Write-Host 'FAIL: git clone failed. If the folder exists and is not empty, move it aside and re-run.'
            return
        }
    } else {
        Write-Host ("Updating dotfiles checkout at " + $repoDest + "...")
        & git -C $repoDest pull --ff-only
        if ($LASTEXITCODE -ne 0) {
            Write-Host '--> WARNING: git pull failed (local changes or no network); continuing with the checkout as-is.'
        }
    }
    $script:RepoRoot = $repoDest
} else {
    $script:RepoRoot = $PSScriptRoot
}

# CLAUDE.md imports ~/.dotfiles/config/opencode/AGENTS.md and the global
# opencode.json references ~/.dotfiles, so a checkout anywhere else leaves
# those two paths dangling. Warn rather than block: the links still work.
$expectedRoot = Join-Path $HOME '.dotfiles'
if ([IO.Path]::GetFullPath($script:RepoRoot).TrimEnd('\') -ne [IO.Path]::GetFullPath($expectedRoot).TrimEnd('\')) {
    Write-Host ("WARNING: checkout is at " + $script:RepoRoot + ", not " + $expectedRoot + ".")
    Write-Host '         Claude Code (CLAUDE.md import) and opencode (references.dotfiles) assume ~/.dotfiles.'
}

function Write-Step {
    param([string]$Message)
    Write-Host $Message
}

function Test-Tool {
    param([string]$Name)
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Get-ItemOrNull {
    param([string]$Path)
    return Get-Item -Force -LiteralPath $Path -ErrorAction SilentlyContinue
}

function Test-ReparsePoint {
    param($Item)
    if (-not $Item) { return $false }
    return (([int]$Item.Attributes -band [int][IO.FileAttributes]::ReparsePoint) -ne 0)
}

# Full target path of a junction/symlink, or $null when $Path is not a link.
# PowerShell 6+ exposes LinkType/Target; 5.1 does not, so fall back to the
# fsutil reparse-point dump (a junction mklink created shows its absolute
# target as the "Substitute Name").
function Get-LinkTargetPath {
    param([string]$Path)
    $item = Get-ItemOrNull $Path
    if (-not (Test-ReparsePoint $item)) { return $null }

    if ($item.LinkType) {
        $target = @($item.Target)[0]
        if ($target -and -not [IO.Path]::IsPathRooted($target)) {
            $target = Join-Path (Split-Path -Parent $Path) $target
        }
        if ($target) { return [IO.Path]::GetFullPath($target) }
        return $null
    }

    foreach ($line in (& fsutil reparsepoint query $Path 2>$null)) {
        if ($line -match '^(Substitute|Print) Name:\s+(.+)$') {
            $raw = $matches[2].Trim()
            if ($raw.StartsWith('\??\')) { $raw = $raw.Substring(4) }
            return [IO.Path]::GetFullPath($raw)
        }
    }
    return $null
}

function Test-SamePath {
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    $a = [IO.Path]::GetFullPath($A).TrimEnd('\')
    $b = [IO.Path]::GetFullPath($B).TrimEnd('\')
    return ($a -ieq $b)
}

# Path of $Full relative to $Base with forward slashes, or $null outside it.
function Get-RelativeSlashPath {
    param([string]$Full, [string]$Base)
    $baseFull = [IO.Path]::GetFullPath($Base).TrimEnd('\') + '\'
    $fullPath = [IO.Path]::GetFullPath($Full)
    if ($fullPath.StartsWith($baseFull, [StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($baseFull.Length).Replace('\', '/')
    }
    return $null
}

function Ensure-ParentDirectory {
    param([string]$Path)
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        if ($DryRun) {
            Write-Step ("--> WOULD create directory " + $parent)
        } else {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
    }
}

# Move a user's real file/directory into the timestamped backup folder,
# preserving its path below the backup root (install.sh does the same).
function Backup-Path {
    param([string]$Path, [string]$RelativeUnderBackup)
    $dest = Join-Path $script:BackupRoot $RelativeUnderBackup
    Write-Step ("--> Backing up " + $Path + " to " + $dest)
    Write-Step ("-->   Merge anything worth keeping from " + $dest)
    if ($DryRun) { return }
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Move-Item -LiteralPath $Path -Destination $dest -Force
}

# Remove a junction/symlink itself. Go through .NET, never Remove-Item
# -Recurse: deleting a junction must remove the link, not walk its target.
function Remove-Link {
    param([string]$Path)
    $item = Get-ItemOrNull $Path
    if ($item.PSIsContainer) {
        [IO.Directory]::Delete($Path)
    } else {
        [IO.File]::Delete($Path)
    }
}

# Clear $Dst so a link can be created there. A link pointing somewhere else
# is just a pointer (nothing to back up); real content is moved to backup.
function Clear-Destination {
    param([string]$Dst, [string]$Src, [string]$BackupRelative)
    $item = Get-ItemOrNull $Dst
    if (-not $item) { return $true }
    if (Test-SamePath (Get-LinkTargetPath $Dst) $Src) { return $false }
    if (Test-ReparsePoint $item) {
        Write-Step ("--> Removing existing link " + $Dst)
        if (-not $DryRun) { Remove-Link $Dst }
    } else {
        Backup-Path $Dst $BackupRelative
    }
    return $true
}

function Ensure-LinkDirectory {
    param([string]$Src, [string]$Dst, [string]$BackupRelative)
    try {
        if (Test-SamePath (Get-LinkTargetPath $Dst) $Src) {
            Write-Step ("--> " + $Dst + " unchanged")
            return
        }
        if (-not (Clear-Destination $Dst $Src $BackupRelative)) { return }
        Write-Step ("--> Installing " + $Dst + " (junction -> " + $Src + ")")
        if ($DryRun) { return }
        Ensure-ParentDirectory $Dst
        New-Item -ItemType Junction -Path $Dst -Target $Src | Out-Null
    } catch {
        $script:Failures++
        Write-Step ("FAIL: linking directory " + $Dst + ": " + $_.Exception.Message)
    }
}

# Files: hardlink first, copy on refusal. A destination with identical
# content counts as unchanged, so a copy made by an earlier run is only
# refreshed once the source actually changes.
function Ensure-LinkedFile {
    param([string]$Src, [string]$Dst, [string]$BackupRelative)
    try {
        if (Test-SamePath (Get-LinkTargetPath $Dst) $Src) {
            Write-Step ("--> " + $Dst + " unchanged")
            return
        }
        $dstItem = Get-ItemOrNull $Dst
        if ($dstItem -and -not $dstItem.PSIsContainer -and -not (Test-ReparsePoint $dstItem)) {
            if ((Get-FileHash -LiteralPath $Src).Hash -eq (Get-FileHash -LiteralPath $Dst).Hash) {
                Write-Step ("--> " + $Dst + " unchanged")
                return
            }
        }
        if (-not (Clear-Destination $Dst $Src $BackupRelative)) { return }
        Write-Step ("--> Installing " + $Dst)
        if ($DryRun) { return }
        Ensure-ParentDirectory $Dst
        try {
            New-Item -ItemType HardLink -Path $Dst -Target $Src | Out-Null
        } catch {
            Copy-Item -LiteralPath $Src -Destination $Dst -Force
            Write-Step ("-->   (copy: hardlink unavailable; re-run install.ps1 after editing the source)")
        }
    } catch {
        $script:Failures++
        Write-Step ("FAIL: linking file " + $Dst + ": " + $_.Exception.Message)
    }
}

# Resolve a repository file that may itself be a symlink in the checkout
# (config/claude/commands/shortcut-debt.md). A Windows clone made without
# symlink privilege stores the target path as the file's single-line text
# instead; recognise that shape and link the real file either way.
function Resolve-RepoFile {
    param([string]$Path)
    $target = Get-LinkTargetPath $Path
    if ($target -and (Test-Path -LiteralPath $target)) { return $target }
    $raw = (Get-Content -LiteralPath $Path -Raw).Trim()
    if ($raw -and $raw -notmatch '\s' -and $raw -notmatch '[<>]') {
        $candidate = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $Path) $raw))
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $Path
}

# Remove links under the scanned containers that point into this checkout
# but whose source is gone (or disabled), exactly like the prune ahead of
# the link loop in install.sh. Only reparse points resolving into a source
# root are touched, so `opencode plugin add` directories and Claude Code's
# own state under .claude\ are never pruned. $Keep holds forward-slash
# paths relative to a source root.
function Remove-StaleLinks {
    param([string[]]$Containers, [string[]]$SourceRoots, [string[]]$Keep)
    foreach ($container in $Containers) {
        if (-not (Test-Path -LiteralPath $container)) { continue }
        foreach ($item in (Get-ChildItem -Force -LiteralPath $container -ErrorAction SilentlyContinue)) {
            if (-not (Test-ReparsePoint $item)) { continue }
            $target = Get-LinkTargetPath $item.FullName
            if (-not $target) { continue }
            $relative = $null
            foreach ($root in $SourceRoots) {
                $relative = Get-RelativeSlashPath $target $root
                if ($relative) { break }
            }
            if (-not $relative) { continue }
            if ($Keep -contains $relative) { continue }
            Write-Step ("--> Removing stale " + $item.FullName + " (no source in this checkout)")
            if (-not $DryRun) {
                try { Remove-Link $item.FullName }
                catch {
                    $script:Failures++
                    Write-Step ("FAIL: removing stale link " + $item.FullName + ": " + $_.Exception.Message)
                }
            }
        }
    }
}

#
########################
# Git configuration
#
# Mirrors the copy-if-absent list in install.sh: an existing ~/.gitconfig is
# never touched. A freshly copied one gets the two Linux values that are
# wrong on Windows fixed on the copy (the repository file keeps LF/input):
# core.autocrlf=true so checkouts get CRLF, and core.editor dropped when
# vim is not installed (Windows has no vim by default; set your own editor
# with `git config --global core.editor ...` afterwards). Identity
# (user.name/user.email) is personal and is never set here.
#
$gitDst = Join-Path $HOME '.gitconfig'
$gitSrc = Join-Path $script:RepoRoot 'gitconfig'
Write-Step 'Checking .gitconfig...'
if (Test-Path -LiteralPath $gitDst) {
    Write-Step '--> Skipping existed config file'
} elseif (-not (Test-Path -LiteralPath $gitSrc)) {
    Write-Step ("--> Missing " + $gitSrc + ", skipped")
} else {
    Write-Step '--> Installing .gitconfig...'
    if (-not $DryRun) {
        Copy-Item -LiteralPath $gitSrc -Destination $gitDst -Force
        if (Test-Tool git) {
            & git config --file $gitDst core.autocrlf true
            if (-not (Test-Tool vim) -and -not (Test-Tool nvim)) {
                & git config --file $gitDst --unset core.editor 2>$null
                Write-Step '-->   Dropped core.editor=vim (no vim on PATH); set your editor with git config --global core.editor'
            }
        }
    }
}

#
########################
# PowerShell profile
#
# The user's $PROFILE is not replaced. A marked block is appended (or
# refreshed on re-run) that dot-sources powershell\profile-snippet.ps1 from
# this checkout, so snippet edits apply without re-running the installer
# and profile customisations outside the block are preserved. The block is
# written into the profile of the host running this script ($PROFILE is
# PowerShell 7's path under pwsh, Windows PowerShell's under powershell.exe);
# re-run from the other host to install it there too.
#
$snippetPath = Join-Path $script:RepoRoot 'powershell\profile-snippet.ps1'
$profileBlock = @(
    '# >>> dotfiles (install.ps1) >>>'
    ("if (Test-Path -LiteralPath '" + $snippetPath.Replace("'", "''") + "') { . '" + $snippetPath.Replace("'", "''") + "' }")
    '# <<< dotfiles (install.ps1) <<<'
) -join "`r`n"

Write-Step ("Checking PowerShell profile " + $PROFILE + "...")
try {
    $profileText = ''
    if (-not (Test-Path -LiteralPath $PROFILE)) {
        Write-Step '--> Installing PowerShell profile snippet block...'
        if (-not $DryRun) {
            Ensure-ParentDirectory $PROFILE
            [IO.File]::WriteAllText($PROFILE, $profileBlock + "`r`n", (New-Object Text.UTF8Encoding $false))
        }
    } else {
        $profileText = [IO.File]::ReadAllText($PROFILE)
        $startMarker = '# >>> dotfiles (install.ps1) >>>'
        $endMarker = '# <<< dotfiles (install.ps1) <<<'
        $start = $profileText.IndexOf($startMarker)
        $end = $profileText.IndexOf($endMarker)
        if ($start -ge 0 -and $end -gt $start) {
            $existing = $profileText.Substring($start, $end + $endMarker.Length - $start)
            if (($existing -replace "`r`n", "`n") -eq ($profileBlock -replace "`r`n", "`n")) {
                Write-Step '--> PowerShell profile snippet block unchanged'
            } else {
                Write-Step '--> Updating PowerShell profile snippet block...'
                $newText = $profileText.Substring(0, $start) + $profileBlock + $profileText.Substring($end + $endMarker.Length)
                if (-not $DryRun) {
                    $backupDest = Join-Path $script:BackupRoot ("profile\" + (Split-Path -Leaf $PROFILE))
                    New-Item -ItemType Directory -Path (Split-Path -Parent $backupDest) -Force | Out-Null
                    Copy-Item -LiteralPath $PROFILE -Destination $backupDest -Force
                    [IO.File]::WriteAllText($PROFILE, $newText, (New-Object Text.UTF8Encoding $false))
                }
            }
        } else {
            Write-Step '--> Appending PowerShell profile snippet block...'
            if (-not $DryRun) {
                $backupDest = Join-Path $script:BackupRoot ("profile\" + (Split-Path -Leaf $PROFILE))
                New-Item -ItemType Directory -Path (Split-Path -Parent $backupDest) -Force | Out-Null
                Copy-Item -LiteralPath $PROFILE -Destination $backupDest -Force
                [IO.File]::WriteAllText($PROFILE, $profileText + "`r`n" + $profileBlock + "`r`n", (New-Object Text.UTF8Encoding $false))
            }
        }
    }
} catch {
    $script:Failures++
    Write-Step ("FAIL: updating PowerShell profile: " + $_.Exception.Message)
}

#
########################
# AI configuration (opencode)
#
# Same discovery as install.sh: each top-level *.json and AGENTS.md as a
# file, each plugins/<name> as its own directory link, and every other
# top-level directory (agents/, commands/, skills/) linked whole. Adding a
# plugin or skill under config\opencode\ needs no edit here. The one
# exception is opencode.json: it carries "shell": "/bin/bash", which cannot
# work natively on Windows, so it is copied (never hardlinked -- editing a
# hardlink would edit the repository file) with only the shell value
# rewritten textually to the pwsh/bash executable found on PATH, or its
# line removed when neither exists. Textual, not via ConvertTo-Json, so
# the copy keeps the repository formatting byte for byte. Re-run after
# editing the source to refresh the copy.
#
# Disabled plugins mirror $ai_disabled_plugins in install.sh; keep the two
# lists in sync. Blank the entry here (and there) to install the plugin.
#
$aiDisabled = @('plugins/source-control')

if ($env:OPENCODE_CONFIG_DIR) {
    $aiGlobal = $env:OPENCODE_CONFIG_DIR
} elseif ($env:XDG_CONFIG_HOME) {
    $aiGlobal = Join-Path $env:XDG_CONFIG_HOME 'opencode'
} else {
    $aiGlobal = Join-Path $HOME '.config\opencode'
}
$aiSrc = Join-Path $script:RepoRoot 'config\opencode'

function Ensure-OpencodeJson {
    param([string]$Src, [string]$Dst)
    try {
        # Rewrite on the raw text, never via ConvertTo-Json: re-emitting the
        # parsed object reformats the whole file (Windows PowerShell 5.1
        # aligns values to the longest key and escapes apostrophes as
        # \u0027), while the file in the repo is hand-formatted. Only the
        # shell value changes; every other byte stays the source's, so the
        # copy keeps the repository formatting and re-runs compare clean.
        $desired = [IO.File]::ReadAllText($Src)
        $shellCmd = Get-Command pwsh -ErrorAction SilentlyContinue
        if (-not $shellCmd) { $shellCmd = Get-Command bash -ErrorAction SilentlyContinue }
        if ($shellCmd) {
            $escaped = $shellCmd.Source.Replace('\', '\\').Replace('"', '\"')
            $match = [regex]::Match($desired, '("shell"\s*:\s*")(/bin/bash)(",)')
            if ($match.Success) {
                $value = $match.Groups[2]
                $desired = $desired.Substring(0, $value.Index) + $escaped + $desired.Substring($value.Index + $value.Length)
                Write-Step ("--> opencode.json: shell /bin/bash -> " + $shellCmd.Source + " (Windows copy)")
            } else {
                Write-Step '-->   WARNING: no "shell": "/bin/bash" found in opencode.json; copying it unchanged'
            }
        } else {
            $match = [regex]::Match($desired, '(?m)^[ \t]*"shell"\s*:\s*"/bin/bash"\s*,\s*\r?\n')
            if ($match.Success) {
                $desired = $desired.Substring(0, $match.Index) + $desired.Substring($match.Index + $match.Length)
                Write-Step '--> opencode.json: shell line removed (no pwsh/bash on PATH; opencode default will be used)'
            } else {
                Write-Step '-->   WARNING: no removable "shell" line found in opencode.json; copying it unchanged'
            }
        }
        if (-not $desired.EndsWith("`n")) { $desired += "`n" }
        $desiredNorm = ($desired -replace "`r`n", "`n").Trim()
        if (Test-Path -LiteralPath $Dst) {
            $existing = ([IO.File]::ReadAllText($Dst) -replace "`r`n", "`n").Trim()
            if ($existing -eq $desiredNorm) {
                Write-Step ("--> " + $Dst + " unchanged")
                return
            }
            $item = Get-ItemOrNull $Dst
            if (Test-ReparsePoint $item) {
                Remove-Link $Dst
            } else {
                Backup-Path $Dst 'ai\opencode.json'
                Write-Step '-->   Merge anything worth keeping from the backup above'
            }
        }
        Write-Step ("--> Installing " + $Dst + " (Windows copy)")
        if ($DryRun) { return }
        Ensure-ParentDirectory $Dst
        [IO.File]::WriteAllText($Dst, $desired, (New-Object Text.UTF8Encoding $false))
        try { Get-Content -Raw -LiteralPath $Dst | ConvertFrom-Json | Out-Null }
        catch { Write-Step '-->   WARNING: opencode.json is not valid JSON after the copy' }
    } catch {
        $script:Failures++
        Write-Step ("FAIL: installing opencode.json: " + $_.Exception.Message)
    }
}

# Applied whether or not opencode is installed yet: the links sit ready in
# ~/.config/opencode for whenever it lands, and a missing binary is called
# out by the tool suggestions at the end, not by skipping the config.
if (-not (Test-Path -LiteralPath $aiSrc)) {
    Write-Step ("--> No global AI configuration found in " + $aiSrc + ", skipped")
} else {
    Write-Step 'Installing AI configuration...'
    $aiEntries = @()
    foreach ($file in (Get-ChildItem -LiteralPath $aiSrc -File)) {
        if ($file.Name -like '*.json' -or $file.Name -eq 'AGENTS.md') {
            $aiEntries += @{ Rel = $file.Name; IsDir = $false }
        }
    }
    foreach ($dir in (Get-ChildItem -LiteralPath $aiSrc -Directory)) {
        if ($dir.Name -eq 'plugins') {
            foreach ($plugin in (Get-ChildItem -LiteralPath $dir.FullName -Directory)) {
                $rel = 'plugins/' + $plugin.Name
                if ($aiDisabled -notcontains $rel) { $aiEntries += @{ Rel = $rel; IsDir = $true } }
            }
        } else {
            $aiEntries += @{ Rel = $dir.Name; IsDir = $true }
        }
    }
    $aiEntries = @($aiEntries | Sort-Object Rel)
    $aiKeep = @($aiEntries | ForEach-Object { $_.Rel })

    Remove-StaleLinks -Containers @($aiGlobal, (Join-Path $aiGlobal 'plugins')) -SourceRoots @($aiSrc) -Keep $aiKeep

    foreach ($entry in $aiEntries) {
        $relNative = $entry.Rel.Replace('/', '\')
        $src = Join-Path $aiSrc $relNative
        $dst = Join-Path $aiGlobal $relNative
        $backupRel = 'ai\' + $relNative
        if (-not (Test-Path -LiteralPath $src)) {
            Write-Step ("--> Missing " + $src + ", skipped")
            continue
        }
        if ($entry.Rel -eq 'opencode.json') {
            Ensure-OpencodeJson $src $dst
        } elseif ($entry.IsDir) {
            Ensure-LinkDirectory $src $dst $backupRel
        } else {
            Ensure-LinkedFile $src $dst $backupRel
        }
    }
    Write-Step '--> Restart any running opencode; it caches config at startup.'
}

#
########################
# AI configuration (Claude Code)
#
# Same mapping as install.sh: config\claude\ entries link one by one into
# %USERPROFILE%\.claude (CLAUDE.md, settings.json, *.sh, each entry of
# agents\ and commands\), plus the shared skills from config\opencode\
# linked per skill. ~/.claude is mostly Claude Code's own state, so nothing
# else in it is touched and stale-link pruning scans only those containers.
# statusline-command.sh needs bash + jq on PATH (Git for Windows provides
# bash); without them the status line fails silently inside Claude Code.
#
$claudeSrc = Join-Path $script:RepoRoot 'config\claude'
if ($env:CLAUDE_CONFIG_DIR) {
    $claudeGlobal = $env:CLAUDE_CONFIG_DIR
} else {
    $claudeGlobal = Join-Path $HOME '.claude'
}

# Applied whether or not Claude Code is installed yet, as above; only the
# MCP registration at the end of this block needs the binary.
if ((-not (Test-Path -LiteralPath $claudeSrc)) -and (-not (Test-Path -LiteralPath (Join-Path $aiSrc 'skills')))) {
    Write-Step '--> No Claude Code configuration found in this checkout, skipped'
} else {
    Write-Step 'Installing Claude Code configuration...'
    $claudeEntries = @()
    if (Test-Path -LiteralPath $claudeSrc) {
        foreach ($file in (Get-ChildItem -LiteralPath $claudeSrc -File)) {
            if ($file.Name -like '*.json' -or $file.Name -like '*.sh' -or $file.Name -eq 'CLAUDE.md') {
                $claudeEntries += @{ Rel = $file.Name; IsDir = $false; FromAi = $false }
            }
        }
        foreach ($dir in (Get-ChildItem -LiteralPath $claudeSrc -Directory)) {
            if ($dir.Name -eq 'skills') { continue }
            foreach ($child in (Get-ChildItem -LiteralPath $dir.FullName)) {
                $claudeEntries += @{ Rel = ($dir.Name + '/' + $child.Name); IsDir = $child.PSIsContainer; FromAi = $false }
            }
        }
    }
    $sharedSkills = Join-Path $aiSrc 'skills'
    if (Test-Path -LiteralPath $sharedSkills) {
        foreach ($skill in (Get-ChildItem -LiteralPath $sharedSkills -Directory)) {
            $claudeEntries += @{ Rel = ('skills/' + $skill.Name); IsDir = $true; FromAi = $true }
        }
    }
    $claudeEntries = @($claudeEntries | Sort-Object Rel)
    $claudeKeep = @($claudeEntries | ForEach-Object { $_.Rel })

    Remove-StaleLinks -Containers @(
        $claudeGlobal,
        (Join-Path $claudeGlobal 'agents'),
        (Join-Path $claudeGlobal 'commands'),
        (Join-Path $claudeGlobal 'skills')
    ) -SourceRoots @($claudeSrc, $aiSrc) -Keep $claudeKeep

    foreach ($entry in $claudeEntries) {
        $relNative = $entry.Rel.Replace('/', '\')
        if ($entry.FromAi) { $src = Join-Path $aiSrc $relNative } else { $src = Join-Path $claudeSrc $relNative }
        $dst = Join-Path $claudeGlobal $relNative
        $backupRel = 'claude\' + $relNative
        if (-not (Test-Path -LiteralPath $src)) {
            Write-Step ("--> Missing " + $src + ", skipped")
            continue
        }
        if ($entry.IsDir) {
            Ensure-LinkDirectory $src $dst $backupRel
        } else {
            Ensure-LinkedFile (Resolve-RepoFile $src) $dst $backupRel
        }
    }

    if (-not (Test-Tool bash) -or -not (Test-Tool jq)) {
        Write-Step '--> WARNING: statusline-command.sh needs bash and jq on PATH (install Git for Windows and jq).'
    }

    # The same remote MCP servers as config/opencode/opencode.json and
    # install.sh. ~/.claude.json holds machine state and is never linked.
    # Registration needs the claude binary; the config links above do not.
    $mcpAvailable = Test-Tool claude
    if (-not $mcpAvailable) {
        Write-Step '--> claude not found, skipping MCP server registration (re-run after installing Claude Code)'
    }
    $mcpServers = @(
        @('context7', 'https://mcp.context7.com/mcp'),
        @('gh_grep', 'https://mcp.grep.app')
    )
    foreach ($server in $mcpServers) {
        if (-not $mcpAvailable) { continue }
        $name = $server[0]
        $url = $server[1]
        if ($DryRun) {
            Write-Step ("--> WOULD add MCP server " + $name + " (" + $url + ")")
            continue
        }
        $already = $false
        $claudeJson = Join-Path $HOME '.claude.json'
        if ((Test-Tool jq) -and (Test-Path -LiteralPath $claudeJson)) {
            & jq -e --arg n $name '.mcpServers[$n]' $claudeJson *> $null
            if ($LASTEXITCODE -eq 0) { $already = $true }
        }
        if ($already) {
            Write-Step ("--> MCP server " + $name + " unchanged")
        } else {
            & claude mcp add --scope user --transport http $name $url *> $null
            if ($LASTEXITCODE -eq 0) {
                Write-Step ("--> Added MCP server " + $name)
            } else {
                Write-Step ("--> MCP server " + $name + " not added (already configured, or claude mcp add failed)")
            }
        }
    }
    Write-Step '--> Restart any running Claude Code; it reads settings at startup.'
}

#
########################
# Tool suggestions (printed only; this script installs nothing)
#
$toolPackages = @(
    @{ Name = 'git'; Id = 'Git.Git' },
    @{ Name = 'pwsh'; Id = 'Microsoft.PowerShell' },
    @{ Name = 'opencode'; Id = 'Anomaly.OpenCode' },
    @{ Name = 'claude'; Id = 'Anthropic.ClaudeCode' },
    @{ Name = 'node'; Id = 'OpenJS.Nodejs.LTS' },
    @{ Name = 'jq'; Id = 'jqlang.jq' },
    @{ Name = 'rg'; Id = 'BurntSushi.ripgrep.MSVC' },
    @{ Name = 'fd'; Id = 'sharkdp.fd' },
    @{ Name = 'bat'; Id = 'sharkdp.bat' },
    @{ Name = 'gh'; Id = 'GitHub.cli' }
)
$missingTools = @($toolPackages | Where-Object { -not (Test-Tool $_.Name) })
Write-Step ''
Write-Step 'AI CLI toolchain (optional, Windows)'
Write-Step 'Suggestions only. Review and run these commands yourself.'
if ($missingTools.Count -gt 0) {
    Write-Step ''
    Write-Step 'Missing tools (search, JSON, GitHub CLI, runtimes):'
    foreach ($tool in $missingTools) {
        Write-Step ("  winget install --id " + $tool.Id + " -e    # provides: " + $tool.Name)
    }
    if (-not (Test-Tool winget)) {
        Write-Step 'winget itself is missing: install "App Installer" from the Microsoft Store, or use the verify-before-use guidance in doc/windows.md.'
    }
    Write-Step 'Note: Anomaly.OpenCode is the official opencode V2 package. The older SST.opencode'
    Write-Step 'community package ships V1, so pin the ID above instead of `winget install opencode`.'
} else {
    Write-Step 'All checked tools are already on PATH.'
}
Write-Step ''
Write-Step 'Optional, not installed by this script (see doc/windows.md):'
Write-Step '  - Windows Terminal with PowerShell 7 as the default profile, and the PowerlineSymbols font'
Write-Step '    in this repository (font\PowerlineSymbols.otf) for the Claude Code status line glyphs.'
Write-Step '  - WSL Ubuntu for the full Linux setup (bash, vim, tmux):  wsl --install -d Ubuntu'
Write-Step '    then clone this repository inside WSL and run ./install.sh there.'
Write-Step 'Verify required tools with Get-Command <tool>; restart your shell if PATH changed.'

Write-Step ''
if ($script:Failures -gt 0) {
    Write-Step ("DONE WITH " + $script:Failures + " FAILING STEP(S) -- see FAIL lines above. Backups: " + $script:BackupRoot)
} else {
    Write-Step 'DONE!'
}
Write-Step 'Open a new PowerShell window (or run . $PROFILE) to load the profile snippet.'
# Under iex there is no exit code to hand back (and exit would close the
# user's session); the DONE/FAIL lines above are the report there.
if (-not $script:InvokedViaIex) { exit $(if ($script:Failures -gt 0) { 1 } else { 0 }) }

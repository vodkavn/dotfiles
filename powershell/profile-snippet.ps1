# PowerShell snippet for this dotfiles repository.
#
# Dot-sourced from $PROFILE by the marked block install.ps1 appends there;
# edit this file in the checkout and new shells pick the change up. Keep it
# tiny and silent: anything that shells out to an optional tool is defined
# only when that tool is on PATH, mirroring the gating rule for the Bash
# modules under bash/. Linux-only aliases (tmux, systemd, kubectl wrappers,
# ...) are not ported; use WSL with install.sh for the full set.

# UTF-8 console output. PowerShell 7 already defaults to UTF-8; this keeps
# Windows PowerShell 5.1 from mojibake-ing non-ASCII paths and tool output.
try {
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
} catch {
    # A redirected or nonstandard host may refuse; the profile must not fail.
}

# Directory listing with hidden items. PowerShell already aliases ls to
# Get-ChildItem; ll adds the -Force detail people reach for from Bash.
function ll { Get-ChildItem -Force @args }

# Jump to the git working-tree root (bash gtop). Defined only with git.
if (Get-Command git -ErrorAction SilentlyContinue) {
    function gtop {
        $root = git rev-parse --show-toplevel 2>$null
        if ($root) { Set-Location $root }
    }
}

# AI coding shortcuts (bash ai/aic). opencode is a native executable on
# Windows, so a function wrapper is enough to forward arguments.
if (Get-Command opencode -ErrorAction SilentlyContinue) {
    function ai { opencode @args }
    function aic { opencode --continue @args }
}
# (No claude shortcut: `cl` is PowerShell's built-in Clear-Host alias and
# aliases outrank functions, so a claude wrapper under that name is dead.)

# Repository validation shortcuts (bash dcheck/ddoctor). These need a bash
# (Git for Windows or WSL interop) and this checkout at ~/.dotfiles. The
# path handed to bash uses forward slashes, which bash accepts where a
# Windows backslash path would not survive WSL interop.
if ((Get-Command bash -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath (Join-Path $HOME '.dotfiles\scripts\check.sh'))) {
    function dcheck { bash "$HOME/.dotfiles/scripts/check.sh" @args }
    function ddoctor { bash "$HOME/.dotfiles/scripts/doctor.sh" @args }
}

# History-based suggestions, when PSReadLine is available. Optional: some
# hosts (VS Code terminal included) already configure this themselves.
if (Get-Command Set-PSReadLineOption -ErrorAction SilentlyContinue) {
    try {
        Set-PSReadLineOption -PredictionSource History -ErrorAction Stop
    } catch {
        # Prediction needs a console host; ignore where unavailable.
    }
}

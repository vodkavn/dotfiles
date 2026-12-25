# Windows notes

`install.ps1` is the Windows counterpart of `install.sh`. It covers only the
pieces that make sense natively on Windows; everything Linux-specific stays
in WSL.

One command, mirroring the Linux `curl | bash` form:

```powershell
irm https://raw.githubusercontent.com/vodkavn/dotfiles/master/install.ps1 | iex
```

Invoked this way there is no script file, so the script first clones into
`%USERPROFILE%\.dotfiles` (or fast-forward updates an existing checkout;
a refused pull warns and continues with the local checkout untouched). That
bootstrap needs `git` — without it, the script prints
`winget install --id Git.Git -e` and stops. To preview changes first, clone
manually and run `.\install.ps1 -DryRun` from the checkout instead.

## What it installs

| Piece | Target | How |
| --- | --- | --- |
| Git defaults | `%USERPROFILE%\.gitconfig` | Copied only when absent (an existing file is never touched). On the fresh copy, `core.autocrlf` is set to `true` and `core.editor=vim` is dropped when no vim is on PATH. Identity (`user.name`/`user.email`) is never set. |
| PowerShell profile | `$PROFILE` of the running host | A marked block is appended/refreshed that dot-sources `powershell\profile-snippet.ps1` from this checkout. The rest of the profile is preserved (copied to the backup folder before the block changes). Run once under `pwsh` and once under Windows PowerShell 5.1 to cover both profiles. |
| opencode global config | `%USERPROFILE%\.config\opencode\` (moved by `XDG_CONFIG_HOME`/`OPENCODE_CONFIG_DIR`) | Same discovery as `install.sh`: top-level `*.json` + `AGENTS.md` as files, each `plugins/<name>` individually, other top-level directories (`agents/`, `commands/`, `skills/`) whole. `plugins/source-control` stays disabled, in sync with `$ai_disabled_plugins` in `install.sh`. |
| Claude Code global config | `%USERPROFILE%\.claude\` (or `$CLAUDE_CONFIG_DIR`) | `CLAUDE.md`, `settings.json`, `*.sh` one by one; each `agents/`/`commands/` entry; the shared skills from `config\opencode\skills\` linked per skill. MCP servers `context7` and `gh_grep` are added with `claude mcp add --scope user`. `~/.claude.json` is never linked. |

Explicitly skipped on Windows: Bash startup and aliases, Vim/Vundle, tmux,
Powerline fonts and fontconfig. For those:

```powershell
wsl --install -d Ubuntu
```

then clone this repository inside WSL and run `./install.sh` there. The WSL
and native installs are independent: WSL keeps its own `~/.config/opencode`
and `~/.claude`.

## Linking model

- Directories are NTFS **junctions** (`New-Item -ItemType Junction`). They
  need no administrator rights and no Developer Mode, and edits in the
  checkout are live immediately.
- Files are **hardlinks** when NTFS allows, otherwise copies. A hardlink
  refuses across volumes; a copied file then needs a re-run of
  `install.ps1` after each source edit (the rerun notices the content
  change and refreshes it).
- `opencode.json` is always a **copy**, never a link: it carries
  `"shell": "/bin/bash"`, rewritten on the copy to the `pwsh` (else `bash`)
  executable found on PATH, or removed when neither exists. Editing a
  hardlink would edit the repository file, which is why replace-instead-of
  link is the rule for this one file.
- Anything replaced or pruned first goes to
  `%USERPROFILE%\.setting_backup_<timestamp>\` (same scheme as Linux).
  Backup is a move for replaced config files, a copy for `$PROFILE`.
- Stale-link pruning mirrors `install.sh`: only junctions/symlinks under
  the scanned containers that resolve **into this checkout** and have no
  source (or are disabled) are removed. Community plugins from
  `opencode plugin add` and Claude Code's own state are never touched.
- `-DryRun` prints every change without touching the filesystem. Run it
  first on a new machine.

Both AI blocks apply their config whether or not the tool is installed yet
(unlike `install.sh`, which skips them when the binary is missing): the
links sit ready for whenever `opencode`/`claude` lands, and absence is
reported by the tool suggestions instead. Only the MCP registration needs
`claude`, so it alone is skipped until the binary exists. The
checkout is expected at `%USERPROFILE%\.dotfiles`: `CLAUDE.md` imports
`~/.dotfiles/config/opencode/AGENTS.md` and the global `opencode.json`
references `~/.dotfiles`. Elsewhere the installer warns but still links.

If PowerShell refuses to run the script (execution policy), allow local
scripts for your user: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

## Tools (suggested, never installed by the script)

`install.ps1` ends by printing the missing tools with their winget IDs, the
Windows equivalent of `.kilo/suggest-tools.sh`:

| Command | winget ID | Why |
| --- | --- | --- |
| `git` | `Git.Git` | everything else assumes it; also provides Git Bash (`bash`) |
| `pwsh` | `Microsoft.PowerShell` | PowerShell 7; the profile above targets it |
| `opencode` | `Anomaly.OpenCode` | official opencode V2 package. `SST.opencode` is a community package shipping V1, so pin the ID instead of `winget install opencode` |
| `claude` | `Anthropic.ClaudeCode` | Claude Code |
| `node` | `OpenJS.Nodejs.LTS` | `npx` for the `formatter`/`prettier` entry and plugin tooling |
| `jq` | `jqlang.jq` | JSON checks; the Claude status line needs it |
| `rg` | `BurntSushi.ripgrep.MSVC` | search |
| `fd` | `sharkdp.fd` | file find |
| `bat` | `sharkdp.bat` | preview |
| `gh` | `GitHub.cli` | GitHub CLI shortcuts in the profile-gated set |

Verify with `Get-Command <tool>` (an alias is not an executable, same rule
as Linux). Two caveats: `config\claude\statusline-command.sh` needs `bash`
and `jq` on PATH or the Claude status line fails silently; and some
opencode plugins' server code assumes Unix-flavoured helpers on PATH, so a
native-Windows opencode session is the least-tested path of this layer —
WSL remains the reference environment for AI work.

## Validation

```powershell
# parse-check only (no execution), useful anywhere pwsh exists:
pwsh -NoProfile -Command '$t=$null; $e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile("$HOME\.dotfiles\install.ps1",[ref]$t,[ref]$e); if ($e) { $e }'
```

`scripts/check.sh` runs the same parse over `install.ps1` and
`powershell/*.ps1` whenever `pwsh` is on PATH, and reports SKIP otherwise.
There is no isolated runtime test for the Windows installer yet: first run
on a new machine should be `.\install.ps1 -DryRun`, then a real run, then a
second run to confirm every line reports `unchanged`.

## Worth adding later (not in this script)

- **Windows Terminal**: a settings fragment (PowerShell 7 default profile,
  `PowerlineSymbols.otf` from `font\` installed per-user) — deliberately
  left out here because the repository carries no Terminal settings today
  and guessing a user's whole `settings.json` merge is its own design task.
- **VS Code user settings**: `.vscode\` in this repo is workspace settings
  for developing the dotfiles themselves, not a portable user profile;
  a `config\vscode\` layer would need the same naming-rule treatment as
  `config\claude\` before it can be linked.
- **Git Credential Manager** instead of the copied `credential.helper =
  store`: plaintext on disk is the Linux choice; on Windows GCM is usually
  already installed with Git for Windows and keeps tokens in Windows
  Credential Manager. Set interactively with
  `git config --global credential.helper manager` if wanted.
- **pwsh in CI**: the validate workflow has no PowerShell, so the parse
  check above only fires on a contributor machine. Installing pwsh in CI
  would close that gap at some runner-time cost.

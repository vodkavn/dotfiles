# Linux Workspace Configuration

Bash/Vim/tmux config for Linux, a subset installer for native Windows, and
the global AI tooling config (opencode, Claude Code) for both.

## Installation

Linux:

```bash
bash -c "`curl -fsSL https://raw.githubusercontent.com/vodkavn/dotfiles/master/install.sh`"
```

Windows (PowerShell; Git + PowerShell + AI config only — no Bash/Vim/tmux,
use WSL for those, see [Windows](doc/windows.md)):

```powershell
irm https://raw.githubusercontent.com/vodkavn/dotfiles/master/install.ps1 | iex
```

Both one-liners clone/update the repo into `~/.dotfiles` first, back up
replaced files to `.setting_backup_{timestamp}/`, and install no packages
(missing tools are reported with their install commands; the Windows
bootstrap needs `git` and prints the winget command for it when absent).

The Linux installer symlinks `.vim`, `.vimrc`, `.bash`, `.bashrc`,
`.bash_profile`, and `.bash_logout` from the repo, copies `.gitconfig` and
`.tmux.conf` only when absent, and links the global AI config — see
[AI Coding](doc/ai.md). To preview the Windows changes instead of applying
them, clone first and run `.\install.ps1 -DryRun`.

## Validation

Ubuntu 26.x, without touching the installed config:

```bash
bash scripts/doctor.sh   # read-only diagnostics
bash scripts/check.sh    # full gate; needs ShellCheck, jq, bash-completion
```

Options, exit codes (`2` = incomplete, never a pass), and CI
(`.github/workflows/validate.yml` runs the same gate on every push/PR):
`bash scripts/check.sh --help` and [AGENTS.md](AGENTS.md).

## Cheatsheet

- [Common Settings](doc/common.md)
- [AI Coding](doc/ai.md)
- [Docker](doc/docker.md)
- [Git](doc/git.md)
- [Tmux](doc/tmux.md)
- [Vim](doc/vim.md)
- [Windows](doc/windows.md)
- [OpenVPN](doc/openvpn.md)
- [Dracula Theme](doc/dracula.md)

## Screenshots

### Terminal

![terminal](https://github.com/vodkavn/dotfiles/blob/master/screenshots/terminal.png)

### Tmux

![tmux](https://github.com/vodkavn/dotfiles/blob/master/screenshots/tmux.png)

### Vim

![vim](https://github.com/vodkavn/dotfiles/blob/master/screenshots/vim.png)

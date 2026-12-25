# Repository Guidance

## Scope and Layout

This repository contains personal Linux dotfiles, not an application.

- `bashrc`, `bash_profile`, `bash_logout`, and `bash/`: Bash startup, aliases, completion, and plugins. Enabled modules live in `bash/{aliases,completion,plugins}/enable/`. `bash/setup.bash` holds the terminal environment, toolchains, and PATH, and is sourced from `bashrc` before the modules.
- `vimrc` and `vim/`: Vim configuration, local scripts, colors, and Vundle plugins.
- `tmux.conf` and `tmux/`: tmux configuration, themes, and bundled plugins.
- `gitconfig`: Git defaults; do not replace personal identity settings without a request.
- `install.sh`: installation, backups, symlinks, font copying, and plugin updates.
- `install.ps1`: the Windows counterpart, limited by design to `.gitconfig` (copy-if-absent), a marked PowerShell profile block dot-sourcing `powershell/profile-snippet.ps1`, and the global AI configuration (junctions for directories, hardlinks/copies for files, backups and stale-link pruning mirroring `install.sh`). Bash, Vim, tmux, and fonts are not ported; those belong to `install.sh` inside WSL. Missing tools are reported with winget commands, never installed. See `doc/windows.md`.
- `scripts/` and `tests/`: read-only diagnostics and isolated local Bash validation.
- `doc/` and `README.md`: usage notes and installation instructions.
- `.kilo/`, `.opencode/`, and `.claude/`: all Kilo-specific, opencode-specific, and Claude Code-specific _project_ configuration respectively. Keep this file tool-neutral.
- `config/`: configuration `install.sh` links into `$HOME` so it applies to every project. Like every other entry, the path is named after its target, so `config/opencode/opencode.json` becomes `~/.config/opencode/opencode.json`. It holds CLI-wide settings, MCP servers, agents, the machine-wide rules in `config/opencode/AGENTS.md`, the global opencode plugins under `config/opencode/plugins/`, tool-agnostic commands under `config/opencode/commands/`, and working-method skills under `config/opencode/skills/`. Repository-specific commands, skills, references, and permission rules stay project-scoped in `.opencode/`. Note `~/.opencode` is opencode's own data directory, not its config directory — never link this repository's `.opencode` there.
- `config/claude/`: the Claude Code global layer, the one exception to the naming rule, because Claude Code reads `~/.claude/`. `install.sh` links its entries one by one into `~/.claude/`, along with the skills shared from `config/opencode/skills/`, and adds the MCP servers with `claude mcp add --scope user`. Never link `~/.claude.json` or the state in `~/.claude/`. Project-level Claude Code configuration lives in `.claude/`.

Two `AGENTS.md` files exist, and they are not the same thing. This one holds the rules for **this repository**. `config/opencode/AGENTS.md` holds the portable rules that hold in **every project** on the machine; it is what opencode reads as `~/.config/opencode/AGENTS.md`. Keep this file tool-neutral and keep the two from drifting apart: a rule that is true everywhere belongs in the global file, and a rule that only makes sense here belongs in this one.

## Editing Rules

- Make small, targeted changes and preserve existing key bindings and shell behavior unless the task requires otherwise.
- Follow `.editorconfig`: four spaces, LF line endings, and a final newline. Preserve local conventions in existing files.
- Treat `tmux/plugins/`, `vim/autoload/pathogen.vim`, and Git submodules in `.gitmodules` as third-party code; avoid incidental edits or updates.
- Never commit credentials, machine-specific secrets, generated plugin files, or agent session/worktree state.
- Do not run `install.sh` without explicit approval. It changes files under `$HOME`, pulls repositories, installs plugins, and sources the user's shell configuration.
- Do not source Bash startup files or reload the user's live tmux/Vim configuration as an automatic check. Use isolated environments for runtime checks.

## Operating Rules

- Verify required CLI tools with `command -v <tool>` before using them. A missing required tool blocks that step: give the user the installation command for their platform and stop that step, rather than substitute a weaker tool. Prefer available built-in agent tools when no external CLI is required.
- Suggest, never install: do not run `sudo`, package installation commands, or remote installation scripts yourself. The user reviews and runs them.
- On Ubuntu/Debian, common packages are `ripgrep` (`rg`), `fd-find` (`fdfind`), `bat` (`batcat`), `jq` and `shellcheck`. Do not assume `fd` or `bat` exists after apt installation; verify the exact executable required by the workflow.
- Install structural search with `npm install -g @ast-grep/cli` using user-owned npm tooling. Verify `ast-grep`, not `sg`, which can be an unrelated system command. For GitLab's `glab`, consult upstream installation instructions before suggesting the community WakeMeOps repository; do not assume it is GitLab-owned or hard-code package versions.
- Node.js: the `sequential-thinking` MCP server runs through `npx`, so `npx` is a prerequisite for it in every project. Ubuntu's archive ships an outdated Node.js; recommend nvm and the current LTS instead, and never `sudo npm install -g`.
- The opencode plugins are TypeScript and are type-checked against the host's own published types. The npm tree for that lives in `package.json`; install it with `npm ci`, which reads the committed lockfile. It is a repository-local tree, not a global install. The tree tracks the running opencode: `@opencode/plugin` and `@opencode/theme` are pinned to the host's version and `@opentui/core` and `@opentui/solid` to the exact `@opentui/core` version that `@opencode/theme` depends on, so an opencode upgrade bumps all four together and refreshes the lockfile.
- `.kilo/suggest-tools.sh` prints optional Ubuntu/Debian toolchain suggestions at the end of installation. It can also be run independently with `bash .kilo/suggest-tools.sh`; it does not install anything.

## Validation

The supported target is Ubuntu 26.x. CI runs `scripts/check.sh` on every push and pull request via `.github/workflows/validate.yml`.

- Run `bash scripts/doctor.sh` for read-only prerequisite and executable-path diagnostics. It does not source personal configuration, inspect credentials, or install tools.
- Run `bash scripts/check.sh` for syntax, isolated Bash regressions, the opencode plugin tests and their type check, ShellCheck on `scripts/` and `tests/`, JSON validation of the agent config in `.opencode/`, `.kilo/`, `.vscode/`, and `config/`, workflow YAML validation, PowerShell parse of `install.ps1`/`powershell/` when `pwsh` is present (SKIP otherwise), and Git whitespace. Legacy configuration and bundled code receive syntax/runtime checks, not a clean-lint claim.
- Exit codes: `0` means selected checks passed, `1` means a check failed, and `2` means validation is incomplete or usage is invalid. Missing ShellCheck, `jq`, or `python3` blocks full validation; suggest `sudo apt install shellcheck jq`, never install them yourself. CI installs its prerequisites itself, so a blocked run there means a genuine gap.
- The opencode plugin type check needs the npm tree. `check.sh` skips it when `node_modules/` is absent, so run `npm ci` first for it to count; CI installs the tree, so a skip there means a genuine gap.
- `--syntax-only` selects syntax checks only. `--no-lint` explicitly excludes ShellCheck; report this exclusion rather than claiming full validation passed. Run `bash tests/run.sh` for standalone isolated runtime tests.
- CI checks out without submodules, because `vim/bundle/` is vendored third-party code that no check reads. A change that only passes with submodules present will fail on the runner.

- For changed Bash files, run `bash -n path/to/file` to check syntax without executing them. Root Bash files have no extension; modules use `.bash` and scripts commonly use `.sh`.
- If ShellCheck is installed, run `shellcheck -s bash path/to/file` on changed Bash files. Distinguish existing warnings from regressions; do not reformat vendored code to silence them.
- Validate Vim or tmux changes in an isolated session with a temporary home and, for tmux, a separate server socket. Configuration can execute shell commands and load plugins, so inspect it before loading it.
- Run `git diff --check` and review the final diff. Report checks actually performed and any runtime checks skipped.

# AI coding cheatsheet

Agent configuration for [opencode](https://opencode.ai). Project-scoped files
live under `.opencode/`, mirroring `.kilo/` for Kilo, so `AGENTS.md` stays
tool-neutral. Files that must apply to every project live under `config/` and
are linked into `$HOME` by `install.sh`.

## Layout

    config/opencode/opencode.json          global: shell, formatter, compaction,
                                           websearch, update, references, lsp,
                                           tool_output, policies, MCP servers
    config/opencode/cli.json               global: TUI settings (theme, tabs,
                                           diffs, session.verbosity)
    config/opencode/AGENTS.md               global: the machine-wide rules, read
                                           in every project
    config/opencode/agents/reviewer.md     global: read-only review subagent
    config/opencode/commands/new-ai.md     global: /new-ai scaffolder
    config/opencode/commands/shortcut-debt.md
                                           global: /shortcut-debt deferral ledger
    config/opencode/skills/                global: requirement-doc, design-review,
                                           test-scenario, deliverable-trace,
                                           release-rollback, workspace-hygiene,
                                           tech-doc, minimal-change,
                                           change-review, doc-lookup
    config/opencode/plugins/               global: loadout, subagent-watch,
                                           provider-usage, context-detail,
                                           source-control, tui-shortcuts
                                           (TUI); shell-guard, secret-guard,
                                           tool-guard, subagent-guard,
                                           compaction-memory (server)
    package.json, tsconfig.json            the npm tree and the settings that
                                           type-check the plugins
    .opencode/opencode.json                 project: permissions, watcher, worktree
    .opencode/commands/*.md                 slash commands
    .opencode/agents/reviewer.md            read-only review subagent
    .opencode/skills/                       project: opencode-plugin-dev,
                                           dotfiles-change

`config/` follows the repository-wide rule that a path is named after the
`$HOME` dotfile it becomes, so `config/opencode/opencode.json` is
`~/.config/opencode/opencode.json`, as `vim/` is `~/.vim` and `gitconfig` is
`~/.gitconfig`.

Configuration is strict JSON so `scripts/check.sh` can validate it with `jq`.
The `$schema` key still gives editors validation and autocomplete.

## Two layers

`install.sh` links the global layer into `~/.config/opencode/`. opencode loads,
in increasing precedence:

1. `~/.config/opencode/opencode.json` — global
2. `~/.config/opencode/` — global agents, commands, skills
3. `.opencode/opencode.json` — project
4. `.opencode/` — project agents, commands, skills

Agents, skills, and commands **replace** global ones by ID, so a project
overrides one global entry without disturbing the others. Permission arrays are
the exception: they **concatenate**, global first, last match wins.

The dividing line is reuse, not tool. The global layer carries CLI-wide
settings, MCP servers, the `/new-ai` command, the working-method skills, the
reviewer agent, the global rules file, and the plugins. The project layer keeps
this repository's own commands and every permission rule.

Method is portable only when it carries no project-specific assumptions. A
global skill must survive being read in a repository that shares nothing with
the one it was written in, so any reference to a particular directory layout,
tracker, framework, or issue system means it belongs in that project. When
adapting existing material, rewrite the reasoning and strip the source
project's paths and identifiers; keep the judgement calls, which transfer.

Because permission rules concatenate, a global `deny` is a floor a project can
override but not escape — so the global layer defines no permission rules at
all. The file-level `policies` described under [Permissions](#permissions) are
a separate mechanism.

Two traps:

- `~/.opencode` is opencode's own **data** directory (it holds `bin/`), not its
  config directory. Never link this repository's `.opencode` there, or it
  shadows the binary and injects `/validate` and `/doctor` into every project.
- opencode watches configuration files and reloads agents, commands, skills,
  MCP servers, and plugins after a save. `/reload` forces a full reload.

## The global rules file

`config/opencode/AGENTS.md` is linked to `~/.config/opencode/AGENTS.md`, and
opencode reads that file in **every** session, in every project. It is the one
mechanism the host provides for machine-wide instructions: `AGENTS.md` is read
from the project, so without it the rules that hold on this machine are
invisible from a project that has no rules file of its own.

The global file is read **before** the project's own `AGENTS.md`, so a project
overrides it where the two disagree. It carries the portable half of this
repository's rules — the working method, the tool policy, and the reporting
discipline — and nothing that assumes a particular directory layout.

The `instructions` key in an opencode config file is the other mechanism. It
loads files, glob patterns, and HTTP(S) URLs after the discovered `AGENTS.md`
files. `AGENTS.md` remains the primary mechanism because it is discovered
automatically; `instructions` is for material outside the config directory or
shared from a URL.

## What `install.sh` links

The global layer is discovered from the filesystem rather than a list. Under
`config/opencode/` it links each top-level `*.json` file, the top-level
`AGENTS.md`, each directory inside `plugins/` **individually**, and every other
top-level directory whole (`commands/`, `skills/`, and anything added later).

Plugins are expanded one by one on purpose. Linking `plugins/` wholesale would
merge this repository's plugins into `~/.config/opencode/plugins/`, the same
place `opencode plugin add` installs community packages as real directories.
Linking each separately leaves those alone, and the existing check — skip when
the destination is already a symlink pointing into this checkout — never
matches a community plugin.

The practical consequence: **adding a plugin, agent, command, or skill under
`config/opencode/` needs no edit to `install.sh`.** Drop the file in and re-run
the installer. `case_ai_config_link_discovery` in `tests/run.sh` pins both the
discovery rule and the current set of shipped plugins.

## Slash commands

Global, available in every project:

    /new-ai <agent|skill|command>   scaffold one in the current project's .opencode/
    /shortcut-debt                  list deferred work as a ledger, and flag the
                                    deferrals that have no trigger to revisit them

`/new-ai` creates **project-level** files relative to the directory you are
standing in, because an agent scoped to one codebase does not belong in the
global layer. It writes a skeleton with valid frontmatter, then plans the real
content before filling it in.

`/shortcut-debt` reads and reports; it changes nothing. It greps the working
tree for `shortcut:` markers and the usual `TODO`/`FIXME`/`HACK`/`XXX` ones,
reads each hit to find the limit it names and the trigger that should retire
it, and reports one row per marker. A marker that names a limit but no trigger
is tagged `no-trigger` and sorted to the top: that is the deferral that
quietly becomes permanent. The `shortcut:` convention itself is written by the
`minimal-change` skill.

Project commands, typed in the opencode TUI:

    /validate         run scripts/check.sh and report the result
    /doctor           run scripts/doctor.sh (read-only diagnostics)
    /review-changes   review uncommitted changes via the reviewer subagent
    /new-module       plan a new alias/completion/plugin module

`/validate` and `/doctor` use shell blocks, which run when the command is
evaluated rather than through the agent's permission flow. They only ever run
this repository's own scripts.

The repository command is named `/review-changes` because opencode ships a
builtin `/review` accepting `[commit|branch|pr]`, so both stay available.

## Permissions

Project-scoped, in `.opencode/opencode.json`. Broad `allow` rules come first
because the last matching rule wins. The denies encode rules that would
otherwise only be prose in `AGENTS.md`:

- never run `sudo`, `curl`, or `wget` from an agent
- never run `install.sh`
- never edit `tmux/plugins/`, `vim/bundle/`, or `vim/autoload/pathogen.vim`
- never write `.env` files
- `git push` asks first

The `sudo`/`curl`/`wget` rules are repo-agnostic and the global **shell-guard**
plugin enforces them in every project, so these entries are defence in depth.

### Global policies

`config/opencode/opencode.json` carries the few file actions that must never
happen in any project:

- edit a `.env` file
- read or edit anything under `.ssh/`
- read or edit anything under `.aws/`

A policy is not a permission rule: it is binary, it never prompts, and it
tightens what permissions would otherwise allow. It is the file-tool
counterpart to **shell-guard**, which enforces the command rules in every
project. The pattern is a path glob against the tool resource, so
`read:*/.ssh/*` covers a key under any project or home directory.

Since v2.2.3 the action list also carries `mcp.use`, `skill.use` and
`plugin.use`, which deny an MCP server by its configured name, a skill by its
ID, and a plugin by its unversioned package name or path; and
`integration.connect`, which controls what `/connect` offers. None of them is
used here: the three MCP servers and the ten skills this layer ships are the
ones meant to run, and `opencode plugin add` is a supported way to install a
community plugin, so a blanket plugin deny would break it.

One consequence of the same release is worth recording, because it changes what
an old policy means. `integration.use` used to cover MCP servers, skills and
plugins through an `mcp:`, `skill:` or `plugin:` resource prefix, and it now
covers integrations only. This file has no `integration.use` statement, so
nothing here changes meaning — but a policy carried over from an older
machine would. Statements with those prefixes are still converted
automatically; a bare `integration.use` `*` now means "no integration at all",
including the free tier, and no longer blocks MCP servers, skills or plugins.

## Skills

Ten global working-method skills in `config/opencode/skills/`, one directory
each: `requirement-doc`, `design-review`, `test-scenario`, `deliverable-trace`,
`release-rollback`, `workspace-hygiene`, `tech-doc`, `minimal-change`,
`change-review`, and `doc-lookup`.

A skill is advertised to the model through its `description` and loaded on
relevance, so a method that only matters for some tasks costs nothing on the
others. It applies to whichever agent is already running.

A skill's frontmatter `name` is its **id**, and the id is the directory name:
`deliverable-trace`, not `Deliverable Trace`. The Agent Skills spec requires
the name to match the directory and to be lowercase-hyphenated, and opencode
also reads `~/.claude/skills/` and `~/.agents/skills/`, where other tools
validate it strictly. The id is what the model passes to the skill tool.

Two skills that could claim the same document are divided by an explicit
boundary rather than by a description that happens to differ. An **architecture
decision record** is `design-review`'s, because the alternatives and the
consequences are the point of recording it; a README, a runbook, and a how-to
guide are `tech-doc`'s.

`tech-doc` carries the documentation method: match the voice and frontmatter
of the document being edited, and verify every command, flag, and path before
writing it down. A plausible command that does not exist is the worst output
this can produce.

`minimal-change` and `change-review` are the two halves of one method.
`minimal-change` is the decision procedure: read the code the change touches,
then stop at the first rung of the ladder that fully works — does it need to
exist, is it already in this codebase, does the standard library do it, is it
an installed dependency, is it one line, otherwise the minimum that works. It
also names what is never cut, and the `shortcut:` marker for a deliberate
shortcut with a known limit. `change-review` is the same method turned
backwards: read the code a change touches rather than only the diff, find the
load the project actually has, and report the findings ranked, each with the
case that proves it.

They are separate skills because they apply at different moments — one before
the change, one after — and a skill is loaded on relevance, so a session that
is only writing code never pays for the review method.

`doc-lookup` is the method for a repository that works from documents rather
than from code: find the index first, search with the changelogs and archives
excluded, confirm the document is current before quoting it, read the section
rather than the file, and answer with a `path:line`. The failure it exists to
prevent is the confident wrong answer — a changelog entry written in the
present tense about a system that has since changed. It carries a
`reference/index-template.md` for building the map when the repository has
none.

A project that works from documents also wants a looser `tool_output` cap
than the global one: the global 16 KB truncates a long document before the
model has seen all of it, and the truncated result saves the full output to a
file the model then has to go and read. The override belongs in the project's
own `.opencode/opencode.json`, so the rest of the machine keeps the tighter
cap:

```jsonc
{
    "tool_output": { "max_lines": 2000, "max_bytes": 32768 }
}
```

**Documentation method is a skill rather than an agent.** An agent is a named
profile a session switches to — its own system prompt, model, and permissions
— and selecting one is a manual `/agent` step. That is the wrong shape for
editorial method: the content needs no identity, no separate model, and no
permissions of its own, and it is worth more applied to the session that
already holds the code being documented than re-explained in a fresh one.

A **subagent** is the other option, and it is not much better. A subagent runs
in a child session with fresh context, so the documentation task has to be
handed over with everything it needs spelled out, and the result handed back.
For a method that is mostly *how to phrase a sentence in the file already
open*, that is a worse fit than a skill, which is loaded into the session doing
the work.

## Agents

`config/opencode/agents/reviewer.md` is the global reviewer. It runs as a
subagent, denies `edit` and `shell`, and points at the `change-review` skill, so
a project can delegate a diff review without carrying the review reasoning in
the main context. A project agent with the same ID replaces it; this
repository's `.opencode/agents/reviewer.md` does exactly that and adds the local
checks.

An agent is the right shape only when the task needs its own context or its own
permissions. A method that changes how the current session writes — the
`tech-doc` and `minimal-change` skills, for example — stays a skill.

## Global settings

These live in `config/opencode/opencode.json` and apply in every project on any
machine this repository is installed on.

These settings target **opencode v2.6.0**, the release this machine runs. The
plugin API is beta and the config schema moves, so `package.json` pins
`@opencode/plugin` and `@opencode/theme` to the running opencode version and
`@opentui/core` and `@opentui/solid` to the exact `@opentui/core` version that
`@opencode/theme` depends on (0.9.18 as of v2.6.0). The plugins are
type-checked against those types, so a plugin that reaches for something the
host no longer has fails the check rather than the session. Bump all four together when opencode is upgraded, and
run `npm install` so the committed lockfile follows.

### `references`

`references` gives opencode named access to directories outside the current
project and advertises each through its `description`, so the agent knows _when_
to reach for it. Attach one in the client, then ask for what is needed.

The global block carries one reference — this repository:

```jsonc
{
    "$schema": "https://opencode.ai/config.json",
    "references": {
        "dotfiles": {
            "path": "~/.dotfiles",
            "description": "The global layer of this machine's dotfiles: AGENTS.md holds the rules that apply in every project, doc/ai.md the opencode configuration, and config/opencode the global plugins.",
        },
    },
}
```

It is there because a reference is something the agent reaches for, and the
rules that apply on every machine used to be invisible from a project that is
not this repository. The global `AGENTS.md` now carries the portable rules
into every project by itself; the reference is what carries the parts that
only this repository has — the layout, the validation commands, the gotchas
that are specific to these files.

A document corpus is a per-project fact — the right path for a requirements repo
is not the right path for a code repo — so a corpus belongs in the project that
owns it:

```jsonc
{
    "$schema": "https://opencode.ai/config.json",
    "references": {
        "specs": {
            "path": "./02_docs",
            "description": "Business knowledge base, glossary, and solution docs.",
        },
    },
}
```

Write a relative path as `./docs`, not `docs` — a bare value with no prefix is
read as a _Git repository_. An unresolvable reference is ignored without
warning, so confirm the path exists.

### `lsp`

`lsp` is `true`, which enables opencode's built-in language servers. **The key is
accepted but nothing runs behind it in v2.2.3.** The release carries the
configuration schema and the `lsp.updated` event, but no server manager: no
language server starts, and nothing is downloaded. Verified against the running
2.2.3 service — its plugin list holds 99 plugins and none of them is a language
server — and against the v2 configuration guide, which does not document `lsp`
at all. The documentation for the feature describes auto-installing a server on
first use and feeding its diagnostics back to the agent — behaviour that
belongs to a release that has not shipped.

The setting stays because it is inert, because it is the key a release with the
runtime would read, and because the servers it would start are chosen per
project rather than by this file. When it does take effect, a missing server is
downloaded on first use — `OPENCODE_DISABLE_LSP_DOWNLOAD=true` stops that.

For the same reason `AGENTS.md` remains the place where the agent is told how
to check its work: `bash -n` and `shellcheck -s bash` for Bash, and the
`tsc --noEmit` group for the plugins. Those run as ordinary tool calls, which
is what opencode's own documentation recommends over a language server.

### `tool_output`

`tool_output` caps how much of a tool's output reaches the model. The defaults
are 2000 lines and 51200 bytes; this repository lowers them to 1000 and 16384.

A 50 KB tool result is roughly twelve thousand tokens, and the compaction
settings keep fifteen thousand tokens of context — so one large read can fill
the budget on its own. Truncated output is saved to disk rather than dropped,
so the agent can still read the rest of it.

    "tool_output": {
        "max_lines": 1000,
        "max_bytes": 16384
    }

### `websearch`, `update`, `compaction`

`websearch.provider` is `random`, picking an available provider automatically
instead of leaving search unconfigured. `update` is `notify`, the default, stated
explicitly so a work machine does not silently auto-install a new release.

    "compaction": {
        "auto": true,
        "keep": { "tokens": 15000 },
        "buffer": 20000
    }

`keep.tokens` is the recent tail preserved verbatim when a summary happens; this
keeps the _recent detail_, while the **compaction-memory** plugin protects the
_original ask_. Raise it for long documentation sessions.

### `experimental`

One experimental switch is on:

    "experimental": {
        "todo": true
    }

`todo` gives the model the `todowrite` tool and draws the list in the session
and the sidebar.

Background compaction is no longer experimental. It is `compaction.background`,
on by default, so this config does not set it. It writes the summary ahead of
the threshold, so automatic compaction does not pause the session. That
complements **compaction-memory**, which keeps the original ask through the
summary. A summary written and never used still costs tokens.

Three other experimental keys are deliberately left unset:
`image_generate` (it only picks the default image model, and opencode chooses one
without it),
`location_idle_timeout` (the 60-minute default is already right for a machine
with one active project), and `media_blob` (this machine attaches no stored
image references).

### `formatter`

Enabled globally, with the built-in `prettier` entry overridden to run through
`npx`. It applies to **`.mdx` only**:

    "formatter": {
        "prettier": {
            "command": ["npx", "-y", "prettier", "--write", "$FILE"],
            "extensions": [".mdx"]
        }
    }

Overriding `command` and setting `extensions` explicitly is what makes this run
without a `package.json` in the target project, which a documentation or
requirements repository usually does not have.

**`.md` is deliberately excluded.** Prettier normalises Markdown tables
unconditionally and no flag turns it off: `--prose-wrap preserve`,
`--print-width 1`, and `--no-config` each left 88 lines changed in one test
table, while a project-local `.prettierignore` left 0. Requirement tables often
align columns with non-breaking spaces, which prettier converts to ordinary
spaces and reflows, so a customer-facing document comes back looking corrupted.
Because the formatter runs after every `write`/`edit`, an agent asked to fix one
typo in a table would silently restyle the whole file. A global config cannot
reach a project-local ignore file, which is why `.md` is dropped rather than
configured more narrowly.

Enable it per project where table normalisation is actually wanted, with
`"extensions": [".md"]`.

## TUI settings

`config/opencode/cli.json` holds the terminal-only settings — theme, tabs,
diffs, prompt, session — and is linked to `~/.config/opencode/cli.json`. It is
not `opencode.json`: opencode reads terminal preferences from this separate
file, and there is no project-local copy. Valid edits reload while the TUI is
running.

`tabs.mode` is the non-obvious one. It is `on` here, not the `auto` default,
because `auto` hides the session tab strip inside Herdr: Herdr is the terminal
workspace manager this TUI usually runs under, and opencode yields its own tabs
to the terminal's. Inside Herdr the strip then disappears with no error, which
reads as a feature that was removed. `on` keeps opencode's tabs in every
terminal, Herdr included. The keybinds are unaffected either way — `ctrl+tab`
and `alt+down` still switch sessions, and `tabs.layout` and `tabs.indicators`
still choose where and how the strip draws.

## Plugins

Eleven plugins in `config/opencode/plugins/`, all global. `loadout`,
`subagent-watch`, `provider-usage`, `context-detail`, `source-control` and
`tui-shortcuts` are CLI plugins that draw; `shell-guard`, `secret-guard`,
`tool-guard`, `subagent-guard` and `compaction-memory` are server plugins that
only change behaviour. The CLI ones still ship a server
entry: discovery needs `index.ts` beside `tui.tsx`, and it is what carries the
plugin id into the storage namespace.

Community packages are a separate mechanism: `opencode plugin add <pkg>`
installs into the same directory as real directories the installer leaves alone
(see [What `install.sh` links](#what-installsh-links)). Pin the version
(`opencode plugin add <pkg>@1.2.0`) so machines do not drift.

Discovery is by **flat sibling filenames**, not a `package.json` manifest: a
directory holding only `index.ts` loads fine as a server-only plugin, while one
with `index.ts` plus `tui.tsx` also gets a terminal half.

### `shell-guard` (server)

Denies `sudo`, `doas`, `su`, `curl`, `wget`, `apt`, `apt-get`, and `aptitude`
before the shell runs them, in every project, via the v2
`shell.hook("create.before")` hook. This replaces re-spelling `sudo *` as a
permission rule in each project config and rejects with a reason the model reads
instead of a silent permission prompt.

It matches **command position**, not substrings, by tokenising the command and
testing each command's command word. `grep -r curl src/` and `echo 'use curl
later'` are allowed; `echo hi && sudo rm -rf /` is not. Only the three package
entry points above are blocked, so `apt-cache`, `apt-mark` and `dpkg` still run —
reading package state is not the same act as changing the system.

It resolves rather than pattern-matches the ways a blocked word is normally
hidden, borrowing the approach from [cc-safety-net](https://github.com/kenryu42/cc-safety-net)
without adopting its shell parser. Peeling transparent wrappers (`env`, `nohup`,
`time`, `nice`, `timeout`, …) reaches the real command; shell keywords
and brace groups (`for …; do`, `if …; then`, `{ …; }`) are skipped; command
substitution (`` `sudo id` ``, `"$(sudo id)"`) and a shell's own script
(`bash -c 'sudo id'`) or `find -exec` predicate are recursed into. A heredoc body
is read as data, so writing a note that *mentions* `sudo` still works.

A substitution **in command position** is the command itself — the shell
substitutes before it resolves the command — so `$(echo sudo) id` runs `sudo`.
The word a substitution prints is therefore read and checked as a command word
of its own. Only the bodies whose output can be told off the text are read:
`echo`, `printf`, and `which`. `$(basename /usr/bin/sudo) id` is not, because
reading it would mean running it.

`xargs` is the wrapper that breaks the pattern: its operand is substituted rather
than named, so `xargs sudo id` is caught but **`xargs -I {} sudo id` is not** —
`{}` is read as the command and the real one is never reached. The same applies
to `xargs -I {} sh -c '…'`. This is the plugin's own stated limit, not an
oversight, but it is the case most likely to come up in practice.

**A second table reads arguments, not words.** A command word cannot tell
`git push` from `git push --force`, and blocking git outright would be useless,
so `destructiveReason` matches the invocation: a force push (`--force`, `-f`, or a
`+refspec`), `git reset --hard`, `git clean -f`, and `git branch -D`. The
comparison for force is exact, so `--force-with-lease` — the safe form — still
runs. `git -C <path> push` is read the same as the bare one, because a global
option would otherwise be the subcommand and every rule could be bypassed with a
flag. `rm -rf` is deliberately absent: telling a scratch directory from a checkout
needs the target path resolved against the shell's cwd, and a guard that guesses is
a guard that blocks `/tmp`.

It remains a guardrail, not a sandbox, because it reads text rather than
intercepting execution. `eval "$CMD"`, a wrapper it cannot resolve, a blocked
word held in a variable (`S=sudo; $S id`), and a substitution whose output
cannot be told (`$(basename /usr/bin/sudo) id`) all pass. Nesting stops at
depth 4. Treat a pass as "no obvious foot-gun", never as "proven safe". To
tighten or loosen the list, edit the `BLOCKED` map at the top of `index.ts`.

### `compaction-memory` (server)

Keeps a small per-session note — the original task and any files the user
attached — and re-injects it as system context on every compaction, so the
reason a session started survives summarisation. The **task** is captured on the
first prompt only and never rewritten, so a summary claiming the goal changed
cannot overwrite the original ask; the **file list** accumulates across prompts
instead, deduplicated and capped. State lives in durable plugin storage keyed by
session and is pruned lazily after 14 days. Because that storage is durable and
shared across plugin versions, the note is re-validated on read rather than
trusted: a `files` that is not an array is replaced with an empty list and a note
with no task is dropped, so a note written by an older version is rendered
degraded rather than throwing mid-compaction.

`event.result` is left unset, so this is not a custom summariser — opencode
performs the compaction and this plugin only shapes what the summariser reads.

It also warns the agent **once per compaction, after the fact**. The trigger is
the count of `compaction` markers already in `event.messages` — a fact — rather
than a token estimate, which would be a guess about a number the hook is not
given. Once a transcript has demonstrably been summarised, the agent is told
that anything it decided but did not write down is gone, and to write decisions
into the transcript as it goes. The warning is a session instruction entry under
`dotfiles.compaction-notice`, not a part pushed into `event.system`: a part that
exists for one model call changes the start of the request twice, and a provider
re-bills the whole context for that. The warning map is capped at 16 sessions and
lost on restart, so the entry is compared before it is put and an identical value
is never published again.

**The note is delivered as a session instruction entry.** Since v2.2.0 a plugin
can attach keyed session instructions with `ctx.session.instructions.entry.*`:
the entry survives compaction and reverts, it does not bust the prompt cache,
and it does not start an extra model turn. That is the host's own answer to
"keep a note across a compaction", so the note is published under
`dotfiles.session-memory` on the prompt that captures it — and republished only
when the note changes, because an update per prompt is exactly the cost the
mechanism exists to avoid.

**The compaction hook is now the fallback, not the route.** It still puts the
note in `event.system`, which is what hands it to the summariser, but only when
the entry is not there. The entry is the delivery; the hook covers the case the
documented behaviour does not: if the host dropped the entry, the old route is
what keeps the original ask from being summarised away. A list that cannot be
read counts as "not there", because the fallback is additive — being wrong
towards it costs a duplicate, and being wrong the other way loses the ask.

### `subagent-watch` (CLI)

A **Subagents** section in `sidebar.content`: one row per *running* subagent of
the session on screen, and clicking a row focuses that subagent. A second
section, **Shells**, lists the background shells still running under the
session.

opencode's own subagent list lives in the composer, behind a keybind, and
disappears the moment you act on it. Delegated work is the one thing the
transcript cannot show — a subagent runs as a session of its own, so its
messages never appear in the one on screen and a long-running one looks exactly
like a hang. This puts the list in permanent chrome instead.

**The shells are the same problem one level down.** A subagent that starts a
long build and returns leaves that build running, and from the transcript it is
as invisible as the subagent was. The list comes from `data.shell.list()`,
filtered to `status: "running"` — the host keeps exited shells around long after
the fact, and they are history the same way a finished subagent is. Each row is
the command and how long it has been going; the rows are not clickable, because
a shell is not a session and there is nothing to open.

**A subagent that stops is announced once.** The plugin keeps the set of ids
that were running and diffs it on each render, so a row going quiet produces one
toast and one attention event with the host's own `subagent_done` sound, rather
than a notification per repaint. The session is part of that state: a session
switch replaces the tree wholesale, and without it every id would look finished
at once.

**Only running subagents are listed.** A finished one is history, already readable
in the session list; keeping it here pushed the live rows down the sidebar and
left the section full of rows that never changed again. The section therefore
shrinks back to nothing as the work it reports completes. Newest is on top, so the
one just delegated is the one you have not read.

The filter is applied to the rows, not to the walk: a running subagent whose
parent has finished is still listed, because dropping the subtree under a stopped
parent would hide work that is genuinely in flight.

Each row is **two lines**: the head carries a spinner frame, the agent and the age
(`⠸ general 5m`), and the body carries the task one step in, under the agent name.
Split rather than truncated into one line because a single line spends its budget
on the title, which is the one field you do not scan for. A row with no title is
one line.

The spinner turns because the plugin repaints on a 120 ms tick while a row is on
screen: a running subagent can be quiet for minutes, and no store change would
otherwise arrive to advance the glyph. The frame is derived from the clock rather
than counted, so a coalesced repaint skips a frame instead of desyncing from real
time. Depth 1 draws flush with the section header's marker, so the spinner reads
as that row's bullet and nesting is what adds indentation.

**The tick is the host's shared animation clock**, `renderer.onAnimationTick`.
OpenTUI 0.8 runs every animation on one clock, so each frame carries every
subscriber's tick instead of one timer per panel asking for its own repaint.
A host older than 0.8 has no such method, and these plugins are global — they
load on every machine this repository is installed on — so the clock falls back
to an interval at the same rate. The choice is one function, `subscribeClock`,
and it takes the renderer as an argument so a test can drive both paths.

The spinner is the one cell of the row that says it is live, so it is drawn in
opencode's own loading colour — the one a running tab is drawn in
(`theme.hue.interactive[200]`) — rather than in the row's colour. It is a span
inside the row's single text, not a text of its own, because a clickable row has
to stay one box holding one text for the whole line to be one target.

Line width is the one place this plugin depends on a host constant. The sidebar
is a fixed 42-column box with 2 columns of padding either side, and the box that
carries the `sidebar.content` slot adds one more on the right, so a line gets 37.
That is not exposed to the slot — its input carries only `sessionID` — so
`panel.ts` holds it as `WIDTH`, and a test pins the arithmetic. It is a
preference rather than a correctness requirement because the text elements are
given `wrapMode="none"`: a stale constant costs the ellipsis, where wrapping
would turn every two-line row into three and push the section off the bottom.

What is listed is the subtree *below* the session on screen, linked on
`parentID`. opencode's own list is `family(sessionID)` minus the session, which
only holds while the session is the root of its family — once you have clicked
into a subagent, the same subtraction reports the *parent* as a child. Linking
instead stays correct at any depth. It therefore draws nothing inside a subagent
that has none, which is also why there is no sibling view to hop back out with.

Things the implementation is explicit about:

- **Nothing is drawn when there are no subagents.** A permanent `Subagents (0)`
  row teaches the eye to skip the section, which is the opposite of what it is
  for — the same reasoning provider-usage uses for a section with nothing to
  say.
- **`session.status()` returns a status *name*** (`"running"` / `"idle"`), not
  the status object the server's `session.status` event carries. Reading `.type`
  off a string yields `undefined`, indistinguishable from "no status", so both
  shapes are accepted. An absent status yields `""` rather than throwing: a
  `TypeError` raised in this read is thrown from inside the render loop and takes
  the whole sidebar down, not just this section.
- **The sync window is bounded at 64 keys**, evicting oldest-first. A set that
  only grew would hold one key per session ever opened; a single-slot cache would
  re-sync on every switch. A key is removed on rejection, so a failed sync is
  retried by a later render rather than costing that session its list for the
  life of the TUI.
- **Two mechanisms populate the family map**, and only one is this plugin's job.
  The store re-families on its own when a session is created under another, which
  is how a subagent delegated after this plugin looked still appears;
  `sync(id, { children: true })` pulls the children of a session the store has not
  otherwise fetched, which is the cold-start case. The second argument is not in
  the published docs and is verified against v2.0.28; it is still absent from
  the v2.2.3 types, so the plugin keeps widening the signature itself — if a
  future host ignores it, the failure is a thinner list rather than an empty
  one.
- **The caller does not read the store inside the sort comparator.** The walk is
  one pass to link `parentID`, one to read each sort key, one to describe each
  row; a comparator calling `session.get()` would add ~2n·log2(n) reads per
  repaint. A test counts the reads rather than timing them, so it pins the
  property instead of the machine.

Clicking calls `context.ui.router.navigate({ type: "session", sessionID })`,
which is what opencode's own subagent row calls and what its tab layer calls
under the hood, so it both switches session and focuses the tab when session tabs
are enabled. The action is on `onMouseUp` and `onMouseDown` only stops
propagation; the release counts only when it lands on the row that was pressed,
so a press-and-drag-away cancels instead of opening a session you did not click.


### `secret-guard` (server)

Keeps credentials out of the model's view. When a tool result contains a
secret, the value is replaced with `<masked>` before the result is recorded.

**After the tool, not at the display.** `tool.hook("execute.after")` runs before
the result is written to the transcript, so what is masked is what the
transcript holds — not just what the terminal draws. That distinction is the
whole point: compaction, revert, fork and export all read the stored message, so
a render-time filter would hide the value on screen and hand it back a turn
later.

Two kinds of rule, and the difference is the design:

- **The whole output is a secret.** A secret manager read, a credential file, or
  an echo of a token variable. Nothing about the content is trusted, so none of
  it is passed on. This is what catches a secret whose shape is unremarkable — a
  hostname, an address, a password like `hunter2` — because the rule names the
  *command* and never has to understand the value. The table is
  `aws secretsmanager`/`ssm`/`sts`/`configure get`, `gcloud secrets`,
  `az keyvault`, `vault kv`, `op read`, `pass show`, `kubectl get secret`, the
  credential files under `~/.aws`, `~/.ssh`, `~/.docker`, `~/.config/gh` and the
  like, plus any command that expands `$GITHUB_TOKEN` or runs
  `printenv GITHUB_TOKEN`.
- **The output merely contains one.** Ordinary text, so only the matching span is
  replaced and the structure survives: a private key block, an AWS access key ID,
  a JWT, an `Authorization:` header, a `NAME=value` whose name promises a secret,
  a password inside a URL.

**An address on its own is not masked**, and that is deliberate. Masking every
host and IP would break the ordinary work of reading a log to find out why a
connection failed — a worse trade than the leak it would prevent. The secrets
that contain an address are covered by the command rules, which do not need to
recognise the content at all.

A name is read as *words*, not as a substring: `GITHUB_TOKEN` says secret,
`TOKENIZERS` does not. A value is only masked when it is long enough to be one,
so `DEBUG_TOKEN=false` stays readable.

The masked text says what happened and what to do instead, because an agent
handed a bare `<masked>` retries the call — the loop **tool-guard** exists to
catch.

What it is not: a sandbox. It reads text, and text it does not recognise passes.
A secret already in the transcript before it loaded, one the user pastes into the
prompt, one printed by a `background` shell (that output arrives on a separate
path), or one hidden in a tool's `metadata` are all outside it. Treat a pass as
"no credential shape I know".

Rules live in `secret-guard/mask.ts`, which takes a string and returns a string;
every table is a plain list, so adding a command or a pattern is a one-line edit
and a test.

### `check-watch` (CLI)

A **Check** section in the sidebar: the result of this repository's own
`scripts/check.sh`, run as a background shell and kept current as files change.

The suite is what this repository is for, and until now it was reachable only by
asking an agent to run it. A badge turns a thirty-second script into a fact one
can glance at, and a red one is the difference between noticing a regression in
the file that caused it and noticing it at commit time.

It draws **only where `scripts/check.sh` exists**, tested with `existsSync` and
cached per directory. This plugin is global, and a badge for a script a project
does not have would be a permanent failure.

The run is a shell, not a tool call: it needs no turn and leaves no trace in the
transcript. Progress is read by polling that shell record and **the exit code is
the verdict** — a `killed` or `timeout` status is a failure even when the exit
code is 0, because the suite did not finish.

Cost is bounded on purpose. A burst of saves is coalesced by a three-second
debounce, two runs are never closer than twenty seconds, and a run in flight
blocks another; two suites at once would fight over the same working tree. A
click on the row runs it immediately, which is also how a project with no changes
gets its first run.

### `tool-guard` (server)

Notices when the agent is repeating a failing tool call, and says so once by
refusing the next call that would continue the loop. A tool that fails does not
end a run: the model sees the error, retries, sees it again. That loop fills the
transcript with near-identical errors while nothing raises, so it is invisible
from outside.

**The refusal is a thrown error from `execute.before`, not system text.** That is
the route cc-safety-net takes, and it is the one that keeps the prompt cache: the
error is a tool result at the end of the transcript, so nothing before it
changes. An earlier version pushed a part into `event.system` for a single model
call; the request then began differently on that call and again on the next, and
a provider re-bills the whole context when the start of a request changes. The
error says the call did not run, so it is not read as the tool breaking.

It fires only on a *streak*: the same tool, the same normalised error (digits
collapsed, so a changing exit code or line number is still one error), three
times running with no success of that tool in between. Three different errors is
exploration, and is left alone. A success from the same tool clears the streak.

It refuses **once**, not for good. The environment may have changed since the
failures — a package installed, a file fixed — and a guard that kept blocking the
identical call would remove the retry that recovers. Only a call that would
continue the loop is refused: a failure streak stops the tool that failed, and
other tools run. The refusal is announced once per distinct loop, and again only
if that loop grows by another three.

**Its state is bounded, which is the whole design constraint.** The removed
`tokens` plugin leaked a per-session map fed by global server events. This one
tracks at most 16 sessions (least recently used evicted) and at most 8 failures
each, and a read never creates an entry — otherwise every model call for a
session it has nothing to say about would grow the map. A test asserts the
retained count under a flood of 5,000 sessions.

**The loop that never fails is caught too**, and it is the quieter one: the same
tool, the same input, the same result, three times running. Nothing raises, the
transcript fills with identical answers, and from outside it looks like work.
Both the input and the result are hashed into the run key, so "the same answer to
the same question" is one comparison — and the store holds no transcript, which
also means it holds nothing a masked secret could come back from. The
refusal follows the same rule as a failure streak: once per run, and again
only when it doubles. It stops only that exact input; a different input is a
different question and runs.

What it does not detect: a loop that keeps making *different* calls without
progress (only an identical call is a signal here, because a heuristic over
dissimilar calls would fire on every honest exploration), and a stall with no
tool calls at all. Both need a progress signal the agent does not currently emit.

### `subagent-guard` (server)

Refuses to resume a subagent child session that has been idle for more than 30
minutes, or whose context holds more than 400k tokens. `subagent` accepts a `sessionID` to continue a child, which is right
while the child is still working on the same task: its context is already built
and a warm provider cache makes the replay cheap. Once the cache has expired,
that same replay is a full input bill — the burst this guard removes. The age is
not visible in the tool's input, so a guideline alone cannot enforce it.

The decision is pure and exported (`staleAge`), and the hook only reads the
session record. A child whose `busy` time is later than its `idle` time is
running, so a resume joins it instead of replaying it. A session the guard cannot
read is left to the tool rather than blocked, because a guard that fails closed
would break subagents whenever the session store hiccups.

The refusal is a thrown error from `execute.before`, the same cache-safe route
`tool-guard` takes, and it says the call did not run. Both limits are
constants in a marked block at the top of `index.ts`: `MAX_IDLE_MS` and
`MAX_CONTEXT_TOKENS`. Lowering either trades more fresh children for fewer
old-context replays.

The size is the token total of the child's last model step (`oversize`), read
from `session.context`, so it is the context the model last saw and not the
session's cumulative spend. A running child is never refused for size, and a
child whose context cannot be read or has no measured step is left to the tool.

### `loadout` (CLI)

The **loadout** is what opencode has loaded at the current location: agents,
slash commands, and skills, as a full report in the **session panel**. MCP
servers are deliberately absent: opencode already shows those itself.

It is opened three ways, all the same action: the **≡ loadout** button in the
prompt footer, `ctrl+alt+i`, and the command palette. `escape` closes it, and
only while it is open: the close binding lives in its own keymap layer, gated on
`ui.panel.current()`. That gate is not tidiness — `escape` is the host's
`session.interrupt`, so a layer that bound it unconditionally would take the
interrupt away from every turn. Disabled, the binding does not exist and the key
is the host's again.

The footer button sits beside the two `tui-shortcuts` labels and is built the
same way — `after`, not `append`, one box holding one text, muted at rest and
lit under the pointer. It says "loadout" rather than naming the lists
underneath because the report is exactly the kit this project has loaded, and
name plus glyph fits a footer where "open inspector" did not.

**The glyph is the warning.** It is `≡` while the drift scan finds nothing and
`!` the moment it finds something, drawn in the warning colour while the word
keeps the button's own. That is why the scan runs in the footer as well as in
the report: a problem visible only once you have opened the report is not a
warning. The scan is cached per directory for 30 seconds, so the footer's
frequent repaints do not walk the filesystem each time. Both glyphs are plain
characters every monospace font carries; the gear and warning sign this used to
draw are missing from the font some terminals fall back to, which left a tofu
box in the footer on those machines.

**There is no sidebar section**, and that is the change from how this started.
The sidebar is for what changes while you work: a running subagent, a draining
quota. A list of loaded agents changes only when a plugin or a command is added,
so a permanent section spent the most expensive space in the TUI on a list that
is read once. The full panel is the whole surface.

The report draws every section expanded, with each entry's description and the
count per section, because it was opened on purpose and `(0)` is the answer to
"did my skill load?". The body scrolls in the panel -- the title and the close
row stay fixed above it -- because a project with enough agents and skills
outgrows the screen, and clipping the tail is not an answer to "is it there?".
Its **Plugins** section carries the two failures that are
otherwise silent, and carries no count — it counts problems, so `(0)` there
would read as "no plugins":

- a plugin symlink whose target no longer exists — opencode still walks the
  directory it lives in, so a plugin deleted from this repository left a dangling
  `~/.config/opencode/plugins/<name>` behind until install.sh learned to prune it
- a plugin directory with no sibling `index.ts` or `tui.tsx`, which the
  discovery rule skips *without a message*

Those used to be a sidebar block drawn only when something was wrong, which
announced itself without being asked for. Moving the report to the panel means
they are found by opening the loadout rather than by glancing at the sidebar;
that is the cost of removing the section, and it is why the report always draws
them rather than only on failure.

The scan reads the filesystem (`loadout/drift.ts`) rather than
`ctx.client.plugin.list()`, because the reported list says what loaded, not what
was meant to — a silently-skipped plugin is invisible in it. It is cached per
project directory for 30 seconds, so it does not re-walk on every repaint while
still noticing a link that broke after the report was first opened. A symlink's
target is resolved against the directory the link sits in, so a relative link is
judged by the file it actually points at.

The report's content lives in `loadout/panel.ts`, so the JSX only lays out:
which registry entries are listed, how agents group by mode, what each section
counts, and what the report says are all testable without a terminal.

The location is resolved per render from the session on screen, and `sync()` is
issued when it changes, so switching project or worktree repoints the report
rather than leaving it listing whatever was loaded at startup.

Plugin-authoring constraints worth knowing before editing the TUI plugin: no
comment may sit inside a JSX expression (opencode's transform compiles one into
a text node and OpenTUI rejects the region with `Orphan text error`), and click
targets act on pointer release rather than pointer press.

### `provider-usage` (CLI)

A **Provider Usage** section in `sidebar.content` showing what is left of each provider
plan this machine is connected to, as a percentage per quota window with the
reset countdown beside it — or, for a pay-as-you-go account, a money balance —
refetched on a timer and on a click of the **⟳ refresh** row. It reads the key
from opencode's own credential store (`client.credential.list()`), so there is
no second copy on disk.

While a fetch is in flight the refresh row shows a spinner frame instead of the
**⟳**, and that frame carries opencode's loading colour — the one a running tab
is drawn in (`theme.hue.interactive[200]`) — so the row reads as busy without
the word beside it having to be read. The idle **⟳** is an action glyph rather
than a loading indicator, so it keeps the body's colour.

**Only connected providers are shown.** The adapter registry is a superset;
the drawn set is its intersection with opencode's connected accounts, so a
provider with no active key is left out rather than drawn as "not connected".

**A window that runs low is announced, not only drawn.** The panel is read only
if you look at it, and the point of the numbers is to know before a request
fails, so a crossing raises a toast and an attention event instead of waiting to
be noticed. The thresholds are the same two the bar's tone uses — 30% and 15%,
with the provider's own `exhausted` status outranking both — named once so the
colour and the alert can never disagree about what "low" means. A window is
announced when it first falls below a threshold and again when it falls to a
worse one; a reading that has not moved says nothing, and a window that recovers
is forgotten so the next dip announces again. That re-arming is what a plan that
refills every few hours needs, and it is the case a plain "announce once" gets
wrong.

Provider knowledge is isolated in `provider-usage/providers.ts`, the only file
that names a provider — adding one is an edit there alone. Each adapter declares
a path, a parser, and the **hosts it may be called on**, not a full URL: the
path is appended to a host the adapter vouches for, so a region variant
(`api.minimax.io` vs `api.minimaxi.com`) needs no second declaration. Two
response shapes are supported — `windows` (percent per window) and `credit` (a
money balance):

- **MiniMax Coding Plan** — `GET {origin}/v1/token_plan/remains`, which reports
  the percent *remaining* and answers HTTP 200 even for a rejected key, so
  `base_resp.status_code` is the real success signal
- **OpenCode Go** — `GET {origin}/zen/go/v1/usage`, whose `zen/` path is URL
  namespacing for the Go ("lite") plan; it reports the percent *used*, so the
  panel subtracts it
- **DeepSeek** — `GET {origin}/user/balance`, a prepaid balance rather than a
  window
- **OpenRouter** — `GET {origin}/api/v1/credits`, whose `total_credits` and
  `total_usage` are subtracted to give the remaining account credit

**The host is not taken on trust from opencode.** The panel sends the
provider's *raw* credential to whatever host it ends up calling, and
`settings.baseURL` is project configuration: a repository's own `opencode.json`
can set it, and a repository is not trusted the way a provider is. A base URL
whose host is not on the adapter's list is refused, the request falls back to
the adapter's own origin, and the row shows the failure — the key is never
handed to a host nobody checked. Plain `http` is refused for the same reason.

There is **no universal usage endpoint** in opencode or models.dev to pull from:
those carry models, pricing, and context limits, not per-provider billing, and
each provider's quota API is its own. Only the credential store and the base
URL are inherited; the path, the hosts, and the parser are declared per
provider.

Every route is first-party but not stable API surface, so each field is read
defensively and a window that does not decode is skipped rather than allowed to
fail the panel; a connected provider whose fetch fails is drawn with the reason.
The presentation and freshness policy live in `provider-usage/panel.ts`, so
`tests/plugin-usage.test.mjs` exercises them without a live service.

A provider's answer is read with a cap and drawn through a sanitiser: the body
is abandoned past a megabyte, and control characters are stripped from the text
that reaches the sidebar, because a response is not trusted the way a provider
is.

`.opencode/skills/opencode-plugin-dev/` is the opencode v2 plugin development
guide, including which builtin plugins already exist. It stays project-scoped
with the rest of this repository's opencode configuration.

### `source-control` (CLI)

A **Source Control** section in `sidebar.content`: the git branch and changed
files of the current directory and of every git repository one level below it,
with a full-screen view behind a click or `Open source control` in the palette.

The sidebar reads at a glance. With one repository — the location itself — the
section header carries the branch and the files hang directly beneath it; there
is no `.` label, because the section is already titled and the location is where
opencode runs. With several, each repository gets a row marked `•` and its own
fold, so the ones being worked in can stay open. A nested repository is dropped
from its parent's change list: the parent reports it as an untracked directory,
but it is a row of its own and a change you cannot act on there is noise.

The full-screen view, opened on a click or from the palette, shows the header,
an action bar (**Commit**, **Pull**, **Push**, **Fetch**, **Refresh**), the file
list, and the selected file's diff. `Escape` closes it, and only while it is the
open panel — Escape is the host's `session.interrupt`, so the binding is gated
on `ui.panel.current()` the way loadout's is.

**Why git and not opencode's Vcs domain.** The domain answers status, diff,
branches and info for the location's own repository only, and it has no commit,
pull, or push. This plugin spans several repositories and does all three, so
`git.ts` is the single place that spawns a process and the only file that names
a git subcommand.

**The view draws with the host's own renderables.** The full-screen view is a
list on the left and the selected file on the right, and the right pane is not
written here:

- a patch is `<diff view="split">`, which owns the two columns, the gutters, the
  hunk folding and the syntax colours;
- an entirely new file is `<code>`, the same highlighter the file preview uses;
- both sit in a `<scrollbox>`, so a long file scrolls rather than being clipped.

Colours come from `generateSyntax(context.theme)`, opencode's own theme-to-tree-
sitter mapping, so a diff is highlighted in the palette the rest of the TUI uses.
The language is `filetypeOf`, a small extension table, because the renderer's own
resolver lives in a module the tests cannot load under plain node.

**New versus edited is decided per group, not per file.** An `AM` file has no old
side under *Staged Changes* (so the whole file is shown) and the index as its old
side under *Changes* (so it is an ordinary two-column diff). Judging from the
file alone read `AM` as new in both groups.

**Opening a file lands on the first hunk**, not on the top of the file, and
`‹ prev` / `next ›` step through the rest — wrapping, because a diff is a short
list you cycle rather than a document with an end.

**Why it is cheap.** There is no clock: the section is not animated, so nothing
wakes the process when nothing changed. Refresh is event-driven and debounced
(400 ms), collapsing a burst of edits into one `git status` per repository.
Discovery is a `stat` on `.git` per candidate directory and shells out not at
all. One refresh supersedes the in-flight one, so a slow repository cannot pile
work up behind a fast one. Writes are serialised per repository root — two
concurrent git writes to one index is how an index gets corrupted. Diffs are
capped at 400 KB, and a remote URL's credentials are redacted from anything
shown on screen.

`tests/plugin-source-control.test.mjs` pins the `--porcelain=v2 -z` parser
against real git output: renames with their original path, paths containing
spaces, the branch/upstream/ahead-behind headers, and the parent's untracked
sibling-directory entry.

### `tui-shortcuts` (CLI)

Clickable shortcuts in the prompt footer: the agent opens the agent dialog, the
model opens the model dialog. Named for the surface rather than for the two things
it currently carries, so the next shortcut belongs here instead of in a new plugin.

opencode draws those names itself and a plugin cannot make host-rendered text
clickable — it can only fill the regions it is given. So the footer gains two
shortcuts of its own beside those readouts, rather than the existing names becoming
buttons, and each names **the action it performs** — `◆ switch agent` and
`◇ switch model` — instead of repeating a value the host already draws. Both are
registered on `prompt.footer.status`.

The agent shortcut is **drawn only when the project has more than one primary
agent**. With one destination (or none) there is nothing to switch to, so the
registry is read per render from the session's location — including `mode: "all"`
agents and excluding subagents and hidden entries — and the shortcut renders
nothing until a choice exists. An unsynced registry keeps it visible rather than
hiding a working action on a slow or failed request.

The placement is **`after`, not `append`**. The host's child inside that region is
a box with `flexGrow: 1`, and while a turn runs it draws a second one holding the
spinner and the interrupt hint; appending lands inside that boundary, after the
greedy child, so a shortcut there collapses to zero width for the whole of a turn
and only returns once idle. `after` makes it a sibling of the status box, where
the greedy child cannot reach it.

Each shortcut **dispatches opencode's own command** — `agent.list` and
`model.list`, the `<leader>a` and `<leader>m` commands — instead of opening a
picker built here. A local picker would have to reproduce search, favourites,
variants, and provider grouping, and would drift from them the first time the host
changed. Dispatch is also what opencode's own clickable footer rows do.

They are **two separate contributions, not one row of two boxes**: the verified
layout finding here is that a clickable row has to be one box holding one text,
and a second box beside it either stacks or needs a nesting level that stops the
region painting. The host composes that footer from several contributions already,
so two contributions is the shape it handles. Registration order is display order,
so the agent is registered first.

**The same two actions are also keymap commands.** `ctrl+alt+a` and `ctrl+alt+m`
open the same dialogs, and both appear in the command palette — the point being
that a clickable label is discoverable only if you know it is there, and a leader
sequence is two keys and a timeout where a direct binding is one. The bindings sit
in `ctrl+alt+<letter>`, the range the host uses for navigation and never for text
input, so neither can swallow a character someone meant to type. Each command
still dispatches the host's command rather than opening a picker of its own, for
the reason above, and the host owns conflict resolution between layers — which is
the part this plugin could never do for itself.

Each shortcut is **muted at rest and lights up under the pointer** (`onMouseOver` /
`onMouseOut`), the pair opencode's own secondary action uses: muted so the footer
still reads as chrome, the body colour on hover so the label reads as a target.

Naming the action rather than the value is the design, not a limitation worked
around. The model *could* be read the way the host reads it —
`context.ui.model.current()` — but the agent could not, and a footer where one
shortcut tracks and the other goes stale is worse than one where neither claims to.
The plugin context exposes `ui.model` and **no `ui.agent`** — the `ui` keys
are `dialog`, `toast`, `format`, `router`, `panel`, `tabs`, `model` and `slot`,
verified against the v2.2.3 plugin types — the live selection lives in the
host's local store, and the `session.agent.selected` event arrives when opencode
*applies* a switch rather than when you cycle one. A caption that cannot be
wrong is worth more than a second copy of a name that can.

### `context-detail` (CLI)

A **Token Usage** panel in `sidebar.content`, under opencode's own Context
section: the session's cumulative tokens by kind, with the two rates that make
them readable at a glance.

opencode's built-in `opencode.sidebar.context` plugin draws the context window
as it stands — the last step's total, the percentage of the model's window, and
the spend. This panel is the other reading: the session's own cumulative
totals, which only grow, so a number that moved between two glances means
another step ran rather than another step's shape changed. It lists `Input`,
`Output`, `Reasoning`, `Cache read`, `Cache write`, plus **Cache rate** (the
share of prompt tokens read back from the cache) and **Generation speed**
(output plus reasoning tokens over the streaming window, for the latest step
that streamed — a rate cannot be cumulative).

`Cache write` sitting at 0 for a whole session is not a bug: a provider with
implicit caching reports its hits in `Cache read` and never reports the writes.
Only a provider with explicit prompt caching — Anthropic's
`cache_creation_input_tokens` — fills that row.

The layout is Kilo Code's token panel: a bold, collapsible `Token Usage`
heading, then one label per row with its value flush right, so the numbers read
down one column. It starts **collapsed** — the host's section above already
answers "how full is the window" — and the expanded state is persisted. Cost is
deliberately absent: the built-in section already draws the spend, and a second
dollar figure beside it could only disagree with it.

**The host's section is left where it is.** A plugin cannot insert into it: the
sidebar's content slot takes contributions in plugin enable order, so the only
way to sit directly under the built-in section would be to take over its plugin
id and redraw it — and a copy of the host's rows is a copy that can drift from
them. This panel therefore appends to the same slot and sorts first among this
repository's panels, so it lands as close under the built-in sections as the
slot allows.

**The totals are the host's own.** They are read from the session record
(`context.data.session.get`), not summed from messages, so they are the number
opencode itself reports. The speed is the one thing derived here, because the
record carries no rate: it is `(output + reasoning) / (streamed - created)`
over the latest message that streamed, pinned by
`tests/plugin-context-detail.test.mjs`.

## Shell integration

`worktree.directory` is `.lane/trees`, so `opencode` worktrees land inside the
checkout and are gitignored. Start one with `/worktree`.

In tmux, `M-o` opens opencode in a popup on the current directory. The binding
is guarded, so it reports that opencode is missing rather than opening a dead
pane.

Aliases in `bash/aliases/enable/ai.aliases.bash`, all gated on the executable
existing:

    ai / aim / aic / ais     opencode, mini, continue, service status
    air                      opencode run (one-shot)
    ghp ghpv ghpc ghd        GitHub CLI pull requests
    ghi ghiv                 GitHub CLI issues
    ghrun ghrwl ghrw         GitHub CLI actions runs
    ghsr                     GitHub CLI search
    glmr glmrv glmrd         GitLab CLI merge requests
    asg                      ast-grep
    difftc                   difftastic
    shfmtv shfmtw            shfmt diff / write
    dcheck dcheckfast        scripts/check.sh
    ddoctor                  scripts/doctor.sh

`bash/aliases/enable/git.aliases.bash` defines `gh` as "cd to the Git root", and
bash expands aliases only in the first word, so `gh pr list` would expand to
`cd "$(git rev-parse --show-toplevel)" pr list` and fail. That alias is kept for
muscle memory and every GitHub CLI alias routes through `command gh`; the
Git-root behaviour is also `gtop`. `gl` is taken by `git log`, so `glab` keeps
its full name.

## Optional tools

`.kilo/suggest-tools.sh` prints, without installing anything, what the AI
toolchain is missing, with upstream install links for `glab`, difftastic, nvm
(Node.js LTS when `npx` is absent), and `npm install -g @ast-grep/cli`:

    bash .kilo/suggest-tools.sh

`npx` runs the `prettier` formatter that `opencode.json` sets for `.mdx` files,
and Kilo's `sequential-thinking` server. opencode no longer installs that
server: it only echoed the model's own reasoning back, and its schema and
thoughts cost tokens on every request. See `AGENTS.md` for the toolchain
policy — verify before using, suggest but never install, and never
`sudo npm install -g`.

## Gotchas

- An interactive alias is not an executable. After `sudo apt install fd-find`
  the binary is `fdfind`, not `fd`. `scripts/doctor.sh` reports this. Same for
  `bat`/`batcat`.
- Verify `ast-grep`, not `sg`. On Ubuntu `sg` can be an unrelated system
  command, so the alias is `asg`.
- `instructions` in an opencode config file **is** loaded, after the discovered
  `AGENTS.md` files and in the order the array lists them. The v2 instructions
  guide documents it and the running service carries the
  `opencode.config.instruction` plugin that reads it. The note that used to say
  otherwise was true of an older release. `AGENTS.md` stays the primary
  mechanism because it is discovered automatically.
- Do not mix the two MCP config shapes. Under `mcp`, the servers object is
  either `{ "servers": { ... } }` or a flat `{ "name": { ... } }`; if any flat
  key is present the nested `servers` object is silently ignored. This
  repository uses `servers`, which is what opencode v2.2.3 loads.
- Since v2.2.6 an MCP server accepts `"pool": true`, which shares one
  connection across projects with the same setup. It is set on the remote
  `context7` and `gh_grep` servers, the only two MCP servers opencode runs.
- A plugin that fails to load can print nothing at all. Check positively with
  `opencode api get /api/plugin`, which lists every plugin with its source and
  `active` status. It resolves against the service's location, which is not
  necessarily the directory you launched from.

## Claude Code

`install.sh` also links a Claude Code global layer when `claude` is on `PATH`.
It is the one exception to the naming rule: Claude Code reads `~/.claude/`,
not `~/.config/claude/`, so `config/claude/` maps onto `~/.claude/`.

    config/claude/CLAUDE.md                ~/.claude/CLAUDE.md; imports
                                           config/opencode/AGENTS.md, so both
                                           tools read one rules file
    config/claude/settings.json            ~/.claude/settings.json: theme,
                                           voice dictation (hold to talk),
                                           permissions.deny, the autoMode
                                           classifier rules, and the
                                           cc-safety-net plugin
    config/claude/statusline-command.sh    ~/.claude/statusline-command.sh: time,
                                           host, directory, branch, model, and
                                           context use; needs jq and a
                                           Powerline font
    config/claude/agents/reviewer.md       the read-only reviewer, restricted
                                           with tools: Read, Grep, Glob
    config/claude/commands/*.md            relative symlinks to the opencode
                                           commands that are portable
                                           (shortcut-debt; new-ai is not)
    config/opencode/skills/*               ~/.claude/skills/*, shared as is
    .claude/CLAUDE.md                      project: imports ../AGENTS.md

Entries are linked one by one, because `~/.claude/` is mostly Claude Code's own
state: credentials, history, `projects/`, `plugins/`, and `skills/synced`. The
prune removes only links into this checkout whose source is gone.
`case_claude_config_links` in `tests/run.sh` pins the list and the prune.

`settings.json` is a symlink, so a change made through `/config` lands in this
repository. Review it before committing.

The MCP servers `context7` and `gh_grep` are added with
`claude mcp add --scope user --transport http`. They live in `~/.claude.json`,
which also holds machine state and is never linked. A server that is already
there is left alone.

`permissions.deny` carries over the opencode `policies` (no `.env` edits, no
reads or edits under `~/.ssh` and `~/.aws`) and the command words that
`shell-guard` blocks, plus forced `git push` and `git reset --hard`. These are
prefix rules, not a parser: on their own, `git push origin main --force` is not
matched.

The parser is [cc-safety-net](https://github.com/kenryu42/cc-safety-net), the
project `shell-guard` borrows from, enabled as a plugin. `settings.json` declares
the `cc-marketplace` marketplace and sets `cc-safety-net@cc-marketplace` to
`true`, so Claude Code fetches it in the background on the next start; run
`/reload-plugins` if the first session reports it not cached. Its `PreToolUse`
hook runs the plugin's bundled `node` script on every tool call (Node.js 22 or
later). It parses the command, so wrappers and flag order are not meant to hide
it, and blocks destructive git and `rm` forms, secret reads, and downloads
piped into a shell. It allows plain `curl` and does not
block `sudo` or `apt` by name, so `permissions.deny` stays. It fails open: if
the hook crashes or times out, the tool call runs.

The marketplace `ref` is a full commit SHA, so refreshes cannot move it off the
reviewed `marketplace.json`. That file points the plugin at its repository's
`plugin` branch, not a commit, so the code is whatever that branch held when it
was first fetched, and third-party marketplaces do not auto-update. To update,
review the new `marketplace.json`, bump the SHA, and update the plugin from
`/plugin`. Its policy lives in `~/.cc-safety-net/policy.json`, outside this
repository.

What does not carry over: the TUI plugins, `secret-guard` (a Claude Code hook
cannot rewrite a built-in tool's output), `tool-guard`, `subagent-guard`,
`compaction-memory`, `references`, and the formatter. opencode also reads
`~/.claude/skills/`, so each shared skill is reachable twice through the same
file. The id is the same both ways.

## Validation

Agent-facing config is covered by the same suite as the Bash:

    bash scripts/check.sh      # includes a JSON group for .opencode/.kilo/.vscode/config
    bash scripts/check.sh --syntax-only

The opencode plugins are TypeScript, and node's type stripping erases types
without checking them, so the suite also type-checks them against the host's
own published types:

    npm ci                     # the repository-local tree the type check needs
    bash scripts/check.sh      # includes the tsc --noEmit group

`check.sh` skips that group when `node_modules/` is absent and says so; CI
installs the tree, so a skip there means a genuine gap. `package.json` holds
the tree and `tsconfig.json` the settings — `strict`, `noEmit`, and the host's
JSX runtime — and the lockfile is committed so CI and a local run resolve the
same dependency set.

The tree tracks the running opencode: `@opencode/plugin` and `@opencode/theme`
are pinned to the same version as the host, and `@opentui/core` and
`@opentui/solid` to the exact `@opentui/core` version that `@opencode/theme`
depends on. A plugin type-checked against older types than the host runs is a
plugin whose guarantees were never checked, so an opencode upgrade bumps all four together.

See `AGENTS.md` for exit codes and prerequisites.

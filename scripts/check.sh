#!/usr/bin/env bash
set -uo pipefail

mode=full
case "${1:-}" in
    '') ;;
    --syntax-only) mode=syntax ;;
    --no-lint) mode=no-lint ;;
    --help|-h)
        printf 'Usage: bash scripts/check.sh [--syntax-only|--no-lint]\n'
        printf 'Default: Bash syntax, isolated regression tests, opencode plugin tests, opencode plugin type check, validation-script lint, agent JSON config, Git whitespace, PowerShell parse when pwsh is present.\n'
        printf 'Exit codes: 0 = selected checks passed; 1 = failure; 2 = missing prerequisite or invalid usage.\n'
        exit 0
        ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
esac
if (( $# > 1 )); then
    printf 'Use at most one option; see --help.\n' >&2
    exit 2
fi

for tool in bash git; do
    if ! command -v "$tool" >/dev/null 2>&1 || ! type -P "$tool" >/dev/null; then
        printf 'BLOCKED: missing executable %s. Ubuntu: sudo apt install %s\n' "$tool" "$tool" >&2
        exit 2
    fi
done
bash_bin=$(type -P bash)
git_bin=$(type -P git)
script_dir=${BASH_SOURCE[0]%/*}
[[ $script_dir != "${BASH_SOURCE[0]}" ]] || script_dir=.
root=$(CDPATH='' builtin cd -- "$script_dir/.." && builtin pwd -P) || exit 1

shopt -s globstar nullglob
files=("$root/bashrc" "$root/bash_profile" "$root/bash_logout" "$root/install.sh"
    "$root"/bash/**/*.bash "$root"/bash/*.sh "$root"/.kilo/*.sh
    "$root"/config/claude/*.sh
    "$root"/scripts/**/*.sh "$root"/tests/**/*.sh)
lint_files=("$root"/scripts/**/*.sh "$root"/tests/**/*.sh "$root"/config/claude/*.sh)
ps_files=("$root/install.ps1" "$root"/powershell/*.ps1)
json_files=("$root"/.opencode/**/*.json "$root"/.kilo/*.json "$root"/.vscode/*.json
    "$root"/config/**/*.json)
meta_files=("$root"/.opencode/commands/*.md "$root"/.opencode/agents/*.md \
    "$root"/.opencode/skills/*/SKILL.md \
    "$root"/config/opencode/commands/*.md "$root"/config/opencode/agents/*.md \
    "$root"/config/opencode/skills/*/SKILL.md \
    "$root"/config/claude/commands/*.md "$root"/config/claude/agents/*.md)
failures=0
blocked=0
skipped=0
syntax_errors=0
checked=()

printf 'Local checks: %s\nScope: %s\n' "$root" "$mode"
for file in "${files[@]}"; do
    relative=${file#"$root/"}
    if "$git_bin" -C "$root" check-ignore -q -- "$relative"; then
        continue
    fi
    checked+=("$file")
    if [[ ! -r $file ]] || ! "$bash_bin" -n "$file"; then
        printf 'FAIL: syntax/readability: %s\n' "$relative" >&2
        syntax_errors=$((syntax_errors + 1))
    fi
done
if (( syntax_errors )); then
    failures=$((failures + 1))
else
    printf 'PASS: Bash syntax (%s files; installer parsed, never executed)\n' "${#checked[@]}"
fi

if [[ $mode != syntax ]]; then
    if (( syntax_errors )); then
        printf 'SKIP: runtime tests because syntax checks failed.\n'
    elif [[ ! -r $root/tests/run.sh ]]; then
        printf 'FAIL: tests/run.sh is missing.\n' >&2
        failures=$((failures + 1))
    else
        "$bash_bin" "$root/tests/run.sh"
        status=$?
        if (( status == 2 )); then
            blocked=$((blocked + 1))
        elif (( status )); then
            failures=$((failures + 1))
        fi
    fi

    # The opencode plugins under config/opencode/plugins/ are TypeScript with no
    # build step, so their logic is exercised by loading the source into a vm
    # with stubbed host APIs and calling the exports. Node's built-in test
    # runner drives that; there is no framework to install, and no live
    # opencode service is contacted.
    #
    # Node is skipped rather than blocked when unusable: it comes from the
    # contributor's own nvm toolchain, not from a package this repository
    # installs, and the Bash suite above stays the hard gate. CI asserts Node is
    # present, so the skip cannot quietly hide a rot there.
    # module.stripTypeScriptTypes landed in Node v22.13.0 / v23.2.0 (per
    # nodejs.org/api/module), and the test file imports it by name, so an older
    # Node fails to even link. Test the API rather than the version number, so
    # this cannot drift again when Node moves.
    plugin_tests=("$root"/tests/*.test.mjs)
    if (( ${#plugin_tests[@]} == 0 )); then
        printf 'SKIP: no tests/*.test.mjs found; opencode plugins are untested\n'
        skipped=$((skipped + 1))
    elif ! command -v node >/dev/null 2>&1 || ! node_bin=$(type -P node); then
        printf 'SKIP: node unavailable (nvm toolchain); opencode plugin tests not run\n'
        skipped=$((skipped + 1))
    elif ! "$node_bin" -e 'process.exit(require("node:module").stripTypeScriptTypes ? 0 : 1)' 2>/dev/null; then
        printf 'SKIP: this node lacks module.stripTypeScriptTypes (needs >= 22.13); plugin tests not run\n'
        skipped=$((skipped + 1))
    elif "$node_bin" --test "${plugin_tests[@]}"; then
        printf 'PASS: opencode plugin tests (%s file(s))\n' "${#plugin_tests[@]}"
    else
        failures=$((failures + 1))
    fi

    # The plugins are TypeScript, and node's type stripping erases types
    # without checking them: the tests above prove the code runs, not that it
    # calls the host correctly. tsc checks it against the host's own published
    # types, which is where a plugin that reaches for something the host does
    # not offer shows up.
    #
    # The npm tree is skipped rather than blocked when it is absent: it comes
    # from the contributor's own `npm ci`, not from a package this repository
    # installs, and the Bash suite above stays the hard gate. CI installs the
    # tree and asserts it is present, so the skip cannot quietly hide a rot
    # there.
    tsc_bin="$root/node_modules/.bin/tsc"
    if [[ ! -x $tsc_bin ]]; then
        printf 'SKIP: npm tree absent (run npm ci); opencode plugin types not checked\n'
        skipped=$((skipped + 1))
    elif ! "$tsc_bin" --project "$root/tsconfig.json"; then
        failures=$((failures + 1))
    else
        printf 'PASS: opencode plugin type check (tsc --noEmit)\n'
    fi

    if [[ $mode == no-lint ]]; then
        printf 'EXCLUDED: ShellCheck (--no-lint was explicitly requested).\n'
    elif command -v shellcheck >/dev/null 2>&1 && shellcheck_bin=$(type -P shellcheck); then
        if "$shellcheck_bin" -s bash "${lint_files[@]}"; then
            printf 'PASS: ShellCheck (scripts/, tests/, and config/claude/ only; legacy config lint is not included)\n'
        else
            failures=$((failures + 1))
        fi
    else
        printf 'BLOCKED: ShellCheck unavailable. Ubuntu: sudo apt install shellcheck\n' >&2
        blocked=$((blocked + 1))
    fi

    if ! command -v jq >/dev/null 2>&1 || ! jq_bin=$(type -P jq); then
        printf 'BLOCKED: jq unavailable. Ubuntu: sudo apt install jq\n' >&2
        blocked=$((blocked + 1))
    else
        json_errors=0
        json_count=0
        for file in "${json_files[@]}"; do
            [ -r "$file" ] || continue
            json_count=$((json_count + 1))
            if ! "$jq_bin" empty "$file" >/dev/null 2>&1; then
                printf 'FAIL: invalid JSON: %s\n' "${file#"$root/"}" >&2
                json_errors=$((json_errors + 1))
            fi
        done
        if (( json_errors )); then
            failures=$((failures + 1))
        else
            printf 'PASS: JSON (.opencode/, .kilo/, .vscode/, config/; %s files)\n' "$json_count"
        fi
    fi

    # opencode advertises commands, agents, and skills to the model using the
    # frontmatter description. A missing or malformed one silently hides the
    # file rather than failing loudly, so assert it here. Parse the YAML rather
    # than grep for a line, so an unquoted colon is caught instead of read as
    # text that only some hosts tolerate.
    meta_errors=0
    meta_count=0
    meta_blocked=0
    if ! command -v python3 >/dev/null 2>&1 || ! python3_bin=$(type -P python3); then
        printf 'BLOCKED: python3 unavailable (needed to parse agent frontmatter)\n' >&2
        meta_blocked=1
    elif ! "$python3_bin" -c 'import yaml' >/dev/null 2>&1; then
        printf 'BLOCKED: PyYAML unavailable (needed to parse agent frontmatter). Ubuntu: sudo apt install python3-yaml\n' >&2
        meta_blocked=1
    else
        for file in "${meta_files[@]}"; do
            [ -r "$file" ] || continue
            meta_count=$((meta_count + 1))
            if ! "$python3_bin" - "$file" <<'PY'
import sys

import yaml

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    text = handle.read()
if not text.startswith("---\n"):
    sys.exit(1)
try:
    data = yaml.safe_load(text.split("---\n", 2)[1])
except yaml.YAMLError:
    sys.exit(1)
description = data.get("description") if isinstance(data, dict) else None
sys.exit(0 if isinstance(description, str) and description.strip() else 1)
PY
            then
                printf 'FAIL: missing or malformed description frontmatter: %s\n' "${file#"$root/"}" >&2
                meta_errors=$((meta_errors + 1))
            fi
        done
    fi
    if (( meta_errors )); then
        failures=$((failures + 1))
    elif (( meta_blocked )); then
        blocked=$((blocked + 1))
    else
        printf 'PASS: agent metadata (.opencode/, config/opencode/ and config/claude/ commands, agents, skills; %s files)\n' "$meta_count"
    fi

    # install.ps1 is the Windows installer (see doc/windows.md). It cannot run
    # on this Linux target, but when pwsh is present parse it and the profile
    # snippet so a syntax error surfaces before the first Windows run instead
    # of during it. Absent pwsh is a SKIP, the same treatment as node above:
    # pwsh comes from the contributor's own toolchain, CI has none, and the
    # Bash suite stays the hard gate. The path travels through the
    # environment rather than the -Command string, so spaces or quotes in
    # the checkout path cannot break the parse.
    ps_errors=0
    ps_count=0
    if (( ${#ps_files[@]} == 0 )); then
        printf 'SKIP: no install.ps1 or powershell/*.ps1 found; PowerShell syntax not checked\n'
        skipped=$((skipped + 1))
    elif ! command -v pwsh >/dev/null 2>&1 || ! pwsh_bin=$(type -P pwsh); then
        printf 'SKIP: pwsh unavailable; PowerShell syntax not checked (install PowerShell 7 to check install.ps1)\n'
        skipped=$((skipped + 1))
    else
        for file in "${ps_files[@]}"; do
            [ -r "$file" ] || continue
            ps_count=$((ps_count + 1))
            # $tokens/$errors are PowerShell variables expanded by pwsh, not bash.
            # shellcheck disable=SC2016
            if ! DOTFILES_PS_FILE="$file" "$pwsh_bin" -NoProfile -Command '$tokens=$null; $errors=$null; [void][System.Management.Automation.Language.Parser]::ParseFile($env:DOTFILES_PS_FILE, [ref]$tokens, [ref]$errors); if ($errors) { exit 1 }'; then
                printf 'FAIL: PowerShell parse: %s\n' "${file#"$root/"}" >&2
                ps_errors=$((ps_errors + 1))
            fi
        done
        if (( ps_errors )); then
            failures=$((failures + 1))
        else
            printf 'PASS: PowerShell parse (install.ps1, powershell/; %s files)\n' "$ps_count"
        fi
    fi

    # GitHub Actions workflows are YAML. A malformed one fails only after a push,
    # so parse it here. python3 is on the runner image and on Ubuntu; when it is
    # absent this is a BLOCKED run, never a silent pass.
    workflow_errors=0
    workflow_count=0
    if ! command -v python3 >/dev/null 2>&1 || ! python3_bin=$(type -P python3); then
        printf 'BLOCKED: python3 unavailable (needed to parse workflow YAML)\n' >&2
        blocked=$((blocked + 1))
    else
        for file in "$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml; do
            [ -r "$file" ] || continue
            workflow_count=$((workflow_count + 1))
            if ! "$python3_bin" -c 'import sys,yaml; yaml.safe_load(open(sys.argv[1]))' "$file" >/dev/null 2>&1; then
                printf 'FAIL: invalid workflow YAML: %s\n' "${file#"$root/"}" >&2
                workflow_errors=$((workflow_errors + 1))
            fi
        done
        if (( workflow_errors )); then
            failures=$((failures + 1))
        else
            printf 'PASS: workflow YAML (.github/workflows/; %s files)\n' "$workflow_count"
        fi
    fi

    whitespace_errors=0
    if ! "$git_bin" -C "$root" diff HEAD --check; then
        whitespace_errors=$((whitespace_errors + 1))
    fi
    # Git diff does not see new untracked scripts, so check those separately.
    for file in "${checked[@]}" "${ps_files[@]}"; do
        relative=${file#"$root/"}
        if ! "$git_bin" -C "$root" ls-files --error-unmatch -- "$relative" >/dev/null 2>&1; then
            "$git_bin" diff --no-index --check /dev/null "$file"
            status=$?
            # --no-index implies --exit-code: 1 means a clean new-file diff.
            if (( status != 0 && status != 1 )); then
                whitespace_errors=$((whitespace_errors + 1))
            fi
        fi
    done
    if (( whitespace_errors )); then
        failures=$((failures + 1))
    else
        printf 'PASS: Git whitespace (staged, unstaged, and new scoped Bash files)\n'
    fi
fi

if (( failures )); then
    printf '\nFAIL: %s check group(s) failed; %s blocked.\n' "$failures" "$blocked" >&2
    exit 1
elif (( blocked )); then
    printf '\nINCOMPLETE: %s check group(s) blocked; full validation did not pass.\n' "$blocked" >&2
    exit 2
fi
# A skipped group is not a pass. Saying "full" after one was skipped is exactly
# how a stage can rot unnoticed, which is what happened to the plugin tests
# before they were wired in here.
if (( skipped )); then
    printf '\nPASS: all selected checks (%s), with %s group(s) skipped above.\n' "$mode" "$skipped"
else
    printf '\nPASS: all selected checks (%s).\n' "$mode"
fi

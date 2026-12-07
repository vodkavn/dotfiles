#!/bin/bash
#
# Clone from GitHub
#
if [ ! -d "$HOME/.dotfiles" ]; then
    echo "Cloning from GitHub"
    cd "$HOME"
    git clone --recursive https://github.com/vodkavn/dotfiles.git .dotfiles
else
    echo "Updating from GitHub"
    cd "$HOME/.dotfiles"
    # git reset --hard
    # git pull -f origin master
    git pull -s recursive -X theirs
    git submodule update --init
    git submodule foreach git pull -f origin master
fi


########################
#
# Backup folder
#
timestamp=$(date -d "today" +"%Y%m%d%H%M")
Dir_bak=$HOME/.setting_backup_$timestamp

#
# Setting file list
#
file_list=(vim vimrc tmux bash bashrc bash_profile bash_logout)
cp_file_list=(gitconfig tmux.conf)

#
# Start
#
for file in ${file_list[*]}
do
    echo "Checking .$file..."
    Dir=$HOME/.$file
    # Check if file or directory exist?
    if [[ -d $Dir || -f $Dir ]]; then
        if cmp -s "$Dir" "$HOME/.dotfiles/$file"; then
            echo "--> File unchanged"
        else
            echo "--> Backing up .$file to $Dir_bak"
            # Check and create backup folder
            if [ ! -d $Dir_bak ]; then
                mkdir $Dir_bak
            fi
            # Move file or directory to backup folder
            mv -f $Dir $Dir_bak/
            # Create link to config file
            echo "--> Installing .$file..."
            ln -sf $HOME/.dotfiles/$file $HOME/.$file
        fi
    else
        # Create link to config file
        echo "--> Installing .$file..."
        ln -sf $HOME/.dotfiles/$file $HOME/.$file
    fi
done

for file in ${cp_file_list[*]}
do
    echo "Checking .$file..."
    Dir=$HOME/.$file
    # Check if file or directory exist?
    if [[ -d $Dir || -f $Dir ]]; then
        # Do nothing
        echo "--> Skipping existed config file"
    else
        # Copy config file instead of liking
        echo "--> Installing .$file..."
        cp -f $HOME/.dotfiles/$file $HOME/.$file
    fi
done

#
########################
# Install AI configuration
#
# Like every other entry here, the source path is named after its $HOME target:
#   config/opencode/opencode.json  ->  ~/.config/opencode/opencode.json
#   config/opencode/AGENTS.md      ->  ~/.config/opencode/AGENTS.md
#   config/opencode/plugins/       ->  ~/.config/opencode/plugins/
#
# opencode auto-discovers ~/.config/opencode/plugins/ and the project's
# .opencode/plugins/, so these plugins need no entry in opencode.json.
# A plugin directory is discovered from its flat sibling entries: index.ts for a
# server plugin, tui.tsx for one that draws; a directory holding only index.ts
# loads fine as a server-only plugin. A nested src/ directory or a package.json
# is not resolved.
#
# subagent-watch, provider-usage and context-detail draw in the sidebar, and
# loadout and tui-shortcuts in the prompt footer (loadout also fills the session
# panel), so each has an index.ts plus a tui.tsx. shell-guard, tool-guard and
# compaction-memory and secret-guard only change behaviour, so each is
# index.ts alone.
#
# Skills under .opencode/skills/ stay project-scoped: that directory belongs to
# this repository, not to the global layer, and is never linked here. Global
# skills, if any are added later, would live in config/opencode/skills/ and are
# picked up by the discovery below.
#
# config/opencode/commands/ is the one command directory that is global:
# new-ai.md scaffolds agents, skills, and commands for whatever project you are
# standing in, so it is useful everywhere. What it creates is still project-level.
#
# config/opencode/AGENTS.md is the global rules file. opencode reads
# ~/.config/opencode/AGENTS.md in every project, alongside the project's own
# AGENTS.md, so the machine-wide rules hold in a project that has no rules
# file of its own. It is a Markdown file, not a JSON one, so the discovery
# below needs to name it explicitly.
#
# Community packages installed with `opencode plugin add` land in the same
# ~/.config/opencode/plugins/ directory but are NOT symlinked from here. Linking
# each plugin individually, as this used to, meant every new plugin needed an
# edit to the list below plus a re-run to take effect. Instead the tree is
# discovered at run time: one entry per top-level JSON file and directory in
# config/opencode/, plus one entry per plugin inside config/opencode/plugins/.
# Adding a plugin, agent, command, or skill under config/opencode/ is therefore
# enough on its own; nothing in this file needs to change.
#
# Plugins installed with `opencode plugin add` are real directories rather than
# symlinks, so the "unchanged" test below never matches them and they are left
# in place. Only an entry that is already a symlink into this checkout, or a
# file this repository is meant to own, is ever replaced. The prune ahead of the
# link loop is narrower still: it removes only links pointing back into this
# checkout whose source is gone, so deleting a plugin here cannot leave a
# dangling entry in ~/.config/opencode/plugins/ for opencode to trip over.
# $ai_disabled_plugins is removed from the list before that prune, so a plugin
# kept in the repository but switched off also loses its link.
#
# opencode merges two layers, global first and project second:
#   $HOME/.config/opencode/      global; applies to every project
#   $HOME/.dotfiles/.opencode/   project; this repository only
#
# The global layer carries CLI-wide settings, MCP servers, agents, references,
# tool-agnostic commands, the global rules file, and plugins. Repository-specific
# commands, skills, and permission rules stay project-scoped in .opencode/. Note
# that ~/.opencode is opencode's own data directory, not its config directory;
# never link this repository's .opencode there.
#
ai_global=$HOME/.config/opencode
ai_src=$HOME/.dotfiles/config/opencode

# Plugins left out of the install while they are being reworked. The source
# stays in config/opencode/plugins/ so the code and its tests keep running,
# but the link is not made, and the prune below removes any link an earlier
# run left in $ai_global. Blank this list to install the plugin again.
ai_disabled_plugins="plugins/source-control"

# Build the link list from the filesystem rather than a hardcoded array. Emits
# paths relative to config/opencode/ (opencode.json, plugins/loadout, ...) and
# is sorted so two runs print the same order.
#
#   top-level *.json  the config file itself
#   AGENTS.md         the global rules file, read in every project
#   plugins/*/        each plugin on its own, so a plugin directory is never
#                     merged wholesale into ~/.config/opencode/plugins/, which
#                     would collide with community plugins living there
#   other top-level   agents/, commands/, skills/ and anything added later,
#   directories       linked whole
#
ai_link_list=$(
    cd "$ai_src" 2>/dev/null || exit 0
    {
        find . -mindepth 1 -maxdepth 1 -type f \( -name '*.json' -o -name 'AGENTS.md' \) -printf '%P\n'
        find . -mindepth 2 -maxdepth 2 -type d -path './plugins/*' -printf '%P\n'
        find . -mindepth 1 -maxdepth 1 -type d ! -name plugins -printf '%P\n'
    } | LC_ALL=C sort
)

# Drop the disabled plugins from the list. The prune below then removes any
# link a previous run installed for them.
for file in $ai_disabled_plugins; do
    ai_link_list=$(printf '%s\n' "$ai_link_list" | grep -vxF -- "$file")
done

if command -v opencode >/dev/null 2>&1; then
    echo "Installing AI configuration..."
    if [ -z "$ai_link_list" ]; then
        echo "--> No global AI configuration found in $ai_src, skipped"
    fi

    # Remove links this checkout owns that no longer have a source. The loop
    # below only visits paths in $ai_link_list, so a plugin deleted from the
    # repo would otherwise leave a dangling symlink in ~/.config/opencode/ that
    # opencode still scans at startup. Only links resolving into $ai_src are
    # considered, so plugins from `opencode plugin add` are never touched.
    while IFS= read -r existing; do
        [ -n "$existing" ] || continue
        target=$(readlink "$existing")
        case "$target" in
            "$ai_src"/*) ;;
            *) continue ;;
        esac
        relative=${target#"$ai_src"/}
        if ! printf '%s\n' "$ai_link_list" | grep -qxF -- "$relative"; then
            echo "--> Removing stale .config/opencode/$relative (no source in $ai_src)"
            rm -f "$existing"
        fi
    done < <(find "$ai_global" -type l 2>/dev/null)

    for file in $ai_link_list
    do
        src=$ai_src/$file
        dst=$ai_global/$file
        if [ ! -e "$src" ]; then
            echo "--> Missing $src, skipped"
            continue
        fi
        if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
            echo "--> .config/opencode/$file unchanged"
            continue
        fi
        if [ -e "$dst" ]; then
            mkdir -p $Dir_bak/ai/$(dirname "$file")
            echo "--> Backing up .config/opencode/$file to $Dir_bak/ai/$file"
            mv -f "$dst" $Dir_bak/ai/$file
            echo "-->   Merge anything worth keeping from $Dir_bak/ai/$file"
        fi
        echo "--> Installing .config/opencode/$file..."
        mkdir -p $(dirname "$dst")
        ln -sf "$src" "$dst"
        case $file in
            *.json)
                if command -v jq >/dev/null 2>&1; then
                    jq empty "$dst" || echo "-->   WARNING: $file is not valid JSON"
                fi
                ;;
        esac
    done
    echo "--> Restart any running opencode; it caches config at startup."
else
    echo "--> opencode not found, skipping AI configuration"
    echo "-->   Re-run this script after installing opencode."
fi

#
########################
# Install Claude Code configuration
#
# The one exception to the naming rule: Claude Code reads ~/.claude/, not
# ~/.config/claude/, so config/claude/ maps onto ~/.claude/:
#   config/claude/CLAUDE.md        ->  ~/.claude/CLAUDE.md (imports the shared
#                                      config/opencode/AGENTS.md)
#   config/claude/settings.json    ->  ~/.claude/settings.json
#   config/claude/*.sh             ->  ~/.claude/*.sh (the status line)
#   config/claude/<dir>/<entry>    ->  ~/.claude/<dir>/<entry>, one by one
#   config/opencode/skills/<skill> ->  ~/.claude/skills/<skill>, shared as is
#
# ~/.claude/ is mostly Claude Code's own state (credentials, history, projects,
# plugins, skills/synced), so entries are linked one by one and nothing else in
# it is touched. The global skills use the same format in both tools, so they
# are linked from config/opencode/skills/ rather than copied; a new skill there
# needs no edit here. Commands are opt-in: config/claude/commands/ holds
# relative symlinks to the opencode commands that are not opencode-specific.
#
# MCP servers live in ~/.claude.json, which also holds machine state, so it is
# never linked; the servers are added with `claude mcp add --scope user`.
#
claude_global=$HOME/.claude
claude_src=$HOME/.dotfiles/config/claude

# Paths relative to ~/.claude/; skills/* resolve into config/opencode/.
claude_link_list=$(
    {
        cd "$claude_src" 2>/dev/null && {
            find . -mindepth 1 -maxdepth 1 -type f \( -name '*.json' -o -name '*.sh' -o -name 'CLAUDE.md' \) -printf '%P\n'
            find . -mindepth 2 -maxdepth 2 ! -path './skills/*' -printf '%P\n'
        }
        cd "$ai_src" 2>/dev/null && find . -mindepth 2 -maxdepth 2 -type d -path './skills/*' -printf '%P\n'
    } | LC_ALL=C sort
)

if command -v claude >/dev/null 2>&1; then
    echo "Installing Claude Code configuration..."

    # Remove links into this checkout whose source is gone, as above. Depth 2
    # covers every entry this block makes and keeps the scan out of projects/.
    while IFS= read -r existing; do
        [ -n "$existing" ] || continue
        target=$(readlink "$existing")
        case "$target" in
            "$claude_src"/*) relative=${target#"$claude_src"/} ;;
            "$ai_src"/skills/*) relative=${target#"$ai_src"/} ;;
            *) continue ;;
        esac
        if ! printf '%s\n' "$claude_link_list" | grep -qxF -- "$relative"; then
            echo "--> Removing stale .claude/$relative (no source in this checkout)"
            rm -f "$existing"
        fi
    done < <(find "$claude_global" -maxdepth 2 -type l 2>/dev/null)

    for file in $claude_link_list
    do
        case $file in
            skills/*) src=$ai_src/$file ;;
            *) src=$claude_src/$file ;;
        esac
        dst=$claude_global/$file
        if [ ! -e "$src" ]; then
            echo "--> Missing $src, skipped"
            continue
        fi
        if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
            echo "--> .claude/$file unchanged"
            continue
        fi
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            mkdir -p "$Dir_bak/claude/$(dirname "$file")"
            echo "--> Backing up .claude/$file to $Dir_bak/claude/$file"
            mv -f "$dst" "$Dir_bak/claude/$file"
            echo "-->   Merge anything worth keeping from $Dir_bak/claude/$file"
        fi
        echo "--> Installing .claude/$file..."
        mkdir -p "$(dirname "$dst")"
        ln -sf "$src" "$dst"
    done

    # The same remote MCP servers as config/opencode/opencode.json.
    while read -r name url; do
        if command -v jq >/dev/null 2>&1 \
            && jq -e --arg n "$name" '.mcpServers[$n]' "$HOME/.claude.json" >/dev/null 2>&1; then
            echo "--> MCP server $name unchanged"
        elif claude mcp add --scope user --transport http "$name" "$url" </dev/null >/dev/null 2>&1; then
            echo "--> Added MCP server $name"
        else
            echo "--> MCP server $name not added (already configured, or claude mcp add failed)"
        fi
    done <<'EOF'
context7 https://mcp.context7.com/mcp
gh_grep https://mcp.grep.app
EOF
    echo "--> Restart any running Claude Code; it reads settings at startup."
else
    echo "--> claude not found, skipping Claude Code configuration"
    echo "-->   Re-run this script after installing Claude Code."
fi

#
########################
# Install Powerline Font
echo "Install Powerline Font..."
font_dir="$HOME/.local/share/fonts"
font_config_dir="$HOME/.config/fontconfig/conf.d"
mkdir -p $font_dir
mkdir -p $font_config_dir

echo "Copying fonts..."
cp -f $HOME/.dotfiles/font/*.otf $font_dir/
if which fc-cache >/dev/null 2>&1 ; then
    echo "Resetting font cache, this may take a moment..."
    fc-cache -vf "$font_dir"
fi
cp -f $HOME/.dotfiles/font/*.conf $font_config_dir/

#
########################
# Install Vim plugins using Vundle
echo "Install Vim plugins using Vundle..."
vim +PluginInstall +PluginClean! +qall
#
########################
#
bash "$HOME/.dotfiles/.kilo/suggest-tools.sh"
echo "DONE!"
source $HOME/.bashrc
########################

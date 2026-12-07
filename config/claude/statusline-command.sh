#!/usr/bin/env bash
# Status line mirroring the powerline PS1 from ~/.bash/bash_functions.bash
input=$(cat)
cwd=$(echo "$input" | jq -r '.workspace.current_dir // .cwd // empty')
[ -z "$cwd" ] && cwd=$(pwd)
model=$(echo "$input" | jq -r '.model.display_name // empty')
used=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
tokens=$(echo "$input" | jq -r '.context_window.total_input_tokens // empty')
size=$(echo "$input" | jq -r '.context_window.context_window_size // empty')

SEP=$''
BRANCH=$''
fg() { printf '\033[38;5;%sm' "$1"; }
bg() { printf '\033[48;5;%sm' "$1"; }
RESET=$'\033[0m'
# 950 -> 950, 24500 -> 24k
short() { if (($1 < 1000)); then echo "$1"; else echo "$(($1 / 1000))k"; fi; }

# time (bg 141, fg 17) -> user@host (bg 61, fg 231) -> dir (bg 59, fg 231)
out="$(bg 141)$(fg 17) $(date +%H:%M:%S) "
out+="$(bg 61)$(fg 141)${SEP}$(fg 231) $(whoami)@$(hostname -s) "
out+="$(bg 59)$(fg 61)${SEP}$(fg 231) $(basename "$cwd") "
out+="${RESET}$(fg 59)${SEP}${RESET}"

branch=$(GIT_OPTIONAL_LOCKS=0 git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null \
  || GIT_OPTIONAL_LOCKS=0 git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
[ -n "$branch" ] && out+=" $(fg 117)${BRANCH} (${branch})${RESET}"

[ -n "$model" ] && out+=" $(fg 84)${model}${RESET}"
if [ -n "$used" ]; then
  out+=" $(fg 141)ctx $(printf '%.0f' "$used")%"
  [ -n "$tokens" ] && [ -n "$size" ] && out+=" ($(short "$tokens")/$(short "$size"))"
  out+="${RESET}"
fi

printf '%s' "$out"

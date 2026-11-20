#!/usr/bin/env bash
# herdr-context: feeds herdr's sidebar from Claude Code sessions.
#
#   pane tokens   project, sep     -> [ui.sidebar.agents] rows ($project, $sep)
#   space tokens  title, projects  -> [ui.sidebar.spaces] rows ($title, $projects)
#
# Why a hook: herdr only knows a pane's cwd. When an agent starts in a parent
# folder and works in several repos below it, cwd and branch say nothing about
# the work. The real signal is which git repos the agent's tools touch.
#
# Modes:
#   (no args)   Claude Code hook (PostToolUse / SessionStart); reads hook JSON on stdin
#   refresh     rebuild tokens for every live Claude agent from its transcript
#   spaces      recompute the space tokens only
set -u

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-context"
MAX_SHOWN=3
SEP=', '
DIVIDER='╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌'
# Two or more digits, so "UTF-8" is not taken for a ticket key.
TICKET_RE='[A-Z]{2,10}-[0-9]{2,}'
HERDR="${HERDR_BIN_PATH:-herdr}"

# Path-like strings from the tool input fields that name files, never from file
# contents (a Write body is full of slashes). Output: "<cwd>\t<token>" lines.
JQ_TOKENS='
  def toks: [.file_path, .path, .notebook_path, .command]
    | map(select(type == "string")) | .[]
    | scan("[^\\s\"'"'"'`=();|&<>]*/[^\\s\"'"'"'`;|&<>()]*");
'

# token -> repo name, or nothing. Only the path itself or its parent directory
# may exist (a file about to be created still counts), so URLs and random
# "a/b" text never resolve up to the cwd's repo.
repo_of() {
  local cwd=$1 tok=$2 p dir top
  case "$tok" in *://*) return ;; esac
  case "$tok" in
    "~"/*) p="$HOME/${tok#\~/}" ;;
    /*) p=$tok ;;
    *) p="$cwd/$tok" ;;
  esac
  if [ -d "$p" ]; then dir=$p
  elif [ -d "$(dirname -- "$p")" ]; then dir=$(dirname -- "$p")
  else return
  fi
  top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)
  # $HOME as a repo (dotfiles) would swallow everything under it.
  [ -n "$top" ] && [ "$top" != "$HOME" ] && basename -- "$top"
}

# stdin "<cwd>\t<token>" -> one repo name per tool call. A call naming the same
# repo five times counts once, so a long command does not outweigh many edits.
names_from_tokens() {
  local cwd tok
  while IFS=$'\t' read -r cwd tok; do
    if [ "$cwd" = "--call--" ]; then printf '\n'; continue; fi
    repo_of "$cwd" "$tok"; printf '\t'
  done | awk -F'\t' '{delete s; for (i=1;i<=NF;i++) if ($i!="" && !s[$i]++) print $i}'
}

# stdin: "<count> <name>" lines. Ranked by how many tool calls touched each
# repo, not by recency: one quick peek at another repo must not push the main
# one aside. Repos under 20% of the top count are dropped as glances.
rank_label() {
  awk '{c[$2]+=$1} END {for (n in c) print c[n], n}' | sort -rn |
    awk -v s="$SEP" -v max="$MAX_SHOWN" '
      NR==1 {top=$1}
      NR<=max && $1*5>=top {printf "%s%s", (NR>1 ? s : ""), $2}'
}

merge_and_report() {
  local pane=$1 state=$2 names
  names=$(cat)
  if [ -n "$names" ]; then
    { [ -f "$state" ] && cat "$state"; printf '%s\n' "$names" | awk '{print 1, $0}'; } |
      awk '{c[$2]+=$1} END {for (n in c) print c[n], n}' | sort -rn >"$state.tmp" &&
      mv "$state.tmp" "$state"
  fi
  # Sidebar rows cannot hold literal text, so the divider under each agent entry
  # is a token too. Reported even when no repo is known, so every entry has one.
  "$HERDR" pane report-metadata "$pane" --source herdr-context-sep --token "sep=$DIVIDER" >/dev/null 2>&1
  [ -s "$state" ] || return 0
  "$HERDR" pane report-metadata "$pane" --source herdr-context-project \
    --token "project=$(rank_label <"$state")" >/dev/null 2>&1
}

# Every space, not only the hook's own: a space without a Claude agent still
# needs a $title, or its row shows the state icon alone.
#   title    = busiest agent's task title (most repo-touching tool calls), with a
#              ticket key from any of its agents' titles put in front if missing;
#              falls back to the space's own name. Keeps a leading "[N] " number.
#   projects = repo counts summed over the space's agents.
report_spaces() {
  local agents spaces ws label num sid title st total best best_title key tmp
  agents=$("$HERDR" agent list 2>/dev/null) || return 0
  spaces=$("$HERDR" workspace list 2>/dev/null) || return 0
  tmp=$(mktemp)
  for ws in $(jq -r '.result.workspaces[].workspace_id' <<<"$spaces"); do
    label=$(jq -r --arg w "$ws" '.result.workspaces[] | select(.workspace_id==$w) | .label' <<<"$spaces")
    num=$(grep -oE '^\[[0-9]+\] ' <<<"$label")
    best=-1 best_title="" key=""
    : >"$tmp"
    while IFS=$'\t' read -r sid title; do
      [ -n "$sid$title" ] || continue
      st="$STATE_DIR/$sid" total=0
      if [ -n "$sid" ] && [ -s "$st" ]; then
        total=$(awk '{s+=$1} END {print s+0}' "$st")
        cat "$st" >>"$tmp"
      fi
      [ -n "$key" ] || key=$(grep -oE "$TICKET_RE" <<<"$title" | head -n1)
      if [ -n "$title" ] && [ "$total" -gt "$best" ]; then best=$total best_title=$title; fi
    done < <(jq -r --arg w "$ws" '.result.agents[] | select(.workspace_id==$w)
      | [(.agent_session.value // ""), (.terminal_title_stripped // "")] | @tsv' <<<"$agents")
    title=${best_title:-${label#"$num"}}
    [ -n "$key" ] && [[ $title != *"$key"* ]] && title="$key · $title"
    if [ -s "$tmp" ]; then
      "$HERDR" workspace report-metadata "$ws" --source herdr-context-space \
        --token "title=$num$title" --token "projects=$(rank_label <"$tmp")" >/dev/null 2>&1
    else
      "$HERDR" workspace report-metadata "$ws" --source herdr-context-space \
        --token "title=$num$title" --clear-token projects >/dev/null 2>&1
    fi
  done
  rm -f "$tmp"
}

# Rebuild one agent's counts from its whole transcript.
backfill() {
  local pane=$1 transcript=$2 sid
  sid=$(basename "$transcript" .jsonl)
  rm -f "$STATE_DIR/$sid"
  jq -r "$JQ_TOKENS"'
    select(.type == "assistant") | (.cwd // "") as $c
    | .message.content[]? | select(.type == "tool_use")
    | (.input | [toks] | map([$c, .] | @tsv) | .[]), "--call--\t"' \
    "$transcript" 2>/dev/null | names_from_tokens | merge_and_report "$pane" "$STATE_DIR/$sid"
}

refresh() {
  local pane sid transcript
  "$HERDR" agent list 2>/dev/null |
    jq -r '.result.agents[] | select(.agent == "claude") | [.pane_id, (.agent_session.value // "")] | @tsv' |
    while IFS=$'\t' read -r pane sid; do
      [ -n "$sid" ] || continue
      transcript=$(find "$HOME/.claude/projects" -name "$sid.jsonl" 2>/dev/null | head -n1)
      [ -n "$transcript" ] && backfill "$pane" "$transcript"
    done
  report_spaces
}

command -v jq >/dev/null 2>&1 || exit 0
mkdir -p "$STATE_DIR"

case "${1:-}" in
  refresh) refresh; exit 0 ;;
  spaces) report_spaces; exit 0 ;;
esac

[ -n "${HERDR_PANE_ID:-}" ] || exit 0
input=$(cat)
sid=$(jq -r '.session_id // empty' <<<"$input")
[ -n "$sid" ] || exit 0
{
  jq -r "$JQ_TOKENS"'(.cwd // "") as $c | (.tool_input // {}) | [toks] | map([$c, .] | @tsv) | .[]' <<<"$input"
  printf -- '--call--\t\n'
} | names_from_tokens | merge_and_report "$HERDR_PANE_ID" "$STATE_DIR/$sid"
report_spaces
exit 0

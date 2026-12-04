#!/usr/bin/env bash
# Sets up herdr with context-aware sidebar labels for Claude Code agents.
#
#   curl -fsSL https://raw.githubusercontent.com/george-aidonidis/herdr-setup/master/install.sh | bash
#   bash install.sh [--keep-config]      # from a clone
#
# Safe to run again: every step checks before it changes anything.
set -eu

BASE_URL="${HERDR_SETUP_BASE_URL:-https://raw.githubusercontent.com/george-aidonidis/herdr-setup/master}"
KEEP_CONFIG=0
[ "${1:-}" = "--keep-config" ] && KEEP_CONFIG=1

HOOK_DST="$HOME/.claude/hooks/herdr-context.sh"
SETTINGS="$HOME/.claude/settings.json"
HERDR_CFG="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml"
RC_MARKER="# herdr-automatic-rename: live tab naming hook"
STAMP=$(date +%Y%m%d%H%M%S)

say() { printf '==> %s\n' "$*"; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }

for cmd in curl git jq; do
  command -v "$cmd" >/dev/null 2>&1 || die "$cmd is required but not on PATH"
done

# Run from a clone: use the files next to this script. Piped from curl: $0 is
# "bash", so fetch them.
SRC=""
[ -f "$0" ] && [ -f "$(dirname "$0")/herdr-context.sh" ] && SRC=$(cd "$(dirname "$0")" && pwd)
fetch() { # fetch <file> <dest>
  if [ -n "$SRC" ]; then cp "$SRC/$1" "$2"; else curl -fsSL "$BASE_URL/$1" -o "$2"; fi
}

# 1. herdr
export PATH="$HOME/.local/bin:$PATH"
if command -v herdr >/dev/null 2>&1; then
  say "herdr: already installed ($(herdr --version 2>/dev/null))"
else
  say "herdr: installing"
  curl -fsSL https://herdr.dev/install.sh | sh
  command -v herdr >/dev/null 2>&1 || die "herdr installed but not on PATH; add ~/.local/bin to PATH and re-run"
fi

# 2. Claude Code integration: native session restore after a herdr restart.
say "herdr: Claude Code integration"
herdr integration install claude >/dev/null

# 3. Tab naming plugin
if herdr plugin list --json 2>/dev/null |
  jq -e '.result.plugins[] | select(.plugin_id == "herdr-automatic-rename")' >/dev/null 2>&1; then
  say "plugin: already installed"
else
  say "plugin: installing herdr-automatic-rename"
  herdr plugin install qu8n/herdr-automatic-rename --yes >/dev/null
fi

# 4. The plugin's shell hook renames a tab the moment a command starts.
shell_name=$(basename "${SHELL:-bash}")
case "$shell_name" in
  zsh)
    rc="$HOME/.zshrc"
    snippet='for _f in ${HOME}/.config/herdr/plugins/github-installations/herdr-automatic-rename-*/*/checkout/shell/hook.zsh(N) \
          ${HOME}/.config/herdr/plugins/github/herdr-automatic-rename-*/shell/hook.zsh(N); do
  source $_f; break
done'
    ;;
  *)
    rc="$HOME/.bashrc"
    snippet='for _f in "$HOME"/.config/herdr/plugins/github-installations/herdr-automatic-rename-*/*/checkout/shell/hook.bash \
          "$HOME"/.config/herdr/plugins/github/herdr-automatic-rename-*/shell/hook.bash; do
  [ -r "$_f" ] && { source "$_f"; break; }
done'
    ;;
esac
if [ -f "$rc" ] && grep -qF "$RC_MARKER" "$rc"; then
  say "shell hook: already in $rc"
else
  printf '\n%s\n%s\n' "$RC_MARKER" "$snippet" >>"$rc"
  say "shell hook: added to $rc"
fi

# 5. Context hook script
mkdir -p "$(dirname "$HOOK_DST")"
fetch herdr-context.sh "$HOOK_DST"
chmod +x "$HOOK_DST"
say "hook script: $HOOK_DST"

# 6. Register it in Claude Code settings, keeping every other setting.
mkdir -p "$(dirname "$SETTINGS")"
[ -s "$SETTINGS" ] || echo '{}' >"$SETTINGS"
if jq -e '[.hooks[]?[]?.hooks[]?.command // empty] | any(test("herdr-context\\.sh"))' "$SETTINGS" >/dev/null; then
  say "claude settings: hook already registered"
else
  cp "$SETTINGS" "$SETTINGS.bak-$STAMP"
  entry='{"hooks":[{"type":"command","command":"bash \"$HOME/.claude/hooks/herdr-context.sh\"","async":true,"timeout":5}]}'
  jq --argjson e "$entry" '.hooks.PostToolUse += [$e] | .hooks.SessionStart += [$e]' \
    "$SETTINGS" >"$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
  say "claude settings: hook registered (backup: $SETTINGS.bak-$STAMP)"
fi

# 7. herdr config
mkdir -p "$(dirname "$HERDR_CFG")"
tmp_cfg=$(mktemp)
fetch config.toml "$tmp_cfg"
if [ -f "$HERDR_CFG" ] && cmp -s "$tmp_cfg" "$HERDR_CFG"; then
  say "herdr config: already up to date"
elif [ -f "$HERDR_CFG" ] && [ "$KEEP_CONFIG" = 1 ]; then
  say "herdr config: kept yours (--keep-config); see config.toml in this repo for the sidebar rows"
else
  [ -f "$HERDR_CFG" ] && cp "$HERDR_CFG" "$HERDR_CFG.bak-$STAMP" && say "herdr config: backed up to $HERDR_CFG.bak-$STAMP"
  cp "$tmp_cfg" "$HERDR_CFG"
  say "herdr config: installed $HERDR_CFG"
fi
rm -f "$tmp_cfg"

# 8. Apply to a running herdr, and label agents that are already running.
if herdr status server >/dev/null 2>&1; then
  herdr server reload-config >/dev/null 2>&1 && say "herdr: config reloaded"
  bash "$HOOK_DST" refresh && say "herdr: labels refreshed for running agents"
fi

# 9. Claude Code plugins. Both commands are no-ops when already done.
if command -v claude >/dev/null 2>&1; then
  claude plugin marketplace add DietrichGebert/ponytail >/dev/null
  claude plugin install ponytail@ponytail >/dev/null
  say "claude plugin: ponytail ready"
else
  say "claude plugin: claude not on PATH, skipped ponytail"
fi

cat <<EOF

Done. Open a new shell (or: source $rc), then run: herdr
Start Claude Code inside a herdr pane; labels fill in after its first tool call.
EOF

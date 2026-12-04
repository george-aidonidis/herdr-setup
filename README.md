# herdr-setup

My [herdr](https://herdr.dev) setup: sidebar labels that say what each Claude Code agent is working on and in which repos, instead of folder and branch names.

```
Agents                                    Spaces
◐ Fix pagination on the orders page       ● [1] Fix pagination on the orders page
  web-app, api                              web-app, api
  ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌                    ● [2] ABC-123 · Retry failed webhooks
◐ ABC-123 Retry failed webhooks             api, worker
  api, worker
  ╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌╌
```

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/george-aidonidis/herdr-setup/master/install.sh | bash
```

Or from a clone: `bash install.sh`. Add `--keep-config` to leave an existing `~/.config/herdr/config.toml` alone.

Needs `curl`, `git`, `jq` and bash. Linux or macOS.

## Setting up a new container

1. Start the container. If it opens Claude Code automatically, exit it (`/exit` or `ctrl+d`), so Claude can be started again inside herdr.
2. Run the installer:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/george-aidonidis/herdr-setup/master/install.sh | bash
   ```

3. Load the shell hook it added, or open a new shell:

   ```sh
   source ~/.bashrc   # or ~/.zshrc
   ```

4. Start herdr, then start Claude Code in a pane:

   ```sh
   herdr
   claude
   ```

The sidebar labels fill in after Claude's first tool call.

Stopping and resuming the same container needs none of this: everything lives in your home directory, so running `herdr` brings it all back. Only a fresh container, with an empty home directory, needs the installer again.

## What it does

1. Installs herdr if it is missing.
2. Installs herdr's Claude Code integration (`herdr integration install claude`), so agents resume after a herdr restart.
3. Installs the [herdr-automatic-rename](https://github.com/qu8n/herdr-automatic-rename) plugin, and its shell hook in `~/.bashrc` or `~/.zshrc`. It names tabs after the agent's task.
4. Copies `herdr-context.sh` to `~/.claude/hooks/` and registers it as a `PostToolUse` and `SessionStart` hook in `~/.claude/settings.json`. Other settings are kept.
5. Installs `config.toml` as `~/.config/herdr/config.toml`. An existing file is backed up first.
6. If herdr is running, reloads the config and labels the agents already running.
7. Installs the [ponytail](https://github.com/DietrichGebert/ponytail) Claude Code plugin (`claude plugin install ponytail@ponytail`), if `claude` is on PATH.

Every step checks before it changes anything, so running it again is safe.

## How the labels work

herdr only knows a pane's working directory. When Claude starts in a parent folder and works in several repos below it, the folder name and its branch say nothing about the work.

`herdr-context.sh` runs after every Claude Code tool call. It takes the file paths in the tool's input, finds the git repo each one belongs to, and counts it for that session. It then reports herdr tokens:

| Token | Where | Value |
|---|---|---|
| `$project` | agent row | Repos this agent touched, most-used first, at most 3. Repos under 20% of the top one are dropped as one-off looks. |
| `$sep` | agent row | A dim divider line between agents. |
| `$title` | space row | Task title of the space's busiest agent. A ticket key like `ABC-123` from any of its agents goes in front. Falls back to the space name. |
| `$projects` | space row | Repos of all agents in the space, ranked the same way. |

Repos are ranked by use over the whole session, not by what the agent is doing right now.

Counts live in `~/.local/state/herdr-context/`. `herdr-context.sh refresh` rebuilds them from Claude's transcripts.

## Customise

- Colours, bold, and row layout: `[ui.sidebar.agents]` and `[ui.sidebar.spaces]` in `~/.config/herdr/config.toml`, then `herdr server reload-config`.
- Separator between repos, divider style, max repos shown: the variables at the top of `~/.claude/hooks/herdr-context.sh`.

## Uninstall

1. Remove the two `herdr-context.sh` entries from `~/.claude/settings.json`.
2. Delete `~/.claude/hooks/herdr-context.sh` and `~/.local/state/herdr-context/`.
3. Restore your herdr config from the `config.toml.bak-*` backup.
4. Remove the plugin as its README describes, and the `herdr-automatic-rename` block from your shell rc file.
5. `claude plugin uninstall ponytail@ponytail` and `claude plugin marketplace remove ponytail`.

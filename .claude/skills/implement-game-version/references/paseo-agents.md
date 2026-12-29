# Paseo agents for /implement-game-version

Read this only when the approved plan uses Paseo agents (work split across layers). A small plan uses one background
fork and doesn't need it.

- **Workspace:** this worktree, local isolation. Never a new worktree: it would start from the last commit and miss
  this version's work.
- **Profile:** call `list_profiles` first and use the profile the user names or whose notes fit. If there are none,
  use `claude/opus` and tell the user.
- **Model:** Opus at medium effort: `claude/opus` with the medium thinking option (`settings.thinkingOptionId`; check
  the exact id with `inspect_provider` if unsure).
- **Mode:** `acceptEdits`. Never `bypassPermissions` unless the user asks for it.
- **Labels:** `layer:world`, `layer:rail`, `layer:ui` (the CLAUDE.md "Agents" table says which files each owns).
- **Prompt:** must stand alone, since a Paseo agent starts without this conversation: the brief from
  `design/cache/<ver>/<date>_agents.md` (requirements text, plan, ownership, Rules, the Thoughts-for-later rule).
- **Finishing:** `notifyOnFinish: true`, then end the turn and wait for the notification; don't poll.
- **Follow-ups:** `send_agent_prompt` (use `queue` when the message must arrive); the agent keeps its context.
- **Fallback:** if the Paseo tools are missing or `claude` isn't available, use `Agent` forks instead and tell the
  user. Never block on Paseo.

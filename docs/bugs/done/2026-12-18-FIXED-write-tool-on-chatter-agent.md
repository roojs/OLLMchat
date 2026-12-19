# Write instructions on Chatter (no editor)

**Status:** ✅

## User decisions required

None.

## User reported

- After switching to **Chatter** and sending a query, the outbound system message still included the `<<write>>` tool instructions even though the code editor pane is hidden.

## Success scenario

- On agents with `has_editor == false` (Chatter, Just Ask), `edit_mode` is inactive: no `<<write>>` block in the system message, no always-on capture/apply.
- On editor agents (code assistant, Agent Pi, skills), behavior unchanged.

## Current behavior

- `edit_mode` registers with `active` default **true** and is not in Settings tool toggles.
- `ChatBase.system_message()` appends every **active** tool `system_message`, including `edit_mode`’s write syntax.

## Codebase observed behavior

- [`libollmchat/Agent/Factory.vala`](../../../libollmchat/Agent/Factory.vala) — `has_editor` default false; coder factories set true.
- [`liboctools/EditMode/Request.vala`](../../../liboctools/EditMode/Request.vala) — always-on listener did not check `tool.active`.

## Proposed fix

✔️ Sync `edit_mode.active` from `get_active_agent().has_editor` on session switch, agent activate, and desktop startup after tools register.

✔️ Skip always-on parser/apply when `!tool.active`.

✔️ Chatter `register_config` forbids `write_file` and `edit_mode` for new configs.

## LLM

- ✔️ Applied 2026-12-18.
- ✅ 2026-12-19: user asked to archive ticked reports out of `docs/bugs/`.

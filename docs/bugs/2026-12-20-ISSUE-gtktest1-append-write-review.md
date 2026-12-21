# gtktest1 append test: write, stacked history, and review diff wrong

**Status:** ⏳

### User decisions required

- 💩 Approve **Proposed fix → Phase 1** scratch hooks + harness green, before **Phase 3** product edits.

### User reported

- 🔷 Append ten lines to an existing ~25-line test file using the write/edit tool; the run made a complete mess of that file.
- 🔷 After the turn, the editor showed one green line at the top and the rest white; the diff should run from the unapproved baseline at the start of the flow to the final disk text.
- 🔷 Write without `SEARCH` on an existing file should not do anything; it should produce an error that matches the specification (whole-file body is only for creating a file).
- 🔷 One bug report for this test run — not a pile of separate tickets or a merge into older closed reports.

### Conclusions (gtktest1 session)

- **Review used the wrong backup** — `approve_id` = newest pending row; paint **oldest unreviewed → disk**.
- **Bare `<<write>>` on existing** — applied when it must error; model got **`All changes were applied.`**
- **Five pending rows from `bash`** — expected; not a bug.
- **Write-fail + stream tail** — stream **`pause`** ✔️ ([agent stream pause](2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md)).

### Success scenario

- Session **`2026-12-20-11-43-57`** on `gtktest1/testing_file.txt` can be re-run (or replayed from harness) and:
  - Bare `<<write>>` on the existing path fails with a **multi-line** tool reply (rejects whole-file body, explains SEARCH/REPLACE); no truncate; no success summary for that block.
  - Review diff: **oldest unreviewed backup → current disk** (e.g. 25 → 35 lines, ten green lines at EOF), not newest backup (**43324**, 13 lines).
  - After disk changes while review is open, editor text matches disk; `FileHistory.parts` use the same baseline rule.
- After stream **`pause`**: failure → **`pause(false, false)`**; success → **`pause(false)`** replays trailing bytes.

### Current behavior

- What you said
  - Tooling test: append ten lines via write on `testing_file.txt`.
  - Review UX wrong (one green line at top); bare write on existing must error.
- Tool calls (session order, Agent Pi `2026-12-20-11-43-57`)
  - `read` — `testing_file.txt`
  - `bash` — line count, append ten lines, revert attempts, newline fix, more checks
  - `<<write>>` — body only from “Line twenty-three…” through “Line thirty-five…”, **no** `SEARCH`
  - `bash` after flush and after model noticed truncation — prepend lines 1–22 (`cat` + `mv`)
- Observable outcome
  - Bare write **`applied`**; staged text **13 lines**; flush then **`All changes were applied.`**
  - Pending `file_history` **43320–43324** (all `reviewed = 0`); backup **43324** = 13 lines; disk later **35 lines**; `approve_id` = **43324**
  - Review bar **one hunk**; buffer **35 lines**; **line 1 green**, rest white
  - Oldest **43320** (25 lines) vs disk (35) = correct EOF append; newest **43324** vs disk = wrong prefix-restore story
  - `event.project.invalidate_cache` after prepend; no second `file.read` when review parts already painted

### Codebase observed behavior

- [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) — `parts.size == 0` whole-file **`applied`** on existing files.
- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) — **`All changes were applied.`** when all changes report `applied`.
- Stream **`pause(bool)`** — [2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md](2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md).
- [`ollmfilesd/FileWithHistory.vala`](../../ollmfilesd/FileWithHistory.vala) — `approve_id` was **newest** pending row; product uses **oldest** (`ORDER BY id ASC`).
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) — `rebuild_parts(history)` diffs **that** row’s backup vs disk.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) — `FileHistory.parts(approve_id)`; invalidate may skip `file.read` when `change_view.parts` non-empty.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) — tag span from line range vs full `hunk_add` text (check after baseline fix).
- Spec [**2.2**](../../specifications/file-02-agent-editing-flow.md) / [**2.3**](../../specifications/file-02-agent-editing-flow.md) — create vs `SEARCH`/`REPLACE`; end-of-response save for existing files.

### Debugging

#### Current debug output

- Session — `~/.local/share/ollmchat/history/2026/12/20/11-43-57.json`
- DB — `~/.local/share/ollmchat/files.sqlite` (`filebase` 113069, rows 43320–43324)
- Backups — `~/.cache/ollmchat/edited/2026-12-20-43320`…`43324-testing_file.txt`
- Log — `~/.cache/ollmchat/ollmchat.debug.log` (11:44–11:45, `FileHistory.parts`, `invalidate_cache`)
- Screenshot — `/tmp/ollmchat-review.png`

#### Debug code added (remove when complete)

None.

### Proposed fix

**Stream `pause`:** ✔️ — edit apply uses **`pause`**; flush already omits **`All changes were applied.`** when every change failed. This report: bare write + review baseline.

Workflow: **harness repro → scratch hooks → approve → ship → re-run live**.

**Phase 0 — Reproduce** ✔️
- **R1** ✔️ — `meson test test-review-gtktest1-bare-existing`.
- **R2** ✔️ — `test-review-gtktest1-review-baseline` (oldest **43320**, ten green lines at EOF) and `test-review-gtktest1-review-newest` (newest **43324**, line 1 only).

**Phase 1 — Scratch hooks** ⏳
- `apply_changes` reject bare existing (scratch).
- `parts_for_oldest_pending` (scratch) vs `approve_id`.

**Phase 2 — Approve** (**💩** above).

**Phase 3 — Apply** ⏳
- ✔️ [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) — reject bare body on existing.
- ✔️ [`ollmfilesd/FileWithHistory.vala`](../../ollmfilesd/FileWithHistory.vala) — `approve_id` = oldest `reviewed = 0` row (`ORDER BY id ASC`).
- ⏳ Invalidate reload per [**2.3**](../../docs/specifications/file-02-agent-editing-flow.md) when disk moves under open review.
- ⏳ [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) — copy for create-only bare body (see Phase **5** for optional `overwrite=yes`).
- ✔️ **`pause`** on apply window.

**Phase 4 — Re-run** — drop R1 `should_fail`; gtktest1 manual replay.

**Phase 5 — `overwrite=yes` on `<<write>>` (later, after gtktest1 close)** ⏳
- 🔷 **Product (not started)** — support `<<write file="PATH" overwrite="yes">>` so an intentional whole-file replace on an existing path is allowed; without it, keep today’s reject + SEARCH/REPLACE guidance. Wire attr in [`ActionBlock`](../../libocmarkdown/ActionBlock.vala) / [`EditMode.Tool`](../../liboctools/EditMode/Tool.vala) / [`FileChange.apply_changes`](../../libocfiles/FileChange.vala); mention in tool help and in the rejection blurb.
- 🔷 **LLM check** — after that ships, run several models with the updated text; see whether they use `overwrite=yes` only for real full replace, not on mistaken bare append (gtktest1-style). Tune wording before treating Phase 5 as done.

### LLM

- ℹ️ Two issues (2026-12-21): **this file** — wrong backup, bare write; **stream `pause(bool)`** — ✔️ [pause report](2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md).
- ℹ️ Session `fid` `2026-12-20-11-43-57`, model `qwen4:latest`, project `/home/alan/gitlive/gtktest1`.
# gtktest1 append test: write, stacked history, and review diff wrong

**Status:** ⏳

### User decisions required

- 💩 Block `bash` from writing project file contents during Agent Pi edit turns, or only coalesce daemon `file_history` when outside writes happen?
- 💩 Pending review diff: paint **oldest unreviewed backup → current disk** for this visit, or one collapsed history row per chat response?

### User reported

- 🔷 Append ten lines to an existing ~25-line test file using the write/edit tool; the run made a complete mess of that file.
- 🔷 After the turn, the editor showed one green line at the top and the rest white; the diff should run from the unapproved baseline at the start of the flow to the final disk text.
- 🔷 Write without `SEARCH` on an existing file should not do anything; it should produce an error that matches the specification (whole-file body is only for creating a file).
- 🔷 One bug report for this test run — not a pile of separate tickets or a merge into older closed reports.

### Success scenario

- Session **`2026-12-20-11-43-57`** on `gtktest1/testing_file.txt` can be re-run (or replayed from harness) and:
  - Bare `<<write>>` on the existing path fails with **`Existing file requires SEARCH/REPLACE.`**; no truncate to 13 lines; turn summary does not claim **`All changes were applied.`** for that block.
  - A correct append (10 lines at EOF via `SEARCH`/`REPLACE`) leaves one logical pending round to review: diff from **session-start baseline** (oldest unreviewed backup) to **current disk** — ten green lines at the end, not “restore 22 lines at top” from a bad intermediate backup.
  - Review paint highlights every line in an insert hunk; after disk changes while review is open, editor text and `FileHistory.parts` match current disk vs baseline (no stale 43324 backup vs 35-line disk).
  - Outside `bash` edits during the turn do not leave five separate unreviewed `file_history` rows for one user review visit — mechanism per **💩** above.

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
  - Pending `file_history` **43320–43324** (all `reviewed = 0`); backup **43324** = 13 lines; disk later **35 lines** after `bash` repair; `approve_id` = newest row **43324**
  - Review bar **one hunk**; buffer **35 lines**; **line 1 green**, rest white
  - Oldest backup **43320** (25 lines) vs disk (35 lines) = **10-line append at EOF** (expected); newest backup vs disk = wrong “prefix restore” story
  - `event.project.invalidate_cache` after prepend; no second `file.read` on that path when review parts already painted

### Codebase observed behavior

- [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) — `parts.size == 0` whole-file **`applied`** on existing files; `REPLACE` without `SEARCH` row errors only when a `REPLACE` row exists.
- [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) — bare body routed as `edit.replacement`; copy says whole-file replace is for **create**.
- [`liboctools/EditMode/Stream.vala`](../../liboctools/EditMode/Stream.vala) — **`All changes were applied.`** when all changes report `applied`.
- [`ollmfilesd/FileWithHistory.vala`](../../ollmfilesd/FileWithHistory.vala) — `approve_id` = **newest** pending row.
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `rebuild_parts` — diffs that row’s backup vs disk.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) — `FileHistory.parts(approve_id)`; invalidate may skip `file.read` when `change_view.parts` non-empty.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala) — tag span from line range vs full `hunk_add` text (suspect partial green paint).
- Spec [**2.2**](../../specifications/file-02-agent-editing-flow.md) / [**2.3**](../../specifications/file-02-agent-editing-flow.md) — create vs `SEARCH`/`REPLACE`; one staged save per response; outside writes noted separately.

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

Ordered work for **this** test suite only. Older stacked-review work stays in [`2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md) (not merged here).

**1. Reject bare body on existing file** — [`libocfiles/FileChange.vala`](../../libocfiles/FileChange.vala) `apply_changes`:

```vala
			if (this.parts.size == 0) {
				if (this.file.id >= 0
					|| GLib.FileUtils.test(this.file.path, GLib.FileTest.EXISTS)) {
					this.result = "Existing file requires SEARCH/REPLACE.";
					this.has_error = true;
					this.completed = true;
					return;
				}
				…
```

- Align [`liboctools/EditMode/Tool.vala`](../../liboctools/EditMode/Tool.vala) instructions: bare body only for **new** paths.

**2. Harness for gtktest1 shape** — extend edit-mode or [`tests/review-flow-test.vala`](../../tests/review-flow-test.vala): existing path + bare write → error; optional replay oldest-backup vs disk → one EOF hunk.

**3. Review baseline and reload** — per **💩**: `rebuild_parts` / queue uses oldest pending backup vs disk; on `invalidate_cache` reload disk when path is in review (respect live-write rules in [**2.3**](../../specifications/file-02-agent-editing-flow.md)). Fix `ChangeView` paint if line ranges under-tag inserts.

**4. Outside writes in one turn** — per **💩**: tool policy and/or daemon coalescing so one visit does not stack five pending rows from `bash` thrash.

### LLM

- ℹ️ **Single active report** for the 2026-12-20 gtktest1 append test. Reverted merge into [`2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md); do **not** fold into **done/** closed bugs.
- ℹ️ Removed split reports `2026-12-20-ISSUE-bare-write-on-existing-file.md` and `2026-12-20-ISSUE-gtktest1-append-session-failure-set.md` (F1–F7 taxonomy dropped).
- ℹ️ Session `fid` `2026-12-20-11-43-57`, model `qwen4:latest`, project `/home/alan/gitlive/gtktest1`.
- ℹ️ Related open (pointer only): [stacked modified chunk approval](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). Related closed: [always-on write stream](done/2026-12-04-CLOSED-always-on-write-stream-to-tool.md).
- ℹ️ `docs/bug-fix-process.md`, `docs/guide-to-writing-bug-reports.md`.
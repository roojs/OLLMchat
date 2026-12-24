# gtktest1 append test: write, stacked history, and review diff wrong

**Status:** ✔️ code + meson; ⏳ you confirm on real gtktest1 (see below)

### User decisions required

None.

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
  - Bare `<<write>>` on the existing path fails with a brief **Rejected:** reply (path, nothing written, SEARCH/REPLACE vs create-only); no full hunk tutorial in the error; no truncate; no success summary for that block.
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
- [`ollmfilesd/FileWithHistory.vala`](../../ollmfilesd/FileWithHistory.vala) — `approve_id` = **newest** pending row; paint uses **`FileHistory.parts(..., oldest_pending=true)`**.
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) — `rebuild_parts(history)` diffs **that** row’s backup vs disk.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) — paint uses `oldest_pending`; invalidate reloads disk before repaint (was: skip `file.read` when parts already painted).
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

**Automated (meson)** ✔️
- `test-review-gtktest1-bare-existing` — bare body on existing file → error, buffer unchanged.
- `test-review-gtktest1-review-baseline` — stacked pending rows; paint oldest → disk, `approve_id` stays newest.
- `test-review-gtktest1-review-legacy-parts` — direct `parts(newest, false)` still matches old wrong baseline (regression guard).

No gtktest1 meson test yet for **bash changing disk while review is open** (prepend step in session `2026-12-20-11-43-57`); other review tests hit `invalidate_cache` in different shapes only.

**Product** ✔️
- Reject bare `<<write>>` on existing ([`FileChange.apply_changes`](../../libocfiles/FileChange.vala)); stream **`pause`** ([pause report](2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md)).
- Review paint via [`FileHistory.parts(..., oldest_pending=true)`](../../ollmfilesd/FileHistory.vala) ([`SourceView`](../../liboccoder/SourceView.vala), [`Stream`](../../liboctools/EditMode/Stream.vala)).
- Invalidate: reload disk then repaint when file changed under review ([`SourceView`](../../liboccoder/SourceView.vala)).
- Tool help: body-only `<<write>>` is create-only ([`EditMode.Tool`](../../liboctools/EditMode/Tool.vala)).

**Confirm in the app (optional close-out)** — not “we forgot to run meson”:
- Open gtktest1, repeat the append/review flow (or the bad session) once in the real UI/daemon and eyeball diff + prepend-while-review if you care about that path. Mark this report ✅ when you’re satisfied.

**Later — `overwrite=yes` on `<<write>>`** ⏳
- 🔷 **Product (not started)** — support `<<write file="PATH" overwrite="yes">>` so an intentional whole-file replace on an existing path is allowed; without it, keep today’s reject + SEARCH/REPLACE guidance. Wire attr in [`ActionBlock`](../../libocmarkdown/ActionBlock.vala) / [`EditMode.Tool`](../../liboctools/EditMode/Tool.vala) / [`FileChange.apply_changes`](../../libocfiles/FileChange.vala); mention in tool help and in the rejection blurb.
- 🔷 **LLM check** — after that ships, run several models with the updated text; see whether they use `overwrite=yes` only for real full replace, not on mistaken bare append (gtktest1-style). Tune wording before treating Phase 5 as done.

### LLM

- ℹ️ Two issues (2026-12-21): **this file** — wrong backup, bare write; **stream `pause(bool)`** — ✔️ [pause report](2026-12-21-ISSUE-agent-stream-buffer-hold-replay.md).
- ℹ️ Dec 21 gtktest1 retest crash (correct write, editor abort): [review diff crash](done/2026-12-21-FIXED-review-diff-utf8-crash-gtktest1.md) — closed.
- ℹ️ Dec 22 gtktest1 append: review bar green, source view not highlighted: [review source view missing green](done/2026-12-22-FIXED-review-source-view-missing-green.md) — closed.
- ℹ️ Session `fid` `2026-12-20-11-43-57`, model `qwen4:latest`, project `/home/alan/gitlive/gtktest1`.
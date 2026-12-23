# Review source view stays unhighlighted after an append write

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 Last session appended content to the file, but the green area did not get highlighted on the source view.
- 🔷 The review bar did get a green marker area, but the source view did not.
- 🔷 Opening the last edited file, which still had a pending approval, showed the review bar. The source view did not paint the pending change.

### Success scenario

- After the same gtktest1 append, the review bar shows the pending hunk.
- The source view paints the added lines green.
- Unchanged lines stay unhighlighted.
- Opening the last edited file while that approval is still pending paints the same pending hunk in the source view.

### Current behavior

- What you said
  - Okay, we're doing some testing of the right tool, so you need to use that um to make modifications. Um, I need you to start off by adding ten lines to the end of this file you must use the write tool do you use bash to edit the file
- Tool calls
  - `read` — `/home/alan/gitlive/gtktest1/testing_file.txt`
  - `bash` — `true`
  - `read` — `/home/alan/gitlive/gtktest1/testing_file.txt`
  - `bash` — `wc -l testing_file.txt`
  - `bash` — `true`
  - `<<write>>` SEARCH/REPLACE appending after `Line twenty-nine`
  - `bash` — `wc -l testing_file.txt && tail -11 testing_file.txt`
  - `bash` — `true`
- Observable outcome
  - Disk file is 40 lines.
  - Lines 30–40 are the new append.
  - Review bar became visible with one hunk.
  - Source view did not show the green highlight.
- Startup restore, 2026-12-23 morning
  - The last edited file opened.
  - That file still had a pending approval.
  - The review bar showed the pending review.
  - The source view did not paint the pending change.

### Codebase observed behavior

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala)
  - Draws the green map band from each part’s `new_line_start` / `new_line_end`.
  - Does not need source-buffer marks.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `show_pending_diff` loads `FileHistory.parts`.
  - When `!file.pending_update`, it clears parts, `yield file.read()`, then `ChangeView.proposal` + `ChangeView.apply`.
  - Invalidate starts `show_pending_diff` after `check_changed`. Disk reload is inside paint.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala)
  - `apply` writes the proposal into the editor buffer.
  - Adds `diff-add` tags and source marks on added lines.
- [`libocfiles/File.vala`](../../libocfiles/File.vala)
  - `read` calls `buffer.replace_text`.
  - That replaces buffer text and drops tags/marks.
- [`liboccoder/AgentPi/Factory.vala`](../../liboccoder/AgentPi/Factory.vala)
  - Startup restore calls `restore_active_state`, then `editor.open_file` on the last active file.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `open_file` yields `review_files.refresh`, then `sync_pending`, then `show_pending_diff`.
  - `sync_pending` can show the review bar before the source buffer is tagged.
  - `opening_file` skips `review_files.refreshed` paints during open.
  - `event.project.invalidate_cache` can still start `show_pending_diff` during open.
  - A stale `show_pending_diff` still `yield file.read()` after a newer paint has started. `replace_text` then drops tags. The stale run returns on the serial check and does not `apply`.

### Debugging

#### Current debug output

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-22 10:37, app `--debug`.

```
10:37:28.008: notification method=event.project.invalidate_cache
10:37:28.094: review queue files=1 visible=true
10:37:28.118: id=55 method=FileHistory.parts
10:37:28.173: hunk_remove trace where=client-rpc path=…/testing_file.txt part_count=1 pi0=0 rem0_valid=1 rem0_len=0
10:37:28.173: id=56 method=File.read
10:37:28.176: id=58 method=File.read
10:37:28.214: review bar visible=true files=1 parts=1 hunks=1
10:37:28.214: id=59 method=FileHistory.parts
10:37:28.275: id=61 method=File.read
10:37:28.279: review bar visible=true files=1 parts=1 hunks=1
```

- **This machine, 2026-12-23 afternoon** — live Dec 22/23 client and daemon logs are gone. Current `~/.cache/ollmchat/ollmchat.debug.log` and `files.sqlite` are from 2026-12-18. `/home/alan/gitlive/gtktest1` is not present.

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
10:37:28.002: id=50 method=File.rpc_write
10:37:28.118: id=55 method=FileHistory.parts
10:37:28.133: hunk_remove trace where=daemon-built path=…/testing_file.txt part_index=0 rem_valid=1 rem_len=0
10:37:28.214: id=59 method=FileHistory.parts
```

#### Debug code added (remove when complete)

None.

### Proposed fix

Root cause: `show_pending_diff` only called `file.read()` when `change_view.parts` was already non-empty (`repaint`). After disk changed with an empty part list (first paint or after `replace_text` wiped marks), proposal/apply ran on a stale or plain buffer so the review bar (line numbers from RPC parts) could disagree with the source buffer (no `diff-add` marks). A second `File.read()` in the invalidate handler before `show_pending_diff` made races worse without guaranteeing a reload inside paint.

#### ✔️ `liboccoder/SourceView.vala` — one disk sync inside `show_pending_diff`

When `!file.pending_update`, always clear parts and `yield file.read()` before `proposal`/`apply` (not only when `repaint`).

#### ✔️ `liboccoder/SourceView.vala` — load RPC parts unless staged parts are in use

Replace `if (!file.pending_update && file_map…)` with `else if (file_map…)` after the staged-parts branch so a pending file with empty `staged_parts` still loads `FileHistory.parts`.

#### ✔️ `liboccoder/SourceView.vala` — invalidate defers reload to paint

Remove the `file.read()` callback before `show_pending_diff.begin` on `event.project.invalidate_cache` (keep `check_changed`, `get_modified`, and `writing_live` guards).

#### ✔️ `tests/review-flow-test.vala` — append hunk line range

`gtktest1_append_hunk`: set `old_line_end = line_start - 1` (insert-only encoding), matching [`Differ`](../../libocfiles/Diff/Differ.vala) ADD patches.

#### ✔️ `liboccoder/SourceView.vala` — startup / open race

- `opening_file`: skip `review_files.refreshed` → `show_pending_diff.begin` while `open_file` runs (only the yielded paint at end of open).
- `pending_paint_serial`: overlapping `show_pending_diff` calls drop off after `yield` so a stale run cannot `file.read()` and return without `apply`.

### LLM

- ℹ️ Session `2026-12-22-10-36-46`, project `/home/alan/gitlive/gtktest1`, file `testing_file.txt`, model `qwen4:latest`.
- ℹ️ History row **43327** pending.
  - Backup 29 lines / 1788 bytes.
  - Disk after write 40 lines / 2464 bytes, no trailing newline.
- ℹ️ Crash report closed: [review diff UTF-8](done/2026-12-21-FIXED-review-diff-utf8-crash-gtktest1.md).
  - This run painted the review bar.
  - This run did not SIGABRT.
- ℹ️ Running `/usr/bin/ollmchat` and `/usr/bin/ollmfilesd` are the 10:34 install.
  - Source debug traces were removed at 10:36.
  - This run still printed leftover `hunk_remove trace` from those binaries.
- ℹ️ `file_diff_part` checksum for 43327 is SHA256 of empty input (`e3b0c442…`).
  - Current `update_sum` hashes `hunk_remove + "\0" + hunk_add`.
  - That DB value is unexplained.
  - Paint uses line numbers and hunk text, not the stored checksum.
- ℹ️ Harness `test-review-gtktest1-review-baseline` on the 10:34 binary failed `editor line count` after `bar_parts=1`.
  - Stub hunk uses `old_line_end == old_line_start` with empty `hunk_remove`.
  - Daemon ADD encoding uses `old_line_end = old_line_start - 1`.
- 🚫 `ChangeView.apply` never ran — RPC parts and bar paint ran; gaps were read/repaint timing, not wrong buffer instance.
- ✔️ **2026-12-23** — `show_pending_diff` read disk only when `repaint` (`parts.size > 0`); first paint after external write skipped reload (see **Proposed fix**). `pending_update` with empty `staged_parts` skipped `FileHistory.parts` RPC. Invalidate double-read removed.
- ✔️ Harness stub `old_line_end = line_start` (wrong insert encoding) failed `editor line count`; fixed to `line_start - 1`.
- ✔️ **2026-12-23 (startup)** — Green bar, plain source on restore: `open_file` → `review_files.refresh` fired `refreshed` → concurrent `show_pending_diff`; one path updated the bar, another could `read` and bail leaving no tags. `opening_file` + `pending_paint_serial` applied.
- ℹ️ Confirm: rebuild, gtktest1 startup restore, append-after-write in the app.
- ℹ️ **2026-12-23 afternoon** — user restated the restore symptom. No live gtktest1 data, session, or Dec 22/23 debug logs on this host.
- ℹ️ `/usr/bin/ollmchat`, `/usr/bin/ollmfilesd`, and `build/ollmapp/ollmchat` on this host are 2026-12-18 16:06. `liboccoder/SourceView.vala` is 2026-12-23 11:47. A run of those binaries would not include the morning paint changes.
- 💩 Remaining hole after the applied serial check: `pending_paint_serial` is tested after `yield file.read()`. An older paint can finish `File.read` / `replace_text` after a newer paint has already tagged the buffer, then return without `apply`. Review bar parts from the newer paint stay; source marks are gone.
- 💩 `opening_file` does not block the invalidate-cache path, so restore can still overlap two paints.
- ⏳ Need a rebuilt binary and a pending last-file restore to confirm whether the morning fix holds, or whether the stale `file.read()` wipe is the remaining cause.

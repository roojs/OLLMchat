# Review source view stays unhighlighted after an append write

**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 Last session appended content to the file, but the green area did not get highlighted on the source view.
- 🔷 The review bar did get a green marker area, but the source view did not.

### Success scenario

- After the same gtktest1 append, the review bar shows the pending hunk.
- The source view paints the added lines green.
- Unchanged lines stay unhighlighted.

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

### Codebase observed behavior

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala)
  - Draws the green map band from each part’s `new_line_start` / `new_line_end`.
  - Does not need source-buffer marks.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `show_pending_diff` loads `FileHistory.parts`.
  - May `file.read()`, then `ChangeView.proposal` + `ChangeView.apply`.
  - Invalidate reload calls `file.read()` and then `show_pending_diff`.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala)
  - `apply` writes the proposal into the editor buffer.
  - Adds `diff-add` tags and source marks on added lines.
- [`libocfiles/File.vala`](../../libocfiles/File.vala)
  - `read` calls `buffer.replace_text`.
  - That replaces buffer text and drops tags/marks.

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

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
10:37:28.002: id=50 method=File.rpc_write
10:37:28.118: id=55 method=FileHistory.parts
10:37:28.133: hunk_remove trace where=daemon-built path=…/testing_file.txt part_index=0 rem_valid=1 rem_len=0
10:37:28.214: id=59 method=FileHistory.parts
```

#### Debug code added (remove when complete)

None. Investigation parked.

### Proposed fix

None yet. Parked at user request.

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
- 💩 Hypothesis: `ChangeView.apply` never tagged the visible buffer.
- 💩 Hypothesis: a later `File.read` / `replace_text` wiped the marks after the bar had already drawn from part line numbers.
- 💩 Hypothesis: `show_pending_diff` painted a buffer that is not `source_view.buffer`.
- ⏳ Parked 2026-12-22: user asked to close the crash report, keep this as a new report, and deal with it later.
- ✔️ Temporary paint-boundary debug was added and then removed.

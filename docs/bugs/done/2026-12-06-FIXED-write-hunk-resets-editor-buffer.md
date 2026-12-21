# SEARCH/REPLACE resets the whole editor buffer
**Status:** ✅

### User decisions required

- None.

### User reported

- 🔷 “It looks suspiciously like we are taking the whole contents and then updating all of the contents, rather than finding the contents of the buffer and replacing that specific bit in the buffer.”
- 🔷 “That is not how you would do it. It would be a massive UI problem.”
- 🔷 “Contents was supposed to be what plain was. Why are we doubling up the methods”
- 🔷 “We don't need two methods doing the same thing and I rejected the word plain because it didn't mean anything”
- 🔷 “Um, are you altering the general behaviour in terms of outside of the specification here”
- 🔷 “So you're basically destroying the application to try and fix a bug, are you”
- 🔷 “You must make changes within the scope of the specification which was written after a lot of hard work trying to get it to behave correctly. Now if you're changing the behaviour, you're breaking it”
- 🔷 “Okay, that looks a little less uh damaging”
- 🔷 “Um rather than hacking up my code with loads of debugging and half hearted hacks at efforts, can you try and create an offline test of this rather than modifying the live code”
- 🔷 “Are you hacking my code yet again rather than offline code testing and proposing”

### Success scenario

- **A successful partial edit changes only the matched ranges.**
  - The open editor keeps the same buffer.
  - A selection, caret, or source mark outside those ranges stays attached to the same text, even when its offset shifts.
  - The normal save and review refresh do not reset that buffer afterward.
- **A failed block has no partial effect.**
  - If a later hunk does not match uniquely, neither the buffer nor the file receives earlier hunks from that block.
- **An open review stays a review.**
  - Red removal lines are display text. They are never searched or sent to the server as file contents.
  - Refreshing the review updates its changed spans without discarding unrelated editor state.
  - A `contents()` read leaves those red lines in the editor.

### Current behavior

- **Focused reproduction before the range update**
  - Select text outside two edited ranges and put a named mark at that selection.
  - Replace the entire GtkSource buffer with the edited text.
  - The selection disappears and the mark moves to offset zero, even though its text has not changed.
- **2026-12-19 session `17-55-59`**
  - Open file `gtktest1/testing_file.txt`. Later SEARCH/REPLACE writes went through review paint and `File.read`.
  - The last block was a delete of about twenty lines. The tool reported that all changes were applied.
  - The editor did not show that delete. The file on disk is 25 wrong lines.

### Codebase observed behavior

- **The matcher already finds the exact range** — [`libocfiles/FileChange.vala`](../../../libocfiles/FileChange.vala) splices each match into a working copy. A later hunk can match text from an earlier one.
  - Phase 1 publishes a successful batch with `apply_ranges` rather than `replace_text`.
- **An existing type already carries the range** — [`libocfiles/FileChange.vala`](../../../libocfiles/FileChange.vala) has `start`, `end`, and `replacement`. The coordinates are 1-based lines with an exclusive end.
  - [`libocfiles/FileChangePart.vala`](../../../libocfiles/FileChangePart.vala) holds a parsed row before it has a location. [`libocfiles/FileDiffPart.vala`](../../../libocfiles/FileDiffPart.vala) represents a review hunk with old and new ranges and approval state.
- **Open-file staging matches `contents()` and keeps the painted buffer** — [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) `apply_action()` no longer `replace_text(before)` when review paint makes `get_text()` differ.
  - [`liboccoder/GtkSourceFileBuffer.vala`](../../../liboccoder/GtkSourceFileBuffer.vala) `apply_ranges()` skips `diff-remove` lines while counting LF source lines.
- **`contents()` is a getter** — [`libocfiles/FileBuffer.vala`](../../../libocfiles/FileBuffer.vala) documents source text with red review lines left out.
  - GTK `contents()` skips `diff-remove` lines while building the string. It leaves those lines in the buffer.
  - [`get_text`](../../../liboccoder/GtkSourceFileBuffer.vala) still returns the painted buffer.
  - Callers include matching, [`Stream.flush`](../../../liboctools/EditMode/Stream.vala), [`save_file`](../../../liboccoder/SourceView.vala), and [`ReviewBar`](../../../liboccoder/Diff/ReviewBar.vala) restore compare.
- **Staged review paint diffs the pre-edit source against live `contents()`** — [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `apply_staged_edits()` builds `FileDiffPart` rows from `Differ(file.staged_before, file.buffer.contents())`.
  - [`liboctools/EditMode/Tool.vala`](../../../liboctools/EditMode/Tool.vala) stores that pre-edit `contents()` in `file.staged_before` on the first staged block of the response.
  - Filled `change_view.parts` are rebuilt from the live buffer before `proposal()` and `apply()`.
- **Pending-diff refresh paints the staged hunks while the write is pending** — [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `show_pending_diff()` uses `file.staged_parts` when `pending_update` is true and `staged_parts` is filled.
  - It loads `FileHistory.parts` only when `pending_update` is false.
  - Phase 2 still skips clearing parts and skips `File.read` while `pending_update` is true.
- **Staged paint strips red lines and rebuilds live parts on the incoming proposal spans** — [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `apply_staged_edits()` deletes `diff-remove` lines, rebuilds filled `change_view.parts` from the kept source, then `apply()`.
  - [`liboccoder/ChangeView.vala`](../../../liboccoder/ChangeView.vala) `apply_parts()` now terminates a non-final insert with newline, so a hunk that already ends with newline keeps its blank last line.
  - After that paint the named mark stays on the unrelated text.
- **The review bar keeps the caret on an in-place refresh** — [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `update_diff()` calls `navigate_to_line()` only when the bar had no parts.
  - Staged `Differ` parts have `id` 0 and `file_history_id` 0, so the previous hunk id is gone and `place_kept` stays false.
  - The first paint of an empty bar still jumps. An in-place refresh keeps the `oldish` selection.
  - Spec **3.1** says a refresh of the same review keeps the active hunk and scroll position if that hunk still exists.
- **Save still uses the getter** — `save_file()` writes `contents()`, then `set_text` of that kept text, then `sync_to_file()`.
  - [`Stream.flush`](../../../liboctools/EditMode/Stream.vala) still reads `contents()` when `pending_update` is true.
  - GTK `contents()` joins kept lines and does not restore a trailing newline.
  - If that getter is exactly the staged working copy with the trailing newline removed, `flush()` now saves the staged text.
  - If the live source differs by more than that newline, `flush()` still saves `contents()` so unsaved editor edits stay in the write.
  - Spec **2.3** says save the final staged text, and not to save the red review-only lines.
  - [`ollmapp/android/tools/EditMode/Stream.vala`](../../../ollmapp/android/tools/EditMode/Stream.vala) is a symlink to the same `Stream.vala`.

### Debugging

#### Current debug output

- **GtkSource buffer probe, 2026-12-06** — changed two ranges around an untouched selection after a UTF-8 character.

  ```text
  Before:             "π\nold\nselected\nend\n"
  After:              "π\nnewer\nselected\nlast\n"
  Whole-buffer reset: selection=None,       mark=0, can_undo=False
  Range edits:        selection='selected', mark=8, can_undo=True
  One Undo restored both range edits.
  ```

- **Rejected mutating Phase 2 apply, 2026-12-19** — `meson test -C build --test-args=--debug` on the write-stream cases.

  ```text
  unapprove restored=first\nsecond\n text=first\nsecond\nfirst\nsecond\n
  existing writes=0 ... result=Error loading .../sample.txt: no body .../sample.txt
  open-file writes=1 bodies=    before\n    staged\n    after\noldish contents=    before\n    staged\n    after\noldish text=    before\n    staged\n    after\noldish\n
  remote-headless writes=1 bodies=<expected> text=<pre-edit source> active=no
  ```

  - That apply made GTK `contents()` delete red lines and clear review tags. Any `contents()` read unpainted the editor.
  - GTK `contents()` also dropped the trailing newline, so a same-text `File.read` compare always replaced the buffer.
  - Those product edits are reverted. The tree is back to the getter `contents()` and the Phase 1 range apply.

- **Approved Phase 2 apply, `remote-review --debug`, 2026-12-19**

  ```text
  writes=1 turn_done=false applying=0 pending=false active=/tmp/ollm-write-stream-UT3W03/sample.txt same=false bodies=\317\200\nseparate\nparagraph\n    before\n    updated  \n\n        nested\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child shown=\317\200\nseparate\nparagraph\n    before\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside contents=\317\200\nseparate\nparagraph\n    before\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside text=\317\200\rseparate\342\200\251paragraph\n    before\r\n    old\r\n        inside\r\n    after\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside expected=\317\200\rseparate\342\200\251paragraph\n    before\r\n    updated  \r\n\r\n        nested\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child
  remote-review: wrong contextual replacement
  ```

  - `same=false`: `open_file` activated a new `File` with the same path. `apply_action()` updates the buffer only when `active_file == file`.
  - The tool buffer kept the pre-edit CR source. `flush()` still saved the staged LF text, so `bodies` already had the edit.
  - GTK `contents()` walks GTK lines, so CR and U+2029 become LF. The shared `expected` still has those original separators.

- **`remote-review` after opening the cached `File`, 2026-12-19**

  ```text
  writes=0 turn_done=false applying=0 pending=false active=/tmp/ollm-write-stream-SJ5N03/sample.txt same=true result=none bodies=\317\200\rseparate\342\200\251paragraph\n    before\r\n    old\r\n        inside\r\n    after\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside shown=\317\200\nseparate\n    before\n    old\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside contents=\317\200\nseparate\n    before\n    old\n    old\n        inside\n    after\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside text=\317\200\rseparate\342\200\251paragraph\n    before\r\n    old\n    old\n        inside\r\n    after\r\n\r\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside expected=\317\200\nseparate\nparagraph\n    before\n    updated  \n\n        nested\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child
  remote-review: wrong contextual replacement
  ```

  - `same=true`. `flush()` ran and cleared `changes`, so `result=none`.
  - Review paint used hunk line 3. GTK counts CR and U+2029 as line breaks, so line 3 is `paragraph`. `contents()` skipped that line and kept both `    old` lines.
  - SEARCH then ran against that painted source. The daemon body stayed the pre-edit CR text.

- **`remote-review` after LF source and hunk line 5, 2026-12-19**

  ```text
  ranges=4 contents=<expected LF staged source> text=<same> staged=<same>
  staged contents=...    before\n    new\n\n        nested\n    updated  \n\n        nested\n...
  staged text=...    before\n    old\n        inside\n    before\n    new\n\n        nested\n    new\n    updated  \n\n        nested\n    after\n...
  save pending=true text=<same corrupted contents>
  writes=1 ... bodies=<corrupted contents> shown=<later paint> expected=<LF staged source>
  remote-review: wrong contextual replacement
  ```

  - `apply_ranges()` left `contents()`, `get_text()`, and the staged source equal to the expected edit.
  - `apply_staged_edits()` then ran `apply_parts` with the previous review parts. Those parts still described the old painted hunk. The live buffer was already the new plain source, so the span update mixed old and new lines.
  - `flush()` saved that corrupted `contents()`.

- **`remote-review` after rebuilding live parts, 2026-12-19**

  ```text
  live part 0 old=1-16 new=1-16 unchanged=true add=<final staged source>
  staged part 0 old=4-6 new=4-7 remove=    before\n    old\n        inside add=    before\n    new\n\n        nested
  staged part 1 old=5-5 new=5-5 remove=    new add=    updated  
  staged part 2 old=8-8 new=8-7 remove=    after add=
  staged part 3 old=15-16 new=15-16 remove=\told\n\t\tinside add=\tlast\n\t  child
  staged text=...    before\n    old\n        inside\n    before\n    new\n...
  ```

  - Live parts now match the post-`apply_ranges` buffer.
  - Each staged hunk still uses the line numbers from the working copy immediately before that hunk. Hunk 1 starts at line 5, inside hunk 0's new lines 4-7. `proposal()` cannot place those overlapping intermediate ranges on the final buffer.

- **Offline GTK review SEARCH/REPLACE, 2026-12-19** — `./build/tests/test-review-flow offline-review`. No daemon and no RPC. Same LF source, `    old` paint, and four contextual hunks as `remote-review`.

  ```text
  paint contents=<LF source> text=<LF source with red/green     old> parts=3
  match result=applied staged=<expected LF staged source> edits=4
  edit 0 start=4 end=7 replace=    before\n    new\n\n        nested\n remove=    before\n    old\n        inside
  edit 1 start=5 end=6 replace=    updated  \n remove=    new
  edit 2 start=8 end=9 replace= remove=    after
  edit 3 start=15 end=17 replace=\tlast\n\t  child remove=\told\n\t\tinside
  ranges contents=<expected> text=<expected>
  staged part 0 old=4-6 new=4-7 remove=    before\n    old\n        inside add=    before\n    new\n\n        nested
  staged part 1 old=5-5 new=5-5 remove=    new add=    updated  
  staged part 2 old=8-8 new=8-7 remove=    after add=
  staged part 3 old=15-16 new=15-16 remove=\told\n\t\tinside add=\tlast\n\t  child
  staged contents=...    before\n    new\n\n        nested\n    updated  \n\n        nested\n...
  staged text=...    before\n    old\n        inside\n    before\n    new\n\n        nested\n    new\n    updated  \n\n        nested\n    after\n...
  pending refresh contents=... nested\n    updated  \n\n        nested\n    updated  \n\n        nested\n...
  readback contents=... nested\n    updated  \n\n        nested\n    updated  \n\n        nested\n    updated  \n\n        nested\n...
  offline-review: staged paint left the wrong source text
  ```

  - Paint, match, and `apply_ranges()` leave `contents()` and `get_text()` equal to the expected staged source. The unrelated `oldish` selection survives `apply_ranges()`.
  - Staged paint then uses the current `SourceView.apply_staged_edits()` part construction. Hunk 1 starts at line 5, inside hunk 0's new lines 4-7. `contents()` keeps `    new` and a second `nested` block.
  - A second `proposal()`/`apply()` with those same parts, and a `replace_text` of that already-wrong `contents()` followed by first-paint, both make the buffer worse.
  - Product files were not edited for this run.

- **Phase 3 apply, `offline-review`, 2026-12-19**

  ```text
  ranges contents=<expected> text=<expected>
  staged part 0 old=5-7 new=5-7 remove=    old\n        inside\n    after add=    updated  \n\n        nested
  staged part 1 old=14-15 new=14-13 remove=\t\tinside\n\told add=
  staged part 2 old=17-16 new=15-16 remove= add=\tlast\n\t  child
  staged contents=<expected> text=<painted expected with red/green lines> parts=6
  staged select=false text=
  staged mark=0 line=0
  pending refresh contents=<expected>
  readback contents=<expected>
  offline-review: staged paint cleared an unrelated selection
  ```

  - Staged paint, pending refresh, and readback now leave `contents()` equal to the expected staged source.
  - The unrelated `oldish` selection is gone after staged paint. The named mark is at offset 0.

- **Phase 3 apply, `remote-review`, 2026-12-19**

  ```text
  remote-review writes=1 bodies=<expected> shown=\317\200\nseparate\nparagraph\n    before\n    old\n\n        nested\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child expected=<expected> text=\317\200\nseparate\nparagraph\n    before\n    old\n    old\n\n        nested\n\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child\n before=<LF source> pending=true
  remote-review: wrong contextual replacement
  ```

  - `flush()` saved the expected staged source. `staged_before` is the pre-edit LF source.
  - The check ran while `pending_update` was still true. `contents()` then showed `    old` in place of `    updated  `.
  - The stub `FileHistory.parts` reply is still the original `    old` hunk. `show_pending_diff()` paints those history rows onto the staged buffer.

- **Phase 4 apply, `offline-review`, 2026-12-19**

  ```text
  ranges contents=<expected> text=<expected>
  staged contents=<expected> text=<painted expected with red/green lines> parts=6
  staged select=false text=
  staged mark=0 line=0
  pending refresh contents=<expected>
  readback contents=<expected>
  offline-review: staged paint cleared an unrelated selection
  ```

  - Staged paint still keeps `contents()` equal to the expected staged source.
  - The unrelated `oldish` selection is gone after staged paint. The named mark is at offset 0.

- **Phase 4 apply, `remote-review`, `fresh`, and `deleted`, 2026-12-19**

  ```text
  remote-review writes=1 bodies=<expected> shown=<expected> expected=<expected> text=<painted expected with red/green lines> before=<LF source> pending=true
  Review write cleared an unrelated selection
  FRESH:0
  DELETED:0
  ```

  - `flush()` saved the expected staged source. `contents()` stayed equal to that source while `pending_update` was still true.
  - The contextual source check passed. The later selection check failed on the live `SourceView` path.
  - `fresh` and `deleted` passed.

- **Phase 5 apply, `offline-review`, `remote-review`, `fresh`, and `deleted`, 2026-12-19**

  ```text
  staged select=true text=oldish
  staged mark=97 line=11
  OFFLINE:0
  remote-review before write select=true textsel=oldish same_buffer=true bar_parts=1 bar_id=1 bar_history=1
  remote-review after ranges select=true mark=64 line=8 contents=<expected>
  remote-review file_staged pending=true contents=<expected> text=<painted review> select=false mark=97 mark_line=11 cursor=32 cursor_line=4 bar_parts=3 bar_id=0 bar_history=0 hunk0_new=5
  remote-review writes=1 bodies=<expected> shown=<expected> pending=false select=false mark=97 mark_line=11 cursor=32 cursor_line=4 bar_parts=0
  Review write cleared an unrelated selection
  FRESH:0
  DELETED:0
  ```

  - Offline staged paint now keeps `contents()`, the review paint, the `oldish` selection, and mark 97.
  - Live `apply_ranges()` keeps the selection. Live staged paint keeps the mark at 97 line 11.
  - Immediately after live paint the cursor is on line 4. The first staged hunk starts at new line 5, so `buffer_line(0)` is 4.
  - Save and refresh leave that mark in place. The selection is already gone.

- **A/B skip of `ReviewBar.update_diff()` hunk jump, `remote-review`, 2026-12-19**

  ```text
  remote-review file_staged pending=true contents=<expected> text=<painted review> select=true textsel=oldish mark=97 mark_line=11 cursor=97 cursor_line=11 bar_parts=3 bar_id=0 bar_history=0 hunk0_new=5
  remote-review writes=1 ... pending=false select=true textsel=oldish mark=97 mark_line=11 cursor=97 cursor_line=11 bar_parts=0
  remote-review: edit did not save to daemon
  ```

  - Skipping `navigate_to_line()` in `update_diff()` when the bar already had parts kept the live selection through staged paint, save, and refresh.
  - The later whole-file write then failed because `flush()` sets `turn_done` false after the first save.
  - That A/B is reverted. Product `update_diff()` still jumps.

- **A/B skip of staged `update_diff()` only, `remote-review`, 2026-12-19**

  ```text
  remote-review file_staged ... select=true textsel=oldish mark=97 cursor=97 cursor_line=11 bar_parts=1
  remote-review staged pending=true applying=0 ... select=false writes=1
  remote-review writes=1 ... select=false mark=97 mark_line=11 cursor=32 cursor_line=4 bar_parts=0
  ```

  - Staged paint kept the selection when `apply_staged_edits()` skipped the bar update.
  - The later pending refresh still jumped to line 4 and cleared the selection. The mark stayed at 97.

- **Phase 4 apply, live-parts capture, `offline-review`, 2026-12-19**

  ```text
  live parts=1
  live part 0 unchanged=true old=1-16 new=1-16 add=<expected staged source>
  next parts=6
  next part 0 unchanged=true old=1-4 new=1-4 add=\317\200\nseparate\nparagraph\n    before
  next part 1 unchanged=false old=5-7 new=5-7 add=    updated  \n\n        nested
  next part 2 unchanged=true old=8-13 new=8-13 add=\n\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told 
  next part 3 unchanged=false old=14-15 new=14-13 add=
  next part 4 unchanged=true old=16-16 new=14-14 add=\t\tinside
  next part 5 unchanged=false old=17-16 new=15-16 add=\tlast\n\t  child
  staged select=false text=
  staged mark=0 line=0
  ```

  - After `apply_ranges()`, the live rebuild is one unchanged run of the whole file.
  - The incoming proposal starts with the unchanged gap on lines 1-4. `oldish` sits in the later unchanged gap on lines 8-13.
  - `apply_parts` deletes the whole-file run, then inserts the incoming parts. The named mark moves to offset 0.

- **Offline rebuild A/B, first paint, 2026-12-19**

  ```text
  C compare0=3
  C contents=<expected> select=false
  C mark=95 line=10 text=\n\toldi
  D contents=<expected> select=false
  D mark=0 line=0 text=\317\200\nsepa
  B live part 0 compare=3
  B live part 1 compare=1
  B live part 2 compare=3
  B contents=<expected> select=true text=oldish
  B mark=97 line=11 text=oldish
  B refresh contents=<expected> select=true text=oldish
  B refresh mark=97 line=11 text=oldish gtk_lines=22 source_lines=16
  A compare0=0
  staged select=false
  staged mark=0 line=0
  ```

  - Path C left the first-paint parts in place. `contents()` stayed correct. The selection disappeared. The mark stayed near `oldish` and was no longer on that text.
  - Path D cleared parts and took the `set_text` paint. `contents()` stayed correct. The selection disappeared. The mark moved to offset 0.
  - Path B rebuilt live parts on the incoming proposal spans. The first unpainted staged paint kept `contents()`, the `oldish` selection, and the mark. A later refresh kept them too.
  - Path A is the current empty-hunk rebuild. `compare0=0`. The selection disappeared. The mark moved to offset 0.

- **Offline rebuild A/B, second paint on a painted buffer, 2026-12-19**

  ```text
  E ranges contents=<SEPARATE source> select=true gtk_lines=22 source_lines=16
  G contents=<wrong source> select=false
  G mark=20 line=3 text=paragr
  F live part 0 old=1-16 new=1-16 add=<SEPARATE kept source>
  F contents=<wrong source> select=false
  F mark=0 line=0
  E contents=<wrong source> select=true textsel=oldish
  E mark=136 line=14 text=oldish
  L contents=<SEPARATE source plus untagged old review lines> select=true textsel=oldish
  M contents=<SEPARATE source> text=<SEPARATE review only> select=false
  M mark=20 line=3 text=paragr
  H contents=<SEPARATE source> text=<painted SEPARATE review> select=false
  H mark=0 line=0
  ```

  - After the first B paint, the GTK buffer had 22 lines and `contents()` had 16. `apply_ranges()` then changed `separate` to `SEPARATE` and kept the selection.
  - Path G left the painted parts and applied the net proposal. `contents()` was wrong. The selection disappeared.
  - Path F used the current empty-hunk rebuild on the painted buffer. `contents()` was wrong. The mark moved to offset 0.
  - Path E used the span rebuild and the net proposal. The selection stayed on `oldish`. `contents()` was wrong.
  - Path L used the span rebuild and only the incremental `SEPARATE` hunk. The selection stayed on `oldish`. `contents()` then included the old review lines.
  - Path M left the painted parts and applied only the incremental `SEPARATE` hunk. `contents()` stayed correct. The earlier review hunks disappeared. The selection disappeared.
  - Path H replaced the buffer with `contents()`, then painted the net proposal. `contents()` and the review paint were restored. The selection disappeared. The mark moved to offset 0.
  - No tested second-paint path kept `contents()`, the earlier review paint, and the unrelated selection together.

- **Offline rebuild A/B, strip and trailing-blank insert, 2026-12-19**

  ```text
  ranges newline=false gtk_lines=16 source_lines=16
  N strip select=true textsel=oldish gtk_lines=17
  N contents=<wrong source> select=true textsel=oldish
  O kept lines=17 next parts=11
  O live part 5 add=        nested\n
  O contents=<wrong source> select=true textsel=oldish
  R kept lines=17 next parts=7
  R contents=<expected first source> select=true textsel=oldish
  T kept lines=16 next parts=10
  T next part 5 old=9-8 new=7-8 add=        nested\n
  T contents=<wrong source> select=true textsel=oldish
  U contents=<SEPARATE source> text=<painted SEPARATE review> select=false
  X contents=<wrong source> select=true textsel=oldish
  Y contents=aaa\nINS\nbbb\nccc
  Z contents=aaa\nINS\nbbb\nccc
  W contents=<SEPARATE source> select=true textsel=oldish
  P contents=<SEPARATE source> text=<painted SEPARATE review> select=true textsel=oldish
  P refresh contents=<SEPARATE source> select=true textsel=oldish
  Q contents=<wrong source> select=true textsel=oldish
  V first contents=<expected first source> select=true textsel=oldish
  V second contents=<SEPARATE source> select=true textsel=oldish
  V refresh select=true textsel=oldish
  ```

  - After `apply_ranges()`, the unpainted buffer has no trailing newline. GTK line count matches `contents()`.
  - Path N deleted only `diff-remove` lines. The selection stayed. The later span rebuild still wrote the wrong source.
  - Path R added a trailing newline before the first span rebuild. The first paint still kept `contents()` and the selection.
  - Path T deleted the trailing newline after the strip. The second paint still wrote the wrong source.
  - Path U cleared parts after the strip and took the `set_text` paint. `contents()` and the review paint were restored. The selection disappeared.
  - Path X used the span rebuild on a never-painted second-write buffer. Live parts matched the incoming proposal. `contents()` was still wrong.
  - Path Y inserted hunk text `INS\n` for new lines 2-3. `apply_parts` wrote `INS` and dropped the blank line.
  - Path Z inserted hunk text `INS` for one new line. `apply_parts` kept that one line.
  - Path W appended one more newline to the trailing-blank hunk and kept `contents()` and the selection on the unpainted second write.
  - Path P stripped the painted second-write buffer, rebuilt the spans, and used that same extra newline. `contents()`, the review paint, the selection, and a later refresh all stayed.
  - Path Q used the extra newline without stripping the red lines. `contents()` was wrong.
  - Path V ran the P path on both paints. Both paints kept `contents()`, the review paint, and the `oldish` selection.

- **Offline candidate S, temporary `apply_parts` pad, 2026-12-19**

  ```text
  Y contents=aaa\nINS\n\nbbb\nccc
  Z contents=aaa\nINS\nbbb\nccc
  X contents=<SEPARATE source> select=true textsel=oldish
  S first contents=<expected first source> text=<painted first review> select=true textsel=oldish
  S first mark=97 line=11 text=oldish
  S second contents=<SEPARATE source> text=<painted SEPARATE review> select=true textsel=oldish
  S second mark=106 line=12 text=oldish
  S refresh contents=<SEPARATE source> text=<painted SEPARATE review> select=true textsel=oldish
  ```

  - The temporary pad appended a newline whenever inserted text was not at the end of the buffer.
  - Path Y then kept the blank line. Path Z still kept the single inserted line.
  - Path S stripped, rebuilt the incoming spans, and applied the unmodified proposal. Both paints and the refresh kept `contents()`, the review paint, and the selection.
  - The temporary `ChangeView.apply_parts` pad was reverted after that earlier run. Phase 5 later applied the same pad.

- **Phase 6 apply, `remote-review`, 2026-12-19**

  ```text
  remote-review file_staged pending=true contents=<staged source> text=<painted review> select=true textsel=oldish mark=97 mark_line=11 cursor=97 cursor_line=11
  remote-review writes=1 bodies=<staged source> shown=<staged source> pending=false select=true textsel=oldish mark=97 cursor=97
  remote-review second changed contents=    new text=    new\n contents_nl=false text_nl=true gtk_lines=2
  remote-review file_staged pending=true contents=    new text=<first staged source>\n    new\n contents_nl=false text_nl=true
  remote-review file_staged change edits=0 source=    new\n replace=    new\n result=applied
  remote-review file_staged parts=1 [0 false old=1-16 new=1-1 add=    new]
  remote-review second writes=2 bodies=    new contents=    new bodies_nl=false
  remote-review: wrong saved text:     new
  ```

  - The SEARCH/REPLACE write now keeps `contents()`, the review paint, and the `oldish` selection through save.
  - `replace_text("    new\n")` ran. GTK `contents()` was already `    new` before review paint.
  - `flush()` saved that getter. The staged working copy was still `    new\n`.

- **Phase 7 apply, `offline-review`, `remote-review`, `fresh`, and `deleted`, 2026-12-20**

  ```text
  staged select=true text=oldish
  staged mark=97 line=11
  remote-review file_staged pending=true contents=<staged source> text=<painted review> select=true textsel=oldish mark=97 mark_line=11 cursor=97 cursor_line=11
  remote-review writes=1 bodies=<staged source> shown=<staged source> pending=false select=true textsel=oldish mark=97 cursor=97
  remote-review file_staged pending=true contents=    new text=<first staged source>\n    new\n
  remote-review file_staged change edits=0 source=    new\n replace=    new\n result=applied
  remote-review second writes=2 bodies=    new\n contents=    new pending=false
  ```

  - `offline-review`, `remote-review`, `fresh`, and `deleted` exited 0.
  - The SEARCH/REPLACE write still keeps `contents()`, the review paint, and the `oldish` selection through save.
  - The later whole-file write now saves `    new\n`. GTK `contents()` is still `    new`.
  - `test-review-flow` with no path case now stays on `pending-a` after that file is finished, matching Spec **4.1**.

- **A/B GTK `contents()` restores a trailing newline from painted `get_text()`, 2026-12-19**

  ```text
  remote-review file_staged contents=<staged source>\n contents_nl=true text_nl=true
  remote-review writes=1 bodies=<staged source>\n expected=<staged source>
  remote-review: wrong contextual replacement
  offline-review: staged paint left the wrong source text
  ```

  - After `apply_ranges()`, the unpainted source had no trailing newline. Staged paint then left an untagged empty last GTK line.
  - Restoring a newline whenever `get_text()` ended with newline made the first write `contents()` and saved body gain a newline the staged source did not have.
  - That A/B is reverted.

- **A/B `flush()` saves the staged working copy, 2026-12-19**

  ```text
  remote-review second writes=2 bodies=    new\n contents=    new bodies_nl=true
  ```

  - `remote-review`, `offline-review`, `fresh`, and `deleted` passed.
  - That A/B skipped live `contents()`, so an unsaved editor edit would not be included. It is reverted.

- **A/B disable the `apply_parts` insert pad, 2026-12-19**

  ```text
  remote-review file_staged contents=<corrupted source> text_nl=false last=	  child
  remote-review: wrong contextual replacement
  ```

  - The painted buffer no longer ended with a newline. Blank source lines were lost and later lines were glued together.
  - That A/B is reverted.

- **A/B skip the insert pad on the last GTK line, 2026-12-19**

  ```text
  remote-review file_staged contents=<staged source> text=<painted review without trailing newline> text_nl=false gtk_lines=21 last=	  child
  remote-review writes=1 bodies=<staged source> select=true textsel=oldish
  remote-review second changed contents=    new text=    new\n
  remote-review file_staged contents=    new text=<first staged source>\n    new text_nl=false last=    new
  remote-review second writes=2 bodies=    new
  ```

  - The first paint kept `contents()`, the review paint, and the selection, and no longer added a trailing newline.
  - The later whole-file paint then dropped the staged trailing newline as well. `flush()` still saved `    new`.
  - `offline-review` passed. That A/B is reverted.

- **A/B last-line pad skip plus GTK `contents()` trailing-newline restore, 2026-12-19**

  ```text
  remote-review second changed contents=    new\n text=    new\n contents_nl=true
  remote-review file_staged parts=2 [0 false old=1-7 new=1-1 add=    new] [1 false old=9-16 new=3-2 add=]
  remote-review file_staged contents=    new\toldish\n\t\tinside
  remote-review: wrong saved text:     new\toldish\n\t\tinside
  ```

  - After `replace_text`, `contents()` kept `    new\n`. `Differ` then emitted two hunks, including a trailing empty new line.
  - The later paint glued `    new` to `oldish`. That A/B is reverted.

- **A/B `flush()` restores the staged trailing newline when `contents()` is otherwise the staged text, 2026-12-19**

  ```text
  remote-review writes=1 bodies=<staged source> select=true textsel=oldish
  remote-review second writes=2 bodies=    new\n contents=    new bodies_nl=true
  ```

  - `remote-review`, `offline-review`, `fresh`, and `deleted` passed.
  - The first write body stayed without a trailing newline. The later whole-file body kept `    new\n`.
  - That A/B is reverted. Product `flush()` still saves GTK `contents()`.

- **Offline whole-file save, `offline-review`, 2026-12-20** — no daemon, no RPC, and no product edit.

  ```text
  offline whole probe gtk contents=    new text=    new\n dummy contents=    new\n text=    new\n
  offline whole replace contents=    new text=    new\n before=<first staged source>
  offline whole parts=1
  offline whole part 0 old=1-16 new=1-1 add=    new remove=<first staged source>
  offline whole paint contents=    new text=<first staged source>\n    new\n
  offline whole flush=    new staged=    new\n restored=    new\n
  offline-review: whole-file save dropped the staged trailing newline
  ```

  - After the SEARCH/REPLACE staged paint and the simulated save, `replace_text("    new\n")` left GTK `contents()` as `    new`. Dummy `contents()` kept `    new\n`.
  - `Differ` then saw one new line. The later paint kept `contents()` as `    new`.
  - The simulated `flush()` save is that getter. The staged working copy is still `    new\n`.
  - The test-only restore of the staged trailing newline would save `    new\n`. Product `flush()` was not changed.

#### Debug code added

- None in product code. [`tests/review-flow-test.vala`](../../../tests/review-flow-test.vala) `offline-review` prints `contents()`, `get_text()`, staged part ranges, live rebuilt parts, incoming proposal parts, selection, and mark after paint, match, `apply_ranges()`, staged paint, pending refresh, and readback. The same case also runs rebuild paths A through S on restored copies of the post-range or painted buffer. After that, it replaces the buffer with `    new\n`, diffs `staged_before` against `contents()`, paints that proposal, and checks that the simulated `flush()` save equals the staged `    new\n`. `remote-review` prints selection before the write, after `apply_ranges()`, at `file_staged`, and after save, including mark, cursor, review-bar part ids, trailing-newline flags, GTK line count, last-line text, and staged `Differ` parts. Run `./build/tests/test-review-flow offline-review` and `./build/tests/test-review-flow remote-review`.

### Proposed fix

#### ✔️ Phase 1 — Publish exact range edits to the plain source buffer

- **Keep the matcher and its failure behavior.**
  - Find all hunks against the working text in order and prepare the final indentation and line endings there.
  - Keep a separate `FileChange` for each resolved hunk using its existing `start`, `end`, and `replacement` fields. No new change class is needed.
  - Do not rerun the `SEARCH` match in the editor or call the legacy `apply_edit`, which re-normalizes indentation.
  - If any hunk fails, discard the prepared edits without touching the live buffer.
- **Apply the prepared edits together.**
  - Each range refers to the source as it stands immediately before that edit. This handles a later hunk that matches text inserted by an earlier hunk.
  - On GTK, use one user action with localized delete and insert calls. Keep the existing buffer and let GTK move marks with the text.
  - On a headless client, install the validated result once. There is no selection or mark state there.
  - Keep the existing `replace_text` path for explicit whole-file writes. No change to matching rules, the write RPC, or new-file streaming.

##### `libocfiles/FileBuffer.vala` — publish a batch of resolved changes

#### Add

Inside `FileBuffer`, immediately after `replace_text`, add the method both client buffer implementations use.

```vala
		/**
		 * Apply validated ranges to a buffer containing plain source text.
		 *
		 * Each range uses 1-based, end-exclusive LF line numbers in
		 * the source after the preceding edits.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text for the headless buffer
		 */
		public abstract void apply_ranges(Gee.List<FileChange> edits, string contents);
```

##### `libocfiles/FileChange.vala` — prepare and publish in `apply_changes`

#### Add

After `var contents = this.file.buffer.get_text();`, allocate the batch for the current block.

```vala
			var edits = new Gee.ArrayList<FileChange>();
```

#### Add

Immediately before the `contents = contents.substring(...)` assignment, capture the line range and the exact replacement in a separate `FileChange`.

```vala
				if (contents.substring(match_offset, end_offset - match_offset) != this.replacement) {
					edits.add(new FileChange(this.file) {
						start = this.start,
						end = this.end,
						replacement = this.replacement
					});
				}
```

#### Remove

At the end of `apply_changes`, after the unmatched `SEARCH` check:

```vala
			this.file.buffer.replace_text(contents);
```

#### Replace with

Publish only the validated edits. Leave the earlier whole-file branch alone.

```vala
			this.file.buffer.apply_ranges(edits, contents);
```

##### `liboccoder/GtkSourceFileBuffer.vala` — apply the batch in place

#### Add

After `replace_text`, add the range-based implementation. Find offsets by counting literal LF delimiters, as the matcher does. GTK's own line numbering also counts bare CR and Unicode paragraph separators. `delete` revalidates the start iterator for the following insert.

```vala
		/**
		 * Apply the exact range edits as one GTK user action.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text used by headless buffers
		 */
		public void apply_ranges(Gee.List<OLLMfiles.FileChange> edits, string contents)
		{
			if (edits.size == 0) {
				return;
			}
			this.begin_user_action();
			foreach (var edit in edits) {
				var end = Gtk.TextIter();
				this.get_start_iter(out end);
				var start = end;
				var lf = Gtk.TextIter();
				var after_lf = Gtk.TextIter();
				for (var line = 1; line < edit.end; line++) {
					if (line == edit.start) {
						start = end;
					}
					if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
						this.get_end_iter(out end);
						break;
					}
					end = after_lf;
				}
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
			}
			this.end_user_action();
		}
```

##### `libocfiles/DummyFileBuffer.vala` — use the validated final text

#### Add

After `replace_text`, add the headless implementation of the same interface.

```vala
		/**
		 * Publish the validated result to the headless buffer.
		 *
		 * @param edits replacements already applied to the working copy
		 * @param contents validated final text
		 */
		public void apply_ranges(Gee.List<FileChange> edits, string contents)
		{
			this.replace_text(contents);
		}
```

#### ✔️ Phase 2 — Apply source ranges while the review stays painted

- **Stay inside the file-approval and editing specs.**
  - Spec **2.3**: match and save without red review-only lines; if the path is the open file, apply each successful closed block to that buffer and show staged add and remove blocks.
  - Spec **2.4**: a live-write notification must not replace the live buffer with a disk read-back.
  - Spec **3.1**: refreshing the same review preserves the hunk and scroll.
  - Spec **3.2**: update the changed span without rereading and replacing the entire buffer just to remove highlights.
- **Keep `contents()` as the source-text getter.**
  - GTK `contents()` keeps skipping `diff-remove` lines while building the string.
  - A `contents()` call leaves the painted review, selection, and marks in the buffer.
  - [`ReviewBar`](../../../liboccoder/Diff/ReviewBar.vala) restore compare, [`File.read`](../../../libocfiles/File.vala), [`save_file`](../../../liboccoder/SourceView.vala), and [`Stream.flush`](../../../liboctools/EditMode/Stream.vala) keep their current getter reads.
- **Apply the Phase 1 ranges on source line numbers.**
  - Stop `apply_action()` from `replace_text(before)` when the painted buffer differs from `contents()`.
  - GTK `apply_ranges()` skips `diff-remove` lines while counting LF source lines, then deletes and inserts on those source spans.
  - Headless `apply_ranges()` stays the validated `replace_text`.
- **Repaint staged hunks on the same buffer.**
  - Unpainted `ChangeView.proposal()` still splits `get_text()`, so ordinary review paint keeps the current trailing-newline lines.
  - When the buffer still holds `diff-remove` lines, `proposal()` splits the kept source lines, including a trailing empty line when that source ends with a newline.
  - After `apply_ranges()`, `apply_staged_edits()` keeps filled `change_view.parts` and does not clear them before `proposal()` and `apply()`.
  - While `pending_update` is true, `show_pending_diff()` does not clear parts and does not `File.read` the live buffer.
- **Verify the open review path.**
  - Open the file in `SourceView`, paint a pending hunk, keep a selection outside that hunk, then run SEARCH/REPLACE.
  - After the write, `contents()` is the staged source, the unrelated selection stays on its text, and a `contents()` read still leaves red review lines in `get_text()`.
  - Keep the existing late-hunk failure, CRLF, and unterminated EOF coverage.

##### `libocfiles/FileBuffer.vala` — `apply_ranges` counts source lines

#### Remove

The current `apply_ranges` docblock that assumes a plain source buffer:

```vala
		/**
		 * Apply validated ranges to a buffer containing plain source text.
		 *
		 * Each range uses 1-based, end-exclusive LF line numbers in
		 * the source after the preceding edits.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text for the headless buffer
		 */
		public abstract void apply_ranges(Gee.List<FileChange> edits, string contents);
```

#### Replace with

Ranges stay source LF lines. A GTK buffer may still hold painted review lines.

```vala
		/**
		 * Apply validated ranges to the file buffer.
		 *
		 * Each range uses 1-based, end-exclusive LF line numbers in
		 * the source after the preceding edits. A GTK buffer skips
		 * ''diff-remove'' lines while counting those source lines.
		 *
		 * @param edits replacements in application order
		 * @param contents validated final text for the headless buffer
		 */
		public abstract void apply_ranges(Gee.List<FileChange> edits, string contents);
```

##### `liboccoder/GtkSourceFileBuffer.vala` — `apply_ranges` skips red review lines

#### Remove

The Phase 1 GTK body that counts every LF line in the live buffer:

```vala
		public void apply_ranges(Gee.List<OLLMfiles.FileChange> edits, string contents)
		{
			if (edits.size == 0) {
				return;
			}
			this.begin_user_action();
			foreach (var edit in edits) {
				var end = Gtk.TextIter();
				this.get_start_iter(out end);
				var start = end;
				var lf = Gtk.TextIter();
				var after_lf = Gtk.TextIter();
				for (var line = 1; line < edit.end; line++) {
					if (line == edit.start) {
						start = end;
					}
					if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
						this.get_end_iter(out end);
						break;
					}
					end = after_lf;
				}
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
			}
			this.end_user_action();
		}
```

#### Replace with

Count only source lines. Leave red review lines in the buffer. Keep the same LF search and user action.

```vala
		public void apply_ranges(Gee.List<OLLMfiles.FileChange> edits, string contents)
		{
			if (edits.size == 0) {
				return;
			}
			var remove_tag = this.tag_table.lookup("diff-remove");
			this.begin_user_action();
			foreach (var edit in edits) {
				var end = Gtk.TextIter();
				this.get_start_iter(out end);
				var start = end;
				var lf = Gtk.TextIter();
				var after_lf = Gtk.TextIter();
				var line = 1;
				while (line < edit.end) {
					if (remove_tag != null && end.has_tag(remove_tag)) {
						if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
							this.get_end_iter(out end);
							break;
						}
						end = after_lf;
						continue;
					}
					if (line == edit.start) {
						start = end;
					}
					if (!end.forward_search("\n", Gtk.TextSearchFlags.TEXT_ONLY, out lf, out after_lf, null)) {
						this.get_end_iter(out end);
						break;
					}
					end = after_lf;
					line++;
				}
				this.delete(ref start, ref end);
				this.insert(ref start, edit.replacement, -1);
			}
			this.end_user_action();
		}
```

##### `liboctools/EditMode/Tool.vala` — `apply_action()` keeps the painted buffer

#### Remove

The open-file reset that replaces the buffer when review paint makes `get_text()` differ from `contents()`:

```vala
				file.pending_update = true;
				if (file.buffer.get_text() != before) {
					file.buffer.replace_text(before);
				}
				if (edit.edits.size == 0) {
```

#### Replace with

Mark the pending update, then keep the existing empty-edit and `apply_ranges` branches.

```vala
				file.pending_update = true;
				if (edit.edits.size == 0) {
```

##### `liboccoder/ChangeView.vala` — `proposal()` keeps unpainted `get_text()` lines

#### Remove

The proposal split that always uses the live buffer text:

```vala
			var next = new ChangeView(null);
			var lines = file.buffer.get_text().split("\n");
```

#### Replace with

Unpainted review keeps `get_text()`. A painted buffer builds the same source lines SEARCH matches, and keeps a trailing empty line when that source ends with a newline. GTK `contents()` drops that trailing newline, so this path does not call it.

```vala
			var next = new ChangeView(null);
			var file_text = file.buffer.get_text();
			var gtk = (GtkSource.Buffer) file.buffer;
			var remove_tag = gtk.tag_table.lookup("diff-remove");
			if (remove_tag != null) {
				var painted = false;
				Gtk.TextIter scan;
				gtk.get_start_iter(out scan);
				while (!scan.is_end()) {
					if (scan.has_tag(remove_tag)) {
						painted = true;
						break;
					}
					if (!scan.forward_line()) {
						break;
					}
				}
				if (painted) {
					var kept = new GLib.StringBuilder();
					Gtk.TextIter cursor;
					gtk.get_start_iter(out cursor);
					while (!cursor.is_end()) {
						var line_end = cursor;
						if (!line_end.ends_line()) {
							line_end.forward_to_line_end();
						}
						if (cursor.has_tag(remove_tag)) {
							if (!cursor.forward_line()) {
								break;
							}
							continue;
						}
						if (kept.len > 0) {
							kept.append_c('\n');
						}
						kept.append(gtk.get_text(cursor, line_end, false));
						if (!cursor.forward_line()) {
							break;
						}
					}
					file_text = kept.str;
				}
			}
			var lines = file_text.split("\n");
```

##### `liboccoder/SourceView.vala` — `apply_staged_edits()` keeps filled parts

#### Remove

The staged paint that clears parts and takes the `set_text` path:

```vala
				file.staged_parts = parts;
				this.change_view.parts.clear();
				this.change_view.empty = true;
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

#### Replace with

Keep the filled part list so `apply()` updates spans. Sequential hunk construction stays as it is until Phase 3.

```vala
				file.staged_parts = parts;
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

##### `liboccoder/SourceView.vala` — `show_pending_diff()` keeps the live staged buffer

#### Remove

The refresh that always clears parts and reloads a painted file from the daemon:

```vala
				var repaint = this.change_view.parts.size > 0;
				this.change_view.parts.clear();
				this.change_view.empty = true;
				if (repaint && !this.deleted_banner.visible) {
					try {
						yield file.read();
					} catch (GLib.Error e) {
						GLib.warning(
							"Failed to reload file for diff repaint %s: %s",
							file.path, e.message);
						return;
					}
					if (this.current_file != file) {
						return;
					}
				}
```

#### Replace with

Ordinary refresh keeps the current clear-and-read path. A pending staged update keeps the live buffer and filled parts.

```vala
				var repaint = this.change_view.parts.size > 0;
				if (!file.pending_update) {
					this.change_view.parts.clear();
					this.change_view.empty = true;
				}
				if (repaint && !this.deleted_banner.visible && !file.pending_update) {
					try {
						yield file.read();
					} catch (GLib.Error e) {
						GLib.warning(
							"Failed to reload file for diff repaint %s: %s",
							file.path, e.message);
						return;
					}
					if (this.current_file != file) {
						return;
					}
				}
```

##### `tests/meson.build` — register the open-review write case

#### Remove

The current write-stream case list:

```meson
foreach path_case : ['fresh', 'deleted', 'existing', 'remote', 'remote-headless']
```

#### Replace with

Add the SourceView review case beside the existing remote cases.

```meson
foreach path_case : ['fresh', 'deleted', 'existing', 'remote', 'remote-headless', 'remote-review']
```

##### `tests/review-flow-test.vala` — open review, then SEARCH/REPLACE

#### Add

After the failed later hunk leaves `source` in the buffer, and before the successful contextual write, put LF source in the cached file, open that same `File` in `SourceView`, and paint the `    old` hunk. GTK line numbers count CR and U+2029, so this case uses LF text. The existing `remote` case keeps the CRLF coverage. The earlier `replace_text(source)` would wipe a paint done at the first daemon load.

Where: immediately after the failed-hunk check that ends with `"a failed later hunk published changes"`.

```vala
				if (path_case == "remote-review") {
					var review_source = source.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
					this.bodies.set(path, review_source);
					file.buffer.replace_text(review_source);
					var hunk = this.hunk(1, "    old", "    old");
					hunk.old_line_start = 5;
					hunk.old_line_end = 5;
					hunk.new_line_start = 5;
					hunk.new_line_end = 5;
					this.pending.add(new OLLMfiles.FileWithHistory() {
						id = 1,
						path = path,
						last_change_type = "modified",
						approve_id = 1,
						reject_id = 1
					});
					this.parts.add(hunk);
					yield this.editor.open_file(file);
					yield this.settle();
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
						file.buffer.get_text().index_of("oldish")));
					var end = start;
					end.forward_chars("oldish".length);
					buffer.select_range(start, end);
					buffer.create_mark("untouched", start, true);
					tool.capture.turn_done = true;
				}
```

#### Remove

The shared remote success check that requires the painted buffer text to equal the source:

```vala
				this.check(command_line, this.writes == 1 && this.bodies.get(path) == expected &&
					file.buffer.get_text() == expected, path_case + ": wrong contextual replacement");
```

#### Replace with

`remote` and `remote-headless` still compare `get_text()` to the CR `expected`. `remote-review` compares `contents()` and the saved body to that same text after GTK line separators become LF.

```vala
				var shown = file.buffer.get_text();
				if (path_case == "remote-review") {
					shown = file.buffer.contents();
					expected = expected.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
				}
				this.check(command_line, this.writes == 1 && this.bodies.get(path) == expected &&
					shown == expected, path_case + ": wrong contextual replacement");
```

#### Add

After the existing remote selection and mark checks, assert the review case kept the unrelated selection and that a `contents()` read left the painted buffer unchanged.

Where: immediately after the `if (path_case == "remote")` mark check that ends with `"Hunks moved an unrelated mark off its text"`.

```vala
				if (path_case == "remote-review") {
					var painted = file.buffer.get_text();
					this.check(command_line, file.buffer.contents() == expected,
						"Review write left the wrong source text");
					this.check(command_line, file.buffer.get_text() == painted,
						"contents() changed the painted review buffer");
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					var end = Gtk.TextIter();
					this.check(command_line, buffer.get_selection_bounds(out start, out end) &&
						buffer.get_text(start, end, true) == "oldish",
						"Review write cleared an unrelated selection");
				}
```

#### ✔️ Phase 3 — Paint staged hunks on the final buffer

- **Keep Phase 1 range apply and Phase 2 getter fences.**
  - Matching still uses `contents()`. GTK `apply_ranges()` still skips `diff-remove` lines.
  - `contents()` stays a non-mutating getter.
- **Show the staged change on the buffer `apply_ranges()` just wrote.**
  - Spec **2.3**: the open editor shows add and remove blocks from the staged text.
  - Sequential `FileChange` ranges describe the working copy immediately before each hunk. The offline test shows hunk 1 at line 5 inside hunk 0's new lines 4-7.
  - After `apply_ranges()`, `contents()` is the final staged source. The pre-edit source is the `before` text `apply_action()` already captured.
- **Build staged review parts from that pre-edit source and the live `contents()`.**
  - [`FileHistory`](../../../ollmfilesd/FileHistory.vala) already turns `Differ` patches into `FileDiffPart` rows with old and new line ranges.
  - [`SourceView.show_diff`](../../../liboccoder/SourceView.vala) already constructs `OLLMfiles.Diff.Differ` on the client.
  - Those parts do not overlap on the final buffer. A later hunk that edits an earlier replacement becomes one visible block.
- **Make `apply_parts` describe the live buffer.**
  - After `apply_ranges()`, the GTK buffer is the new plain source. Filled `change_view.parts` still describe the previous review paint.
  - Rebuild those filled parts from the live buffer before `proposal()` and `apply()`.
- **Verify with the offline test first.**
  - `./build/tests/test-review-flow offline-review` must leave `contents()` equal to the staged source after staged paint, pending refresh, and readback paint.
  - Then rerun `remote-review`. Do not add product debug for that rerun.

##### `libocfiles/File.vala` — keep the pre-edit source for staged paint

#### Add

After `staged_parts`, keep the source text from before the first staged block of this response.

```vala
		/**
		 * Source text from before the first staged block of this response.
		 *
		 * Empty when this file is not pending an update.
		 */
		public string staged_before = "";
```

##### `liboctools/EditMode/Tool.vala` — record that pre-edit source

#### Remove

The pending-update mark that does not keep `before`:

```vala
				file.pending_update = true;
```

#### Replace with

Keep the first `contents()` of this response. Later blocks in the same response keep that original source.

```vala
				file.pending_update = true;
				if (file.staged_before == "") {
					file.staged_before = before;
				}
```

##### `liboctools/EditMode/Stream.vala` — clear the pre-edit source with the staged hunks

#### Remove

The flush cleanup that clears staged hunks and parts:

```vala
				staged_file.staged_edits.clear();
				staged_file.staged_parts.clear();
```

#### Replace with

Clear the pre-edit source with those lists.

```vala
				staged_file.staged_edits.clear();
				staged_file.staged_parts.clear();
				staged_file.staged_before = "";
```

##### `liboccoder/SourceView.vala` — `apply_staged_edits()` paints the net staged change

#### Remove

The sequential hunk construction and the apply that uses filled parts from the previous paint:

```vala
				var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				foreach (var hunk in file.staged_edits) {
					var old_n = hunk.end - hunk.start;
					var new_n = 0;
					var add_text = hunk.replacement;
					if (add_text != "") {
						new_n = add_text.split("\n").length;
						if (add_text.has_suffix("\n")) {
							new_n -= 1;
						}
					}
					var at = hunk.start;
					var hunk_add = add_text;
					if (add_text.has_suffix("\n")) {
						hunk_add = add_text.substring(0, add_text.length - 1);
					}
					var part = new OLLMfiles.FileDiffPart() {
						old_line_start = at,
						old_line_end = old_n < 1 ? (at - 1) : (at + old_n - 1),
						new_line_start = at,
						new_line_end = new_n < 1 ? (at - 1) : (at + new_n - 1),
						hunk_remove = hunk.removed,
						hunk_add = hunk_add
					};
					part.update_sum();
					parts.add(part);
				}
				for (var i = 0; i < parts.size; i++) {
					if (i >= file.staged_parts.size) {
						break;
					}
					parts.get(i).accepted = file.staged_parts.get(i).accepted;
				}
				file.staged_parts = parts;
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

#### Replace with

Diff the pre-edit source against the live `contents()`. Rebuild filled parts from that live buffer, then paint the net hunks.

```vala
				var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				var differ = new OLLMfiles.Diff.Differ(file.staged_before, file.buffer.contents());
				differ.diff();
				foreach (var patch in differ.patches) {
					var part = new OLLMfiles.FileDiffPart() {
						hunk_remove = string.joinv("\n", patch.old_lines()),
						hunk_add = string.joinv("\n", patch.new_lines()),
						old_line_start = patch.old_line_start,
						old_line_end = patch.old_line_end,
						new_line_start = patch.new_line_start,
						new_line_end = patch.new_line_end
					};
					part.update_sum();
					parts.add(part);
				}
				for (var i = 0; i < parts.size; i++) {
					if (i >= file.staged_parts.size) {
						break;
					}
					parts.get(i).accepted = file.staged_parts.get(i).accepted;
				}
				file.staged_parts = parts;
				if (this.change_view.parts.size > 0) {
					var live = this.change_view.proposal(file,
						new Gee.ArrayList<OLLMfiles.FileDiffPart>());
					this.change_view.parts.clear();
					this.change_view.parts.add_all(live.parts);
				}
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

#### ✔️ Phase 4 — Keep the staged review while the write is pending

- **Keep Phase 3 staged paint.**
  - `apply_staged_edits()` still diffs `staged_before` against live `contents()`.
  - `contents()` stays a non-mutating getter.
- **Do not paint pre-write history hunks onto the staged buffer.**
  - Spec **2.3**: while the file is pending an update, the editor shows add and remove blocks from the staged text.
  - Spec **2.4**: a live-write notification must not replace the live buffer with a disk read-back.
  - `remote-review` saved the expected body, then `contents()` showed the original `    old` hunk. The stub history reply is that pre-write hunk.
- **While `pending_update` is true, `show_pending_diff()` paints `file.staged_parts`.**
  - Skip the `FileHistory.parts` load for that pending file.
  - Keep the Phase 2 fences that skip clearing parts and skip `File.read`.
- **Leave the selection and mark reset for a later diagnosis.**
  - Offline staged paint kept `contents()` and still moved the named mark to offset 0.
  - Do not change `ChangeView.apply_parts()` until that reset is reproduced against the live `SourceView` path.
- **Verify.**
  - `offline-review` still keeps `contents()` after staged paint.
  - `remote-review` keeps `contents()` and the saved body equal to the staged source.
  - Then rerun `fresh` and `deleted`. Do not add `turn_done` to `existing`, `remote`, or `remote-headless`.

##### `liboccoder/SourceView.vala` — `show_pending_diff()` paints staged parts while pending

#### Remove

The history load that always fills `parts` from `FileHistory.parts` when the path is on the review list:

```vala
				var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				if (this.manager.review_files.file_map.has_key(file.path)) {
					OLLMrpc.Response response;
					try {
						response = yield this.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileHistory.parts",
							args = OLLMrpc.args("x",
								this.manager.review_files.file_map.get(file.path).approve_id)
						});
					} catch (GLib.Error e) {
						GLib.warning("Failed to load diff parts for %s: %s", file.path, e.message);
						return;
					}
					if (this.current_file != file) {
						return;
					}
					if (response.error != null) {
						GLib.warning("Failed to load diff parts for %s: %s", file.path, response.error.message);
						return;
					}
					if (response.retval.type() != GLib.Type.INVALID) {
						parts = (Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object();
					}
				}
```

#### Replace with

A pending staged file keeps its local staged parts. Any other pending path still loads history.

```vala
				var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				if (file.pending_update && file.staged_parts.size > 0) {
					parts = file.staged_parts;
				}
				if (!file.pending_update && this.manager.review_files.file_map.has_key(file.path)) {
					OLLMrpc.Response response;
					try {
						response = yield this.manager.rpc.call(new OLLMrpc.Request() {
							method = "FileHistory.parts",
							args = OLLMrpc.args("x",
								this.manager.review_files.file_map.get(file.path).approve_id)
						});
					} catch (GLib.Error e) {
						GLib.warning("Failed to load diff parts for %s: %s", file.path, e.message);
						return;
					}
					if (this.current_file != file) {
						return;
					}
					if (response.error != null) {
						GLib.warning("Failed to load diff parts for %s: %s", file.path, response.error.message);
						return;
					}
					if (response.retval.type() != GLib.Type.INVALID) {
						parts = (Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object();
					}
				}
```

#### ✔️ Phase 5 — Keep the staged review paint without resetting the buffer

- **Keep Phases 1-4.**
  - `contents()` stays a non-mutating getter.
  - `apply_ranges()` still skips `diff-remove` lines.
  - `apply_staged_edits()` still diffs `staged_before` against live `contents()`.
  - `show_pending_diff()` still paints `staged_parts` while `pending_update` is true.
- **Strip the red review lines before the staged repaint.**
  - Path Q painted onto a buffer that still had `diff-remove` lines. `contents()` was wrong.
  - Path P deleted those red lines with localized GTK deletes, then painted. The selection stayed.
  - Clear the leftover `diff-add` and `diff-remove` tags after those deletes.
- **Rebuild filled live parts on the incoming proposal spans.**
  - Path A rebuilds one unchanged run of the whole file. `apply_parts` then deletes that run and moves the mark to offset 0.
  - Path B and path S slice the kept source lines on the incoming proposal spans. The selection stayed.
- **Make `apply_parts` insert the trailing blank line encoded by a hunk that already ends with newline.**
  - `Differ` and `FileHistory.parts` join hunk lines with `string.joinv("\n", ...)`. A blank last hunk line therefore ends `hunk_add` with `\n`.
  - Path Y showed current `apply_parts` inserts `INS\n` as one GTK line and drops the blank.
  - Path S used the temporary pad that always appends `\n` when the insert is not at the end of the buffer. Both paints kept `contents()`, the review paint, and the selection.
- **Do not replace the live buffer with `set_text` or `replace_text(contents())`.**
  - Paths D, H, and U restored source text and dropped the selection.
- **Verify.**
  - `offline-review` keeps `contents()`, the review paint, and the unrelated selection after staged paint.
  - `remote-review` keeps the same three after the live write.
  - Then rerun `fresh` and `deleted`. Do not add `turn_done` to `existing`, `remote`, or `remote-headless`.

##### `liboccoder/ChangeView.vala` — `apply_parts()` inserts a trailing blank hunk line

#### Remove

The insert that adds a newline only when the hunk text has none:

```vala
				if (text != "" && !at_end && !text.has_suffix("\n")) {
					text = text + "\n";
				}
```

#### Replace with

Always terminate a non-final insert with newline. A hunk that already ends with newline then keeps its blank last line.

```vala
				if (text != "" && !at_end) {
					text = text + "\n";
				}
```

##### `liboccoder/SourceView.vala` — `apply_staged_edits()` strips red lines and rebuilds proposal spans

#### Remove

The empty-hunk rebuild and apply on the still-painted buffer:

```vala
				if (this.change_view.parts.size > 0) {
					var live = this.change_view.proposal(file,
						new Gee.ArrayList<OLLMfiles.FileDiffPart>());
					this.change_view.parts.clear();
					this.change_view.parts.add_all(live.parts);
				}
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
```

#### Replace with

Delete the red review lines, rebuild live parts on the incoming proposal spans, then paint.

```vala
				var gtk = file.buffer as GtkSource.Buffer;
				var remove_tag = gtk.tag_table.lookup("diff-remove");
				Gtk.TextIter cursor;
				gtk.get_start_iter(out cursor);
				while (!cursor.is_end()) {
					if (!cursor.has_tag(remove_tag)) {
						if (!cursor.forward_line()) {
							break;
						}
						continue;
					}
					var line_end = cursor;
					if (!line_end.ends_line()) {
						line_end.forward_to_line_end();
					}
					if (!line_end.is_end()) {
						line_end.forward_char();
					}
					gtk.delete(ref cursor, ref line_end);
				}
				var add_tag = gtk.tag_table.lookup("diff-add");
				Gtk.TextIter tag_start;
				Gtk.TextIter tag_end;
				gtk.get_start_iter(out tag_start);
				gtk.get_end_iter(out tag_end);
				gtk.remove_tag(add_tag, tag_start, tag_end);
				gtk.remove_tag(remove_tag, tag_start, tag_end);
				gtk.remove_source_marks(tag_start, tag_end, "diff-add");
				gtk.remove_source_marks(tag_start, tag_end, "diff-remove");
				var proposal = this.change_view.proposal(file, parts);
				if (this.change_view.parts.size < 1) {
					this.change_view.apply(proposal);
					this.review_bar.update_diff(parts, this.review_bar.file_index);
					return;
				}
				var kept = this.change_view.proposal(file,
					new Gee.ArrayList<OLLMfiles.FileDiffPart>());
				var lines = kept.parts.get(0).hunk_add.split("\n");
				this.change_view.parts.clear();
				for (var i = 0; i < proposal.parts.size; i++) {
					var inc = proposal.parts.get(i);
					var add = "";
					if (inc.new_line_end >= inc.new_line_start &&
						inc.new_line_start >= 1 &&
						inc.new_line_end <= lines.length) {
						add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
					}
					var live = new OLLMfiles.FileDiffPart() {
						unchanged = true,
						old_line_start = inc.old_line_start,
						old_line_end = inc.old_line_end,
						new_line_start = inc.new_line_start,
						new_line_end = inc.new_line_end,
						hunk_add = add
					};
					live.update_sum();
					this.change_view.parts.add(live);
				}
				this.change_view.apply(proposal);
				this.review_bar.update_diff(parts, this.review_bar.file_index);
```

#### ✔️ Phase 6 — Keep the caret when an open review refreshes in place

- **Keep Phases 1-5.**
  - Staged paint still strips red lines, rebuilds proposal spans, and applies without `set_text`.
  - `contents()` stays a non-mutating getter.
- **Do not jump the caret when the review bar already has parts for the open file.**
  - Live `apply_ranges()` kept the `oldish` selection.
  - Phase 5 paint kept the named mark at offset 97.
  - `update_diff()` then called `navigate_to_line()` because the staged hunks have `id` 0, so `place_kept` was false.
  - `place_cursor()` cleared the selection. The cursor landed on line 4, the first staged hunk.
  - The pending refresh after that paint jumps the same way.
- **Keep the first-open jump.**
  - Opening a pending file still calls `update_diff()` with an empty bar part list, so that first paint still goes to the first hunk.
  - User band clicks still call `navigate_to_line()`.
- **Verify.**
  - `offline-review` still keeps `contents()`, the review paint, and the unrelated selection.
  - `remote-review` keeps the same three after the live write, save, and refresh.
  - Set `turn_done` again before the later whole-file write in `remote-review` only. `flush()` clears `turn_done` after the first save.
  - Then rerun `fresh` and `deleted`. Do not add `turn_done` to `existing`, `remote`, or `remote-headless`.

##### `liboccoder/Diff/ReviewBar.vala` — `update_diff()` skips the hunk jump on an in-place refresh

#### Add

Remember whether the bar already had parts, before those parts are replaced:

```vala
			var had_parts = this.parts.size > 0;
```

Place that line immediately above the existing `same_file` assignment.

#### Remove

The jump that runs whenever the previous hunk id was not kept:

```vala
			if (editor_is_bar && !this.place_kept && this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
```

#### Replace with

Jump only on the first paint of an empty bar. An in-place refresh keeps the caret.

```vala
			if (editor_is_bar && !this.place_kept && !had_parts && this.active >= 0) {
				this.source_view.navigate_to_line(this.buffer_line(this.active), true);
			}
```

##### `tests/review-flow-test.vala` — `remote-review` sets `turn_done` again before the later whole-file write

#### Add

`flush()` clears `turn_done` after the first save. The later `remote-review` write needs that flag again:

```vala
				if (path_case == "remote-review") {
					tool.capture.turn_done = true;
				}
```

Place that block immediately above the existing later write:

```vala
				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n    new\n<</write>>\n", true);
```

#### ✔️ Phase 7 — Save the staged trailing newline GTK `contents()` drops

- **Keep Phases 1-6.**
  - The SEARCH/REPLACE write already keeps `contents()`, the review paint, and the unrelated selection.
  - `contents()` stays a non-mutating getter. Do not restore a trailing newline from painted `get_text()`.
- **When a pending save reads GTK `contents()`, keep a trailing newline that is still on the staged working copy.**
  - The later whole-file write stages `    new\n`.
  - GTK `contents()` returns `    new` as soon as that text is in the buffer.
  - `flush()` currently saves that getter, so the daemon body loses the newline.
  - Restore the staged text only when `contents()` is exactly that staged text with the trailing newline removed.
  - If the live source differs by more than that newline, keep saving `contents()` so unsaved editor edits stay in the write.
- **Verify.**
  - `offline-review` must keep the SEARCH/REPLACE staged source, then save `    new\n` after the later whole-file replace.
  - `remote-review` keeps the SEARCH/REPLACE selection, then saves `    new\n`.
  - Rerun `fresh` and `deleted`.
  - Do not add `turn_done` to `existing`, `remote`, or `remote-headless`.

##### `liboctools/EditMode/Stream.vala` — pending `flush()` keeps a staged trailing newline

#### Remove

The pending save that always replaces the staged working copy with GTK `contents()`:

```vala
				var save_text = this.staged.get(stage_path);
				if (staged_file.pending_update && staged_file.buffer != null) {
					save_text = staged_file.buffer.contents();
				}
```

#### Replace with

Keep `contents()` for unsaved editor edits. If that getter only dropped the staged trailing newline, save the staged text.

```vala
				var save_text = this.staged.get(stage_path);
				if (staged_file.pending_update && staged_file.buffer != null) {
					save_text = staged_file.buffer.contents();
					if (!save_text.has_suffix("\n") &&
						this.staged.get(stage_path).has_suffix("\n") &&
						save_text == this.staged.get(stage_path)[0:this.staged.get(stage_path).length - 1]) {
						save_text = this.staged.get(stage_path);
					}
				}
```

##### `ollmapp/android/tools/EditMode/Stream.vala` — same pending save

#### Remove

```vala
				var save_text = this.staged.get(stage_path);
				if (staged_file.pending_update && staged_file.buffer != null) {
					save_text = staged_file.buffer.contents();
				}
```

#### Replace with

```vala
				var save_text = this.staged.get(stage_path);
				if (staged_file.pending_update && staged_file.buffer != null) {
					save_text = staged_file.buffer.contents();
					if (!save_text.has_suffix("\n") &&
						this.staged.get(stage_path).has_suffix("\n") &&
						save_text == this.staged.get(stage_path)[0:this.staged.get(stage_path).length - 1]) {
						save_text = this.staged.get(stage_path);
					}
				}
```

### LLM

- ℹ️ Related: [approval/review flow §2.3–2.4](../../specifications/file-02-agent-editing-flow.md#23-existing-files-and-edits-outside-the-stream), [§3.1–3.2](../../specifications/file-03-approval-and-rejection.md#31-open-a-file-for-review), and [incremental review repaint constraints](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
- ℹ️ The previous [matching fix](2026-12-05-FIXED-write-search-replace-matching.md) moved validation to a working copy to prevent partial edits. This report keeps that guarantee and addresses the way successful edits reach the editor.
- ✔️ Phase 1 applied as approved. No changes were made to the review repaint, save timing, or notification flow.
- ℹ️ The new GTK regression reproduced the selection loss before the fix. It covers the Write tool and a GtkSource file buffer, not the open `SourceView` review repaint.
- ℹ️ The range change passed all seven targeted review and write-stream tests, including the new selection and mark assertions. Valadoc built.
- ℹ️ A follow-up GtkSource probe verified ordered line ranges with CRLF, UTF-8, bare CR, Unicode paragraph separators, and an unterminated final line.
- ℹ️ 2026-12-19 session `17-55-59` on `gtktest1/testing_file.txt`: a SEARCH/REPLACE delete reported applied, then saved the wrong lines while the review bar stayed on one hunk.
- 🚫 Do not add `plain()`. `contents()` is already the source text.
- 🚫 Do not make GTK `contents()` delete `diff-remove` lines or clear review tags. That getter is used by matching, save, `ReviewBar` restore compare, and `Stream.flush`. Mutating it unpaints the editor on an ordinary read.
- 🚫 Do not change [`File.read`](../../../libocfiles/File.vala) to skip `replace_text`, and do not change [`GtkSourceFileBuffer.sync_to_file`](../../../liboccoder/GtkSourceFileBuffer.vala) or [`save_file`](../../../liboccoder/SourceView.vala) as part of this phase. Those paths are outside the remaining SEARCH/REPLACE range bug.
- 🚫 Do not weaken the headless write-stream check, stub `File.read` from local disk, or add `turn_done` to the existing `remote` case as a silent test rewrite.
- ℹ️ The rejected mutating Phase 2 apply is reverted. Product files for this bug match HEAD except the unrelated Tool prompt sentence, which stays.
- ℹ️ GTK `apply_ranges` still counts literal LF delimiters. Skipping `diff-remove` uses the same tag `contents()` already skips.
- ℹ️ `proposal()` currently splits `get_text()`. Unpainted review keeps that split. A painted buffer must split the kept source lines, or red lines shift the unchanged-run line numbers.
- 🚫 Do not switch ordinary `proposal()` to GTK `contents()`. That getter drops a trailing newline, and unpainted review currently splits `get_text()`.
- ℹ️ The first Phase 2 draft set `turn_done` for every remote case and opened `remote-review` before `replace_text(source)`. That would rewrite the existing remote tests and wipe the review paint.
- ℹ️ Empty `change_view.parts` still takes the first-paint `set_text` path in `ChangeView.apply()`. Filled parts take `apply_parts`. After `apply_ranges()`, those filled parts must be rebuilt from the live buffer, or `apply_parts` edits against the previous paint.
- ℹ️ Ordinary `show_pending_diff()` refresh still clears parts and `File.read`s a painted file. Only `pending_update` keeps the live staged buffer.
- ℹ️ The new `remote-review` case opens `SourceView` after the CRLF source is in the buffer, paints the `    old` hunk, and sets `turn_done` only for that case. Existing `remote` and `remote-headless` cases stay as they are.
- ℹ️ Apply of the approved Phase 2 fence failed to compile: `proposal()` already declares `var text` for an accepted hunk later in the same method. The source-text local is `file_text`.
- ℹ️ The first `remote-review` fence opened `new OLLMfiles.File` with the same path. That is a different instance from the tool's cached `file`, so `apply_action()` skipped the open-buffer update. The case now opens that cached `file`.
- ℹ️ GTK `contents()` and the staged save use LF line separators. `remote-review` compares against `expected` after CR, CRLF, and U+2029 become LF. `remote` still compares `get_text()` to the original CR `expected`.
- ℹ️ Review paint tags GTK lines. A CR/U+2029 prefix makes hunk line 3 land on `paragraph`, so `contents()` is no longer the SEARCH source. `remote-review` loads LF source and paints `    old` at line 5. `remote` keeps the CRLF buffer.
- ℹ️ `test-review-flow` now stays on `pending-a` after that file is finished. Spec **4.1** stays on the reviewed file.
- ℹ️ `existing`, `remote`, and `remote-headless` still never set `turn_done`, so `flush()` does not save. HEAD tests have the same gap. Do not add `turn_done` to those cases here.
- ✔️ Phase 2 product fences are in the tree. The unapproved fold/rebuild was not left in `SourceView`.
- 🚫 Do not add product `GLib.debug` or another live-code paint hack to chase `remote-review`. The offline case is the repro.
- ℹ️ `offline-review` builds a GTK `File` buffer, paints the `    old` hunk, matches the four contextual hunks against `contents()`, applies the ranges, then paints staged hunks with the same part construction as `SourceView.apply_staged_edits()`.
- ℹ️ After `apply_ranges()`, the offline buffer is the expected staged source with no review lines. The previous review paint sat inside the replaced ranges, so those red and green lines left with the deleted source.
- ℹ️ Filled `change_view.parts` still describe that previous paint. `apply()` therefore takes `apply_parts` against a buffer that no longer matches those parts.
- ℹ️ Sequential staged ranges overlap on the final buffer. Hunk 1 is `new` → `updated  ` at line 5. Hunk 0's new lines are 4-7.
- ✔️ Phase 3 is in the tree. Offline staged paint now keeps `contents()` equal to the staged source.
- ℹ️ `Differ` is marked deprecated for client review diffs. `SourceView.show_diff` still constructs it. Server `FileHistory.parts` is not available until the response-end save.
- ℹ️ Offline staged paint still clears the unrelated selection and moves the named mark to offset 0. `contents()` stays correct, so this is not the earlier whole-source corruption.
- ℹ️ `remote-review` saved the expected body. The later `contents()` mismatch matches painting the stub's original `    old` history hunk onto the staged buffer while `pending_update` is still true.
- ℹ️ `fresh` and `deleted` still pass. `existing`, `remote`, and `remote-headless` still fail the known `turn_done` gap.
- ✔️ Phase 4 is in the tree. `remote-review` now keeps `contents()` and the saved body equal to the staged source while `pending_update` is true.
- ℹ️ The live-parts capture shows the Phase 3 rebuild as one unchanged run of lines 1-16. The incoming proposal starts with the unchanged gap on lines 1-4.
- ℹ️ `FileDiffPart.compare` returns 0 when neither the line numbers nor the checksum match. `apply_parts` then takes and puts, which deletes the current span.
- ℹ️ Path B kept the first unpainted staged paint. After that paint the GTK buffer had 22 lines and `contents()` had 16.
- ℹ️ Path E used that same span rebuild on the second painted write. The selection stayed on `oldish`. `contents()` was wrong.
- ℹ️ Path L kept the selection and then `contents()` included the old review lines. `apply_parts` removes `diff-remove` tags on a matching unchanged span.
- 🚫 Do not propose the span rebuild from the first-paint result alone. The second painted write failed that rebuild.
- ℹ️ Path R kept the first paint after a trailing newline was added. Path T still failed the second paint after that newline was removed. The trailing newline on `get_text()` is not the second-paint corruption.
- ℹ️ Path X failed on a never-painted second-write buffer whose live parts already matched the incoming proposal. The leftover review paint is not the only second-paint fault.
- ℹ️ Path Y inserted `INS\n` for two new lines and dropped the blank. Path Z inserted `INS` for one new line and kept it. `apply_parts` currently treats a trailing newline as a line terminator only.
- ℹ️ Path Q kept the extra hunk newline and still painted onto red lines. `contents()` was wrong. The strip is required on the second painted write.
- ℹ️ Path S used the temporary `apply_parts` pad with the strip and span rebuild. Both paints and the refresh kept `contents()`, the review paint, and the `oldish` selection. The pad was reverted after that run.
- 🚫 Do not mutate stored `hunk_add` to force the extra newline. Path S kept the original proposal text.
- 🚫 Do not `set_text` or `replace_text(contents())` to unpaint. Paths D, H, and U dropped the selection.
- ✔️ Phase 5 is in the tree. Offline staged paint keeps `contents()`, the review paint, and the unrelated selection.
- ℹ️ `apply_staged_edits()` now returns early when `change_view.parts` is empty, so the span rebuild is not nested under that check.
- ℹ️ Live `apply_ranges()` keeps the `oldish` selection. Phase 5 paint keeps the named mark at offset 97. `update_diff()` then jumps to the first staged hunk and `place_cursor()` clears the selection.
- ℹ️ Staged `Differ` parts have `id` 0 and `file_history_id` 0. The previous review hunk had `id` 1, so `place_kept` stays false.
- ℹ️ Skipping only the staged `update_diff()` call kept the selection at `file_staged`. The later pending refresh still jumped to line 4.
- ℹ️ Skipping `navigate_to_line()` in `update_diff()` when the bar already had parts kept the live selection through staged paint, save, and refresh. That A/B is reverted.
- ℹ️ After that A/B, the later whole-file write in `remote-review` did not save. `flush()` sets `turn_done` false. The case needs `turn_done` again before that later write.
- 🚫 Do not restore the selection after `update_diff()`. The jump itself is what clears it.
- 🚫 Do not change `navigate_to_line()`. User band clicks still need to move the caret to the hunk.
- ✔️ Phase 6 is in the tree. `remote-review` keeps the `oldish` selection through staged paint, save, and refresh.
- ℹ️ After Phase 6, the later whole-file write saved `    new`. The staged body was `    new\n`. GTK `contents()` dropped the trailing newline before paint, and `flush()` saved that getter.
- ℹ️ Differ on that later write used `contents()` `    new`, so the staged hunk was `new=1-1 add=    new`.
- 🚫 Do not restore a trailing newline in GTK `contents()` from painted `get_text()`. Staged paint currently leaves an untagged empty last line even when the source has no trailing newline. That A/B failed the first write.
- 🚫 Do not disable the `apply_parts` insert pad. Blank source lines disappeared.
- 🚫 Do not skip the insert pad on the last GTK line as the save fix. The first paint stopped adding a fake newline, and the later whole-file paint also dropped the real staged newline.
- 🚫 Do not restore the GTK `contents()` trailing newline until staged paint and `Differ` keep that newline. The combined A/B kept `    new\n` after `replace_text`, then painted a glued buffer.
- ℹ️ Saving the staged working copy in `flush()` made `remote-review` pass. That skipped unsaved editor text, so it is not the proposal.
- ℹ️ Restoring the staged trailing newline only when `contents()` is otherwise the staged text also made `remote-review`, `offline-review`, `fresh`, and `deleted` pass. That A/B is reverted.
- 💩 If the user deletes only the staged trailing newline while the file is pending, Phase 7 would save the staged newline again. GTK `contents()` cannot currently report that deletion.
- ℹ️ The later whole-file save is reproduced offline. GTK `contents()` drops the trailing newline that Dummy keeps. `Differ` then sees `    new`. The simulated `flush()` save is `    new`.
- ℹ️ The earlier live A/B runs temporarily edited `contents()`, the `apply_parts` pad, and `flush()`, then reverted those product files before Phase 7 was approved.
- 🚫 Do not treat those live A/B product edits as the proposal. The offline case is the repro.
- ✔️ Phase 7 is in the tree. `flush()` restores the staged trailing newline only when GTK `contents()` is otherwise the staged text.
- ℹ️ `ollmapp/android/tools/EditMode/Stream.vala` is a symlink to `liboctools/EditMode/Stream.vala`, so the approved Android fence is the same file.
- ℹ️ After Phase 7, `offline-review`, `remote-review`, `fresh`, and `deleted` pass. `remote-review` keeps the `oldish` selection through the SEARCH/REPLACE save, then saves `    new\n`.
- ℹ️ `existing`, `remote`, and `remote-headless` still never set `turn_done`. Do not add `turn_done` to those cases here.
- ℹ️ `test-review-flow` now stays on the reviewed file after finish, and a later change notification does not switch away. Spec **4.1**.
- ✅ User confirmed the whole SEARCH/REPLACE buffer fix and asked to close this report.
- ✅ 2026-12-21 — archived. Remaining review-stack / incremental repaint work lives in [`docs/bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md`](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).

# File approval and rejection does not match spec 3

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Close the write-summary bug. That finishes spec 2. The code matches that spec.
- 🔷 Open a spec 3 bug for the approval and rejection deviations.
- 🔷 Estimate each section, then split the work into reviewable phases.
- 🔷 Phase 1 and Phase 2 are approved. Apply them, close this ticket, and open a new ticket for the other phases.

### Success scenario

- Opening a pending file still loads that history row's hunks (**3.1**).
- A band click still lands on the hunk, including removed preview lines (**3.1**).
- Accept and Reject of one hunk still call `FileDiffPart.apply` (**3.2**, **3.5**).
- Accept and Reject while a chat response is still staging that file stay local until the save (**3.2**).
- Accepting or rejecting one hunk updates that span and does not reread the whole file (**3.2**, **3.5**).
- Accept File leaves already rejected hunks rejected (**3.3**).
- Reject File leaves already accepted hunks accepted, and does not touch an older stacked round (**3.4**).
- Refresh and bulk decide are [closed](2026-12-12-FIXED-approval-review-refresh-and-bulk.md). Full-file undo is [closed](2026-12-13-FIXED-approval-full-file-undo.md).

### Current behavior

- What you said
  - Spec 2 is finished with the write-summary bug.
  - Spec 3 needs its own deviation list.
- Chunk Accept and Reject
  - One hunk is sent to the daemon and the bar moves to the next pending hunk.
  - After that, the open file is read back from the daemon and the whole buffer is painted again.
- Accept File and Reject File
  - The menu sends one `FileHistory.decide` for the open history row.
  - A hunk that was already decided the other way is rewritten to the new decision.
- Full-file undo
  - The menu item is Reset. It sends `FileHistory.decide` with action 0 while the file is still in the queue.
  - There is no checkpoint from opening the review, and none from a later agent edit.
- Accept All and Reject All
  - Both are ordinary menu clicks.
  - Each pending row is decided on its own. A failed path is not toasted.

### Codebase observed behavior

- **3.1** load. [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `show_pending_diff()` calls `FileHistory.parts` with the queue entry's `approve_id`.
- **3.1** band click. [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `on_map_clicked()` calls `navigate_to_line(buffer_line(i))`. `buffer_line()` adds the line count of earlier pending removals.
- **3.1** decided colors. The map uses `oc-diff-accepted` and `oc-diff-rejected`.
- **3.1** refresh. `show_pending_diff()` clears the painted diff and, when a diff was already active, calls `file.read()` before `ChangeView.proposal`. It does not put back the active hunk or the scroll position.

```vala
				if (repaint && !this.deleted_banner.visible) {
					try {
						yield file.read();
```

- **3.2** and **3.5** one hunk. `send_part()` calls `FileDiffPart.apply` with the hunk id and 1, -1, or 0, then `next()` when the action is not 0.
- **3.2** while staging. `send_part()` and `decide_file()` return before the RPC when `file.pending_update` is set.
- **3.2** and **3.5** repaint. After a hunk RPC, `send_part()` calls `show_pending_diff()` while any hunk is still open. That is the full `file.read()` above. Accept does not edit the span first. Reject edits the span, then still takes that full read.
- **3.3** and **3.4** file decision. The bulk menu calls `decide_file(approve_id, 1)` or `decide_file(approve_id, -1)`. [`ollmfilesd/FileDiffPart.vala`](../../../ollmfilesd/FileDiffPart.vala) `commit()` rewrites a part when the action is reject and the part is not already rejected, or when the action is not reject and the part is already rejected. It then stores `accepted` as that action.

```vala
			if ((action == -1 && this.accepted != -1) || (action != -1 && this.accepted == -1)) {
```

- **3.4** stacked rounds stay on [stacked hunk approval](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). `FileHistory.decide` commits the live parts of one history id.
- **3.6** a different file at the rejected path. `commit()` throws when the indexed file id is not the history row's file id. The display bug is [unapprove a rejected new file](2026-10-03-FIXED-unapprove-rejected-new-file.md).
- **3.7** unapprove of an accepted hunk. `commit()` does not enter that rewrite when the action is 0 and the part is already accepted. It sets `accepted` back to 0 and does not change the file text.
- **3.8** and **3.9** no checkpoints. The Reset item calls `decide_file(approve_id, 0)`. Nothing records a review state when the file is opened, or when the agent later edits it.
- **3.10** bulk. `accept-all-files` and `reject-all-files` run on `clicked` of the menu button. The handler starts `decide_file` for every queue row. It does not wait, toast a failure, or stop queue updates until the set finishes.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Sizes are product lines, not tests. One phase is one review.
- Phase 1 and Phase 2 are applied. Phases 3 and 4 are [closed](2026-12-12-FIXED-approval-review-refresh-and-bulk.md). Phases 5 and 6 are [closed](2026-12-13-FIXED-approval-full-file-undo.md).
- The older stacked round stays on [stacked hunk approval](../2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). It is not a phase here.

### Phase 1 — Leave an already decided hunk alone (**3.3**, **3.4**) ✔️

- About 40 lines. [`ollmfilesd/FileDiffPart.vala`](../../../ollmfilesd/FileDiffPart.vala) `commit()` and [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `decide_file()`.
- Accept File skips hunks that are already rejected. Reject File skips hunks that are already accepted.
- Reset (`action` 0) still clears every hunk.
- The visible-round rule is the stacked report, not this phase.

**Why:** `FileHistory.decide` runs `commit()` on every hunk with the same action. Accept File currently restores a rejected hunk and marks it accepted. Reject File currently reverts an accepted hunk and marks it rejected. The open buffer repeats that rewrite before the repaint.

**Where:** The start of `commit()`, the `pending_update` loop in `decide_file()`, and the buffer `write` test in that same method.

**Depends on:** none.

#### Remove

The first paragraph of the `commit()` docblock.

```vala
		 * Store one decision and write the project file when the
		 * hunk text on disk has to change.
		 *
		 * Reject writes ''hunk_remove'' and reset of a rejected hunk
```

#### Replace with

```vala
		 * Store one decision and write the project file when the
		 * hunk text on disk has to change.
		 *
		 * A file accept or file reject leaves a hunk that is
		 * already decided unchanged. Reset still runs.
		 * Reject writes ''hunk_remove'' and reset of a rejected hunk
```

#### Remove

After the missing-history throw, before the remembered list is loaded.

```vala
			if (histories.size == 0) {
				throw new GLib.IOError.FAILED("history row not found");
			}
			var list = history.live.get((int) this.file_history_id);
```

#### Replace with

```vala
			if (histories.size == 0) {
				throw new GLib.IOError.FAILED("history row not found");
			}
			if (action != 0 && this.accepted != 0) {
				return 0;
			}
			var list = history.live.get((int) this.file_history_id);
```

#### Remove

The staged-file branch at the start of `decide_file()`.

```vala
			if (file != null && file.pending_update) {
				foreach (var part in this.parts) {
					part.accepted = action;
				}
				this.map_area.queue_draw();
				return;
			}
```

#### Replace with

Open hunks take the file action. The map uses the hunk decision, so that decision is stored too.

```vala
			if (file != null && file.pending_update) {
				for (var i = 0; i < this.parts.size; i++) {
					if (action != 0 && this.parts.get(i).accepted != 0) {
						continue;
					}
					this.parts.get(i).accepted = action;
					if (i >= this.hunks.size) {
						continue;
					}
					this.hunks.get(i).decision = action == 1 ? HunkDecision.ACCEPTED
						: (action == -1 ? HunkDecision.REJECTED : HunkDecision.PENDING);
				}
				this.map_area.queue_draw();
				return;
			}
```

#### Remove

The buffer rewrite test after a saved file decision.

```vala
				var write = (action == -1 && before.accepted != -1)
					|| (action != -1 && before.accepted == -1);
```

#### Replace with

Reject writes an open hunk. Reset still restores a rejected hunk. Accept leaves the buffer text as it is.

```vala
				var write = action == 0 ? before.accepted == -1
					: (action == -1 ? before.accepted == 0 : false);
```

### Phase 2 — Update the hunk span (**3.2**, **3.5**) ✔️

- About 150 lines. [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `send_part()` and [`liboccoder/ChangeView.vala`](../../../liboccoder/ChangeView.vala) `apply_parts()`.
- Reject already edits one span, then calls `show_pending_diff()`, which `file.read()`s the whole buffer. Accept does not edit the span and takes that same read.
- This phase edits the span for accept, reject, and unapprove, and drops the tags on a decided span. It does not call `file.read()` to clear highlights.
- `decide_file()` still calls `show_pending_diff()`. That reload is not this phase.

**Why:** After `FileDiffPart.apply`, the open buffer should show that hunk's result. Accept keeps the proposed lines and clears their highlight. Reject replaces the painted lines with `hunk_remove`. Unapprove puts the red and green preview back. The full-file read was doing that paint, and it replaces the whole buffer.

**Where:** `send_part()` calls new `paint_span()` instead of editing the buffer inline, and it no longer calls `show_pending_diff()`. `apply_parts()` clears highlight on an unchanged span. The staged `pending_update` return stays as it is.

**Depends on:** none.

#### Remove

The docblock sentence above `send_part()`.

```vala
		 * ''FileDiffPart.apply'' for the active hunk, then the next pending band.
		 *
		 * @param action 1 accept, -1 reject, 0 reset
```

#### Replace with

```vala
		 * ''FileDiffPart.apply'' for the active hunk, then the next pending band.
		 *
		 * {@link paint_span} updates that hunk in the open buffer.
		 * It does not reread the file.
		 *
		 * @param action 1 accept, -1 reject, 0 reset
```

#### Remove

The span edit after a saved hunk decision. It runs for reject only, and it starts at the file line, so earlier red preview lines shift it.

```vala
			if (file != null && (action == -1 || before.accepted == -1)) {
				var add_count = before.new_line_end < before.new_line_start
					? 0 : before.new_line_end - before.new_line_start + 1;
				var remove_count = before.old_line_end < before.old_line_start
					? 0 : before.old_line_end - before.old_line_start + 1;
				var span = before.accepted == -1 ? remove_count : add_count;
				var want = action == -1 ? before.hunk_remove : before.hunk_add;
				var buffer = file.buffer as Gtk.TextBuffer;
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, before.new_line_start - 1);
				end_iter = start_iter;
				var at_end = start_iter.is_end();
				if (span > 0 && buffer.get_iter_at_line(
					out end_iter, before.new_line_start - 1 + span)) {
					at_end = false;
				}
				if (span > 0 && at_end) {
					buffer.get_end_iter(out end_iter);
				}
				buffer.delete(ref start_iter, ref end_iter);
				if (want != "") {
					var replacement = want;
					if (!at_end) {
						replacement = want + "\n";
					}
					buffer.insert(ref start_iter, replacement, -1);
				}
			}
```

#### Replace with

`send_part()` does not wrap the paint. `paint_span()` returns when `file` is null, then `send_part()` still finishes the queue refresh.

```vala
			this.paint_span(file, before, part_index, action);
```

#### Add

Before `decide_file()`. `before` is the hunk before the reply. `top` is its editor line, including earlier pending removals. The reply's shifted line numbers are not used.

```vala
		/**
		 * Write one decided hunk into the open buffer.
		 *
		 * Returns when file is null. Accept drops the red preview
		 * and the highlight on the lines that stay. Reject writes
		 * ''hunk_remove''. Unapprove puts the red and green preview
		 * back.
		 *
		 * @param file open file, or null when nothing is current
		 * @param before hunk as it was before the apply reply
		 * @param part_index position in {@link parts}
		 * @param action 1 accept, -1 reject, 0 reset
		 */
		private void paint_span(
			OLLMfiles.File? file,
			OLLMfiles.FileDiffPart before,
			int part_index,
			int action)
		{
			if (file == null) {
				return;
			}
			var add_count = before.new_line_end < before.new_line_start
				? 0 : before.new_line_end - before.new_line_start + 1;
			var remove_count = before.old_line_end < before.old_line_start
				? 0 : before.old_line_end - before.old_line_start + 1;
			var extra = 0;
			for (var n = 0; n < part_index; n++) {
				if (this.parts.get(n).accepted != 0) {
					continue;
				}
				if (this.parts.get(n).old_line_end < this.parts.get(n).old_line_start) {
					continue;
				}
				extra += this.parts.get(n).old_line_end - this.parts.get(n).old_line_start + 1;
			}
			var top = before.new_line_start - 1 + extra;
			if (top < 0) {
				top = 0;
			}
			var buffer = file.buffer as GtkSource.Buffer;
			var add_tag = buffer.tag_table.lookup("diff-add");
			var remove_tag = buffer.tag_table.lookup("diff-remove");
			if (action == 1 && remove_count > 0) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, top);
				if (!buffer.get_iter_at_line(out end_iter, top + remove_count)) {
					buffer.get_end_iter(out end_iter);
				}
				buffer.delete(ref start_iter, ref end_iter);
			}
			if (action == 1 && add_count > 0) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, top);
				if (!buffer.get_iter_at_line(out end_iter, top + add_count)) {
					buffer.get_end_iter(out end_iter);
				}
				buffer.remove_tag(add_tag, start_iter, end_iter);
				buffer.remove_tag(remove_tag, start_iter, end_iter);
				buffer.remove_source_marks(start_iter, end_iter, "diff-add");
				buffer.remove_source_marks(start_iter, end_iter, "diff-remove");
			}
			if (action == -1) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				var painted = remove_count + add_count;
				buffer.get_iter_at_line(out start_iter, top);
				end_iter = start_iter;
				var at_end = start_iter.is_end();
				if (painted > 0 && buffer.get_iter_at_line(out end_iter, top + painted)) {
					at_end = false;
				}
				if (painted > 0 && at_end) {
					buffer.get_end_iter(out end_iter);
				}
				if (painted > 0) {
					buffer.delete(ref start_iter, ref end_iter);
				}
				if (before.hunk_remove != "") {
					var replacement = before.hunk_remove;
					if (!at_end) {
						replacement = before.hunk_remove + "\n";
					}
					buffer.insert(ref start_iter, replacement, -1);
				}
			}
			if (action == 0 && before.accepted == -1) {
				Gtk.TextIter start_iter;
				Gtk.TextIter end_iter;
				buffer.get_iter_at_line(out start_iter, top);
				end_iter = start_iter;
				var at_end = start_iter.is_end();
				if (remove_count > 0 && buffer.get_iter_at_line(out end_iter, top + remove_count)) {
					at_end = false;
				}
				if (remove_count > 0 && at_end) {
					buffer.get_end_iter(out end_iter);
				}
				if (remove_count > 0) {
					buffer.delete(ref start_iter, ref end_iter);
				}
				var preview = before.hunk_remove == "" ? before.hunk_add
					: (before.hunk_add == "" ? before.hunk_remove
						: before.hunk_remove + "\n" + before.hunk_add);
				if (preview != "" && !at_end) {
					preview = preview + "\n";
				}
				if (preview != "") {
					buffer.insert(ref start_iter, preview, -1);
				}
			}
			if (action == 0 && before.accepted == 1 && remove_count > 0) {
				Gtk.TextIter start_iter;
				var at_end = !buffer.get_iter_at_line(out start_iter, top);
				if (at_end) {
					buffer.get_end_iter(out start_iter);
				}
				var replacement = before.hunk_remove;
				if (!at_end) {
					replacement = before.hunk_remove + "\n";
				}
				buffer.insert(ref start_iter, replacement, -1);
			}
			if (action == 0 && before.accepted != 0 && remove_count > 0) {
				Gtk.TextIter tag_start;
				Gtk.TextIter tag_end;
				buffer.get_iter_at_line(out tag_start, top);
				if (!buffer.get_iter_at_line(out tag_end, top + remove_count)) {
					buffer.get_end_iter(out tag_end);
				}
				buffer.apply_tag(remove_tag, tag_start, tag_end);
				for (var line = top; line < top + remove_count; line++) {
					Gtk.TextIter mark_at;
					if (!buffer.get_iter_at_line(out mark_at, line)) {
						continue;
					}
					buffer.create_source_mark(null, "diff-remove", mark_at);
				}
			}
			if (action == 0 && before.accepted != 0 && add_count > 0) {
				Gtk.TextIter tag_start;
				Gtk.TextIter tag_end;
				buffer.get_iter_at_line(out tag_start, top + remove_count);
				if (!buffer.get_iter_at_line(out tag_end, top + remove_count + add_count)) {
					buffer.get_end_iter(out tag_end);
				}
				buffer.apply_tag(add_tag, tag_start, tag_end);
				for (var line = top + remove_count; line < top + remove_count + add_count; line++) {
					Gtk.TextIter mark_at;
					if (!buffer.get_iter_at_line(out mark_at, line)) {
						continue;
					}
					buffer.create_source_mark(null, "diff-add", mark_at);
				}
			}
			buffer.set_modified(false);
		}
```

#### Remove

The full reload after a hunk that is still open.

```vala
			if (file != null && chunk_open) {
				yield this.source_view.show_pending_diff(file);
			}
```

#### Remove

The skip in `apply_parts()` when both sides describe the same span.

```vala
					if ((rel == 2 || rel == 3) && cur.unchanged == inc.unchanged) {
						at += cur.new_line_end < cur.new_line_start ? 0 : cur.new_line_end - cur.new_line_start + 1;
						if (!cur.unchanged) {
							at += cur.old_line_end < cur.old_line_start ? 0 : cur.old_line_end - cur.old_line_start + 1;
						}
						i++;
						j++;
						continue;
					}
```

#### Replace with

A matching plain span drops leftover highlight. A matching diff span still just moves past it.

```vala
					if ((rel == 2 || rel == 3) && cur.unchanged == inc.unchanged) {
						var span = cur.new_line_end < cur.new_line_start ? 0 : cur.new_line_end - cur.new_line_start + 1;
						if (!cur.unchanged) {
							span += cur.old_line_end < cur.old_line_start ? 0 : cur.old_line_end - cur.old_line_start + 1;
						}
						if (cur.unchanged && span > 0) {
							Gtk.TextIter tag_start;
							Gtk.TextIter tag_end;
							this.buffer.get_iter_at_line(out tag_start, at);
							if (!this.buffer.get_iter_at_line(out tag_end, at + span)) {
								this.buffer.get_end_iter(out tag_end);
							}
							this.buffer.remove_tag(add_tag, tag_start, tag_end);
							this.buffer.remove_tag(remove_tag, tag_start, tag_end);
							this.buffer.remove_source_marks(tag_start, tag_end, "diff-add");
							this.buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
						}
						at += span;
						i++;
						j++;
						continue;
					}
```

#### Remove

After the green source marks on a written part, before the span advance.

```vala
						this.buffer.create_source_mark(null, "diff-add", mark_at);
					}
				}
				at += span;
				j++;
```

#### Replace with

Plain text just written into the span is not highlighted.

```vala
						this.buffer.create_source_mark(null, "diff-add", mark_at);
					}
				}
				if (inc.unchanged && span > 0) {
					Gtk.TextIter tag_start;
					Gtk.TextIter tag_end;
					this.buffer.get_iter_at_line(out tag_start, at);
					if (!this.buffer.get_iter_at_line(out tag_end, at + span)) {
						this.buffer.get_end_iter(out tag_end);
					}
					this.buffer.remove_tag(add_tag, tag_start, tag_end);
					this.buffer.remove_tag(remove_tag, tag_start, tag_end);
					this.buffer.remove_source_marks(tag_start, tag_end, "diff-add");
					this.buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
				}
				at += span;
				j++;
```

### LLM

- ℹ️ Spec 3: [`docs/specifications/file-03-approval-and-rejection.md`](../../specifications/file-03-approval-and-rejection.md).
- ℹ️ Spec 2 reply is user-confirmed in [who sends the write summary](2026-12-12-FIXED-write-summary-reply.md).
- ℹ️ Spec 2 **2.4** queue follow closed in [finishing and leaving review](2026-12-15-FIXED-finishing-leaving-review.md). Umbrella: [agent editing spec 2](2026-12-19-CLOSED-agent-editing-flow-spec-mismatches.md). Not part of this report.
- ℹ️ **3.1** added and deleted files, and a deletion with nothing to restore, stay on the closed bugs named from [the spec index](../../specifications/file-approval-review-flow.md). Not re-opened here.
- ℹ️ Phase 1 and Phase 2 are in the tree. `commit()` returns before a file accept or file reject touches a hunk whose `accepted` is already set. `send_part()` calls `paint_span()` and does not call `show_pending_diff()`.
- ℹ️ Phases 3 and 4 are [closed](2026-12-12-FIXED-approval-review-refresh-and-bulk.md). Phases 5 and 6 are [closed](2026-12-13-FIXED-approval-full-file-undo.md).
- 🚫 Do not propose a full-buffer `file.read()` as the way to clear highlights. The stacked-approval report already rejects that.

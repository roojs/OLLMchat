# Editor is not locked while a review decision is in flight (spec 4.4)

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Split spec **4.4** out of [finishing and leaving review](done/2026-12-15-FIXED-finishing-leaving-review.md) and track it here.
- 🔷 Close the parent report once **4.1**–**4.3** are done.
- 🔷 Put both code fixes in this report (**Remove** / **Replace with** / **Add** fences).

### Success scenario

- The editor is visually locked while a hunk or file decision RPC is in flight (**4.4**).
- Extra Accept and Reject clicks wait until that decision finishes (**4.4**).
- Incoming LLM writes wait until that decision finishes (**4.4**).
- A late reply for a file that is no longer open updates the queue only; it does not repaint the open editor (**4.4**).

### Current behavior

- In flight
  - A second hunk click during `send_part()` is dropped.
  - The editor stays editable.
  - A new agent write is not held until the decision returns.
- Late reply
  - `show_pending_diff()` already returns when the open file changed before `ChangeView.apply`.
  - `paint_span()` and the `decide_file()` buffer edit can still run on the `File` captured when the call started.

### Codebase observed behavior

- **4.4** hunk lock. [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `part_sending` makes a second `send_part()` return. It does not change `editable`.
- **4.4** file decision. `decide_file()` has no in-flight guard beyond per-part sending.
- **4.4** late paint. [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `show_pending_diff()` returns when `current_file != file` before `ChangeView.apply`. Other paths on the captured `File` can still touch buffer or map state.
- **4.4** writes while deciding. [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `file_writing` and `refreshed` are not gated on an in-flight decision.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Scope is spec [**4.4**](../specifications/file-04-finishing-and-leaving-review.md#44-while-a-decision-is-in-flight-or-a-late-response-arrives) only. Parent [**4.1**–**4.3**](done/2026-12-15-FIXED-finishing-leaving-review.md) is closed.
- Apply **Phase 1** then **Phase 2**. Same pattern as **`bulk_hold`**: a public **`decision_hold`** on the review bar, deferred **`refresh`**, deferred **`file_staged`** replay via **`apply_staged_edits`**.
- Mock **`pending_update`** paths in **`send_part`** / **`decide_file`** stay local and do not take **`decision_hold`**.
- 🚫 No new queue item type. **`FileWithHistory`** is the daemon review queue row, not a deferred click. **`HunkDecision`** is map/band state, not RPC work. Defer hunk clicks with **`Gee.ArrayList<int>`** (action only; **`send_part`** uses **`active`** at run time). Defer at most one **`FileHistory.decide`** with **`pending_file_history_id`** / **`pending_file_action`** (same single-slot style as **`decision_staged_file`**). Drain pending hunks before a pending file decide.

### Phase 1 — Lock editor, queue decisions (`liboccoder/Diff/ReviewBar.vala`)

**Why:** One in-flight hunk or file RPC at a time. Extra clicks queue. Desktop locks **`editable`** until the RPC finishes.

**Where:** fields near **`bulk_hold`**; add **`run_decision_deferred`**; replace **`send_part`**; replace **`decide_file`** RPC path.

**Depends on:** none.

**Standards (2026-12-18 review):** Do not nest **`try`/`catch`** inside **`try`/`finally`**. Wrap only the **`rpc.call`** that throws (**`try-catch-scope`**). On every exit after the hold is taken: **`run_decision_deferred()`** drops **`decision_hold`**, restores desktop **`editable`**, then flushes deferred refresh/staging and drains one queued click. Same idea as today's repeated **`part_sending = false`**, one call site. 🚫 **`return`** in **`finally`**.

#### Add — immediately after `public bool bulk_hold { get; private set; default = false; }`

```vala
		/**
		 * True while a hunk or file decision RPC is in flight.
		 *
		 * The editor is locked on desktop. Extra decisions and queue
		 * paints wait until this is false.
		 */
		public bool decision_hold { get; private set; default = false; }
		/**
		 * Set by {@link OLLMcoder.SourceView} when refresh or invalidate
		 * runs during {@link decision_hold}.
		 */
		public bool decision_refresh_pending { get; set; default = false; }
		/**
		 * Open file that received {@link OLLMfiles.ProjectManager.file_staged}
		 * during {@link decision_hold}; replayed when the hold ends.
		 */
		public OLLMfiles.File? decision_staged_file { get; set; }
		private Gee.ArrayList<int> pending_part_actions = new Gee.ArrayList<int>();
		private int64 pending_file_history_id = 0;
		private int pending_file_action = 0;
```

#### Remove

```vala
		private bool part_sending = false;
```

#### Add — `run_decision_deferred`, immediately before `send_part`

End of an in-flight decision RPC: clear the hold, then deferred refresh/staging and at most one queued Accept/Reject.

```vala
		private void run_decision_deferred()
		{
			this.decision_hold = false;
#if !ANDROID
			if (this.source_view.current_file != null
				&& this.source_view.current_file.delete_id == 0) {
				this.source_view.editable = true;
			}
#endif
			if (this.decision_refresh_pending) {
				this.decision_refresh_pending = false;
				this.source_view.manager.review_files.refresh.begin();
			}
			if (this.decision_staged_file != null) {
				var staged = this.decision_staged_file;
				this.decision_staged_file = null;
				this.source_view.apply_staged_edits.begin(staged);
			}
			if (this.pending_part_actions.size > 0) {
				var deferred_action = this.pending_part_actions.get(0);
				this.pending_part_actions.remove_at(0);
				this.send_part.begin(deferred_action);
				return;
			}
			if (this.pending_file_history_id == 0) {
				return;
			}
			var deferred_id = this.pending_file_history_id;
			var deferred_file_action = this.pending_file_action;
			this.pending_file_history_id = 0;
			this.decide_file.begin(deferred_id, deferred_file_action);
		}
```

#### Remove — entire existing `send_part` method (from `private async void send_part` through its closing `}` before the `paint_span` docblock)

#### Replace with — `send_part` with queue, hold, single RPC `try`/`catch`, `run_decision_deferred()` on each exit

```vala
		private async void send_part(int action)
		{
			if (this.active < 0 || this.active >= this.parts.size) {
				return;
			}
			if (action != 0 && this.parts.get(this.active).accepted != 0) {
				return;
			}
			if (action == 0 && this.parts.get(this.active).accepted == 0) {
				return;
			}
			if (this.decision_hold) {
				this.pending_part_actions.add(action);
				return;
			}
			var part_index = this.active;
			var before = this.parts.get(part_index);
			var file = this.source_view.current_file;
			if (file != null && file.pending_update) {
				before.accepted = action;
				switch (action) {
					case 1:
						this.hunks.get(part_index).decision = HunkDecision.ACCEPTED;
						break;
					case -1:
						this.hunks.get(part_index).decision = HunkDecision.REJECTED;
						break;
					default:
						this.hunks.get(part_index).decision = HunkDecision.PENDING;
						break;
				}
				if (action != 0) {
					this.next();
				}
				this.map_area.queue_draw();
				return;
			}
			this.decision_hold = true;
#if !ANDROID
			this.source_view.editable = false;
#endif
			OLLMrpc.Response response;
			try {
				response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
					method = "FileDiffPart.apply",
					args = OLLMrpc.args("xi", before.id, action)
				});
			} catch (GLib.Error e) {
				GLib.warning("Failed to apply diff item: %s", e.message);
				this.run_decision_deferred();
				return;
			}
			if (response.error != null
				|| part_index >= this.parts.size || part_index >= this.hunks.size) {
				if (response.error != null) {
					GLib.warning(
						"Failed to apply diff item: %s", response.error.message);
				}
				this.run_decision_deferred();
				return;
			}
			this.parts.set(part_index,
				(OLLMfiles.FileDiffPart) response.retval.get_object());
			switch (action) {
				case 1:
					this.hunks.get(part_index).decision = HunkDecision.ACCEPTED;
					break;

				case -1:
					this.hunks.get(part_index).decision = HunkDecision.REJECTED;
					break;

				default:
					this.hunks.get(part_index).decision = HunkDecision.PENDING;
					break;
			}
			if (action == 0) {
				this.accept_btn.visible = true;
				this.reject_btn.visible = true;
				this.unapprove_btn.visible = false;
				this.map_area.queue_draw();
			}
			if (action != 0) {
				this.next();
			}
			var delete_id = int64.parse(response.msg);
			if (file != null && file == this.source_view.current_file) {
				if (delete_id > 0) {
					file.delete_id = delete_id;
					yield this.source_view.manager.review_files.refresh();
					this.run_decision_deferred();
					return;
				}
				this.paint_span(file, before, part_index, action);
				if (file.delete_id > 0 && action == 0) {
					file.delete_id = 0;
					yield this.source_view.manager.review_files.refresh();
					this.run_decision_deferred();
					return;
				}
			}
			var chunk_open = false;
			foreach (var part in this.parts) {
				if (part.accepted == 0) {
					chunk_open = true;
					break;
				}
			}
			if (!chunk_open) {
				yield this.source_view.manager.review_files.refresh();
			}
			this.run_decision_deferred();
		}
```

#### Remove — entire existing `decide_file` method

#### Replace with — `decide_file` with queue, hold, single RPC `try`/`catch`, open-file guards

```vala
		private async void decide_file(int64 history_id, int action)
		{
			if (this.decision_hold) {
				this.pending_file_history_id = history_id;
				this.pending_file_action = action;
				return;
			}
			var file = this.source_view.current_file;
			if (file != null && file.pending_update) {
				for (var i = 0; i < this.parts.size; i++) {
					if (action != 0 && this.parts.get(i).accepted != 0) {
						continue;
					}
					this.parts.get(i).accepted = action;
					if (i >= this.hunks.size) {
						continue;
					}
					this.hunks.get(i).decision = (action == 1 ? HunkDecision.ACCEPTED
						: (action == -1 ? HunkDecision.REJECTED : HunkDecision.PENDING));
				}
				this.map_area.queue_draw();
				return;
			}
			this.decision_hold = true;
#if !ANDROID
			this.source_view.editable = false;
#endif
			OLLMrpc.Response response;
			try {
				response = yield this.source_view.manager.rpc.call(new OLLMrpc.Request() {
					method = "FileHistory.decide",
					args = OLLMrpc.args("xi", history_id, action)
				});
			} catch (GLib.Error e) {
				GLib.warning("Failed to decide file: %s", e.message);
				this.run_decision_deferred();
				return;
			}
			if (response.error != null
				|| file == null || this.queue.size < 1
				|| this.file_index >= this.queue.size
				|| this.queue.get(this.file_index).approve_id != history_id) {
				if (response.error != null) {
					GLib.warning("Failed to decide file: %s", response.error.message);
				}
				this.run_decision_deferred();
				return;
			}
			var delete_id = int64.parse(response.msg);
			if (delete_id > 0 || file != this.source_view.current_file) {
				if (delete_id > 0 && file == this.source_view.current_file) {
					this.update_diff(
						(Gee.ArrayList<OLLMfiles.FileDiffPart>) response.retval.get_object(),
						this.file_index);
					file.delete_id = delete_id;
				}
				yield this.source_view.manager.review_files.refresh();
				this.run_decision_deferred();
				return;
			}
			var ordered = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
			ordered.add_all(this.parts);
			ordered.sort((a, b) => {
				return b.new_line_start - a.new_line_start;
			});
			foreach (var before in ordered) {
				var write = (action == 0 ? (before.accepted == -1)
					: (action == -1 ? (before.accepted == 0) : false));
				if (!write) {
					continue;
				}
				var add_count = (before.new_line_end < before.new_line_start
					? 0 : (before.new_line_end - before.new_line_start + 1));
				var remove_count = (before.old_line_end < before.old_line_start
					? 0 : (before.old_line_end - before.old_line_start + 1));
				var span = (before.accepted == -1 ? remove_count : add_count);
				var want = (action == -1 ? before.hunk_remove : before.hunk_add);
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
			yield this.source_view.show_pending_diff(file);
			yield this.source_view.manager.review_files.refresh();
			this.run_decision_deferred();
		}
```

### Phase 2 — Late reply guards and defer agent paints (`liboccoder/Diff/ReviewBar.vala`, `liboccoder/SourceView.vala`)

**Why:** A reply for a file the user already left must not edit that buffer. Agent staging and queue refresh during a hold must run after the RPC completes.

**Depends on:** Phase 1.

#### Add — at the start of `paint_span`, immediately after the `file == null` return

```vala
			if (file != this.source_view.current_file) {
				return;
			}
```

### 1. `liboccoder/SourceView.vala` — `apply_staged_edits`

**Why:** The `file_staged` handler body is replayed when **`decision_hold`** blocked it.

**Where:** new **`private async void apply_staged_edits(OLLMfiles.File file)`** on **`SourceView`**, before **`show_pending_diff`**.

**Depends on:** Phase 1 fields on **`ReviewBar`**.

#### Add — `apply_staged_edits`, before `public async void show_pending_diff` (public so `ReviewBar` can call it from `finally`)

```vala
			public async void apply_staged_edits(OLLMfiles.File file)
			{
				if (this.current_file != file) {
					return;
				}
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
					var part = new OLLMfiles.FileDiffPart() {
						old_line_start = at,
						old_line_end = (old_n < 1 ? (at - 1) : (at + old_n - 1)),
						new_line_start = at,
						new_line_end = (new_n < 1 ? (at - 1) : (at + new_n - 1)),
						hunk_remove = hunk.removed,
						hunk_add = (add_text.has_suffix("\n")
							? add_text.substring(0, add_text.length - 1) : add_text)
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
				this.change_view.parts.clear();
				this.change_view.empty = true;
				var proposal = this.change_view.proposal(file, parts);
				this.change_view.apply(proposal);
				this.review_bar.update_diff(parts, this.review_bar.file_index);
			}
```

#### Remove — existing `file_staged` connect handler (from `this.manager.file_staged.connect` through its closing `});` before `save_button`)

#### Replace with — `file_staged` (defer when hold; else call `apply_staged_edits`)

```vala
				this.manager.file_staged.connect((file) => {
					if (this.current_file != file) {
						return;
					}
					if (this.review_bar.decision_hold) {
						this.review_bar.decision_staged_file = file;
						return;
					}
					this.apply_staged_edits.begin(file);
				});
```

#### Add — in `notification` invalidate handler, immediately after the existing `bulk_hold` check

```vala
					if (this.review_bar.decision_hold) {
						this.review_bar.decision_refresh_pending = true;
						return;
					}
```

#### Add — in `review_files.refreshed` handler, immediately after the existing `bulk_hold` check

```vala
					if (this.review_bar.decision_hold) {
						this.review_bar.decision_refresh_pending = true;
						return;
					}
```

### Proposal standards review (2026-12-18)

- **Fixed — nested `try`/`catch` inside `try`/`finally`:** Blanketed all post-RPC work and duplicated inner RPC catch (**`try-catch-scope`**). Replaced with one **`try`/`catch`** around **`rpc.call`** only and **`run_decision_deferred()`** on each exit.
- **Fixed — duplicated drain blocks:** Two copy-pasted **`finally`** bodies → **`run_decision_deferred()`** (plan-named; always clears hold then runs deferred work).
- **Fixed — `return` inside `finally`:** Removed; deferred work runs from **`run_decision_deferred()`** without **`finally`**.
- **Kept — `action` is `int` (1 / -1 / 0):** Mock **`pending_update`** in **`decide_file`** stays the in-tree ternary → **`HunkDecision`**; no **`switch`** (**`switch-case`** is for enums / discrete typed values, not this wire encoding).
- **Still OK — `OLLMrpc.Response response` before `try`:** Declared then assigned in the minimal **`try`**; not **`var response`** because assignment is only inside **`try`** (same pattern as **`try-catch-scope`** good example).
- **Accepted — duplicate `file_staged` body in `apply_staged_edits`:** Plan-named replay entry point; avoids fake **`file_staged`** emit from **`ReviewBar`**.
- **Accepted — `public apply_staged_edits`:** **`ReviewBar`** and **`SourceView`** are different compilation units; **`private`** would not compile.
- **Parenthesize ternary branch values** when a branch is an expression with **`+`** / **`-`** or a comparison — e.g. **`? 0 : (before.new_line_end - before.new_line_start + 1)`**, not naked arithmetic after **`:`**. Applies to proposal fences; in-tree **`decide_file`** can match on apply.
- **Note — every RPC exit after the hold must call `run_decision_deferred()`:** Easy to miss one on apply; verify with device test after land.

### LLM

- ℹ️ Spec: [`docs/specifications/file-04-finishing-and-leaving-review.md`](../specifications/file-04-finishing-and-leaving-review.md) section **4.4**.
- ℹ️ Split from [finishing and leaving review](done/2026-12-15-FIXED-finishing-leaving-review.md) on 2026-12-18 after **4.1**–**4.3** were applied and the user asked to close that report.
- ℹ️ `show_pending_diff()` already bails when `current_file` changed. Phase 2 adds `paint_span` and `decide_file` buffer guards plus deferred `refresh` / `file_staged`.
- ℹ️ `undo_file` and `bulk` are unchanged; bulk already uses **`bulk_hold`**. Extend later if undo during hunk RPC becomes a repro.
- ℹ️ Connection-lost retry (**4.3**) lives in the closed parent report; this report does not repeat it.
- ℹ️ Proposals follow **`bulk_hold`** patterns. **`apply_staged_edits`** is named so hold release can replay staging without emitting **`file_staged`** again.
- ℹ️ Deferred clicks use **`pending_part_actions`** + **`pending_file_*`**, not a new struct. **`FileWithHistory`** / **`HunkDecision`** stay what they are today. **`libollmchat.MessageQueue`** is chat-only.
- ✔️ Applied 2026-12-18 in [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) and [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala).
- ✔️ 2026-12-18 — Hold path uses **`this.source_view.source_view.editable`** (**`GtkSource.View`**), not **`OLLMcoder.SourceView`**; **`ninja -C build`** green after fix.
- ✅ User confirmed done 2026-12-18; archived under **`docs/bugs/done/`**.
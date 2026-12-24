# Rejected gray band cannot be selected for Unapprove

**Status:** ⏳

### User decisions required

- 💩 Approve **Proposed fix** so a gray rejected band on the still-open file can be selected and Unapprove shown.

### User reported

- 🔷 After rejecting, a grey area appears on the bar.
- 🔷 Clicking that grey area cannot revert or undo.
- 🔷 That undo path was the design, and the current bar is not following it.

### Success scenario

- After rejecting the last hunk, the file stays open and the map keeps the gray band.
- Clicking that gray band selects it and shows **Unapprove**.
- **Unapprove** restores the proposed text and returns the hunk to pending.
- The same click works when the rejected file has left the pending queue.

### Current behavior

- What you said
  - After rejecting, a grey area is on the bar. Clicking it cannot revert or undo. That was the design.
- Observable outcome
  - On the 22:19 run, reject restored the 40-line file.
  - The review bar stayed visible with one hunk after the file left the queue.
  - About fourteen seconds later the bar hid.
  - On the 22:26 run, reject again left `files=0 parts=1 hunks=1`.
  - About thirteen seconds later the bar hid.
  - Disk after that later hide is 25 lines.

### Codebase observed behavior

- [`docs/specifications/file-03-approval-and-rejection.md`](../specifications/file-03-approval-and-rejection.md)
  - **3.1** decided rejected hunks are gray on the map.
  - **3.6** select the gray band and use **Unapprove**.
- [`docs/specifications/file-04-finishing-and-leaving-review.md`](../specifications/file-04-finishing-and-leaving-review.md)
  - **4.1** an all-rejected file stays open with decided markers until the user leaves.
- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala)
  - `update_diff` always hides **Unapprove**.
  - After the last reject, `active` becomes `0` because no pending hunk remains.
  - `on_map_clicked` returns immediately when the clicked band is already `active`, except for a deleted rejected file.
  - The same method treats an empty queue as the wrong file and returns without showing **Unapprove**.
  - That empty-queue exception currently covers only `delete_id > 0`.

```1573:1584:liboccoder/Diff/ReviewBar.vala
			var rejected_file = this.source_view.current_file != null &&
				this.source_view.current_file.delete_id > 0 && this.queue.size == 0;
			if (this.active == i && !rejected_file) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!rejected_file && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
```

- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `file_index_changed` returns when `index` is outside the queue, so the click does not open another file and does not show **Unapprove**.

### Debugging

#### Current debug output

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-23 22:19, after `/usr/bin/ollmchat` install.

```
22:19:21.136: id=9 method=File.read
22:19:21.139: review bar visible=true files=1 parts=1 hunks=1
22:19:24.747: id=10 method=FileDiffPart.apply
22:19:24.914: review bar visible=true files=0 parts=1 hunks=1
22:19:38.810: id=13 method=File.read
22:19:38.813: review bar visible=false files=0 parts=0 hunks=0
```

- **Daemon** — `~/.cache/ollmchat/ollmfilesd.debug.log`, same run.

```
22:19:21.039: rebuild path=/home/alan/gitlive/gtktest1/testing_file.txt backup_chars=2464 project_chars=2969 patches=1 parts=1 add_len=504 new_start=41 new_end=49 sum=649afebd077d5e5d29a6f54c104438ddf6dbefc79894b9acaaeee78b68b5989b
22:19:24.748: recv id=10 method=FileDiffPart.apply
22:19:38.811: recv id=13 method=File.read
```

- **DB** — `file_history` 43329 `reviewed=1`. `file_diff_part` 177 `accepted=-1`. Disk is 2464 bytes.

- **Client** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-23 22:26, restarted Phase 2 client.

```
22:26:54.816: id=10 method=FileDiffPart.apply
22:26:55.029: review bar visible=true files=0 parts=1 hunks=1
22:27:07.873: id=13 method=File.read
22:27:07.876: review bar visible=false files=0 parts=0 hunks=0
```

- **DB after 22:26** — `file_history` 43330 `reviewed=1`. `file_diff_part` 179 `accepted=-1`. Disk is 1518 bytes.

#### Debug code added (remove when complete)

- None for this report.

### Proposed fix

- Root cause
  - After the last reject, the gray band stays on the map and `active` is already that band.
  - A click on that band hits the `active == i` return, so **Unapprove** stays hidden.
  - A click that gets past that check then fails the queue-membership test, because the file has left the queue.
  - The deleted-file exception from the earlier Unapprove fix does not cover a rejected edit of an existing file.
- Why this change
  - Spec **3.6** and **4.1** keep the gray band selectable while the file stays open.
  - The deleted-file path already selects a retained band after the queue entry is gone.
- Where
  - [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `on_map_clicked`.

#### Remove

```vala
			var rejected_file = this.source_view.current_file != null &&
				this.source_view.current_file.delete_id > 0 && this.queue.size == 0;
			if (this.active == i && !rejected_file) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!rejected_file && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
```

#### Replace with

```vala
			var retained_review = this.source_view.current_file != null && this.hunks.size > 0 &&
				(this.queue.size == 0 || this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path);
			if (this.active == i && this.hunks.get(i).decision == HunkDecision.PENDING) {
				return;
			}
			this.active = i;
			if (this.source_view.current_file == null ||
				(!retained_review && (this.file_index >= this.queue.size ||
					this.source_view.current_file.path != this.queue.get(this.file_index).path))) {
				this.file_index_changed(this.file_index);
				this.map_area.queue_draw();
				return;
			}
```

### LLM

- ℹ️ Spec **3.6** is the undo path the user named. Spec **4.1** keeps the gray markers after the last reject.
- ℹ️ The deleted-file exception is from [Unapprove rejected new file](done/2026-10-03-FIXED-unapprove-rejected-new-file.md).
- ℹ️ 22:19 restore rebuild was correct: `project_chars=2969` `new_start=41` `new_end=49`.
- ✔️ 22:19:24 reject left `files=0 parts=1 hunks=1`. The gray band was still on the bar.
- ✔️ No second `FileDiffPart.apply` appears after that reject, so Unapprove never reached the daemon.
- 💩 22:19:38 `File.read` and `parts=0` may be a later reopen or `show_pending_diff` after the file left `review_files`. The click failure does not need that line.
- ✔️ 22:26:55 repeated the retained gray bar: `files=0 parts=1 hunks=1`.
- ✔️ 22:27:07 `File.read` then `parts=0` hid that bar again.
- ℹ️ The 25-line disk after 22:27:07 is recorded in [`docs/bugs/2026-12-22-ISSUE-review-source-view-missing-green.md`](2026-12-22-ISSUE-review-source-view-missing-green.md).
- 🚫 Do not hide the finished gray band to match the failed click.
- ⏳ Proposed fix waits on approval.

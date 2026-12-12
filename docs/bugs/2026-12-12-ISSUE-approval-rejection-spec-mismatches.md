# File approval and rejection does not match spec 3

**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 Close the write-summary bug. That finishes spec 2. The code matches that spec.
- 🔷 Open a spec 3 bug for the approval and rejection deviations.

### Success scenario

- Opening a pending file still loads that history row's hunks (**3.1**).
- A band click still lands on the hunk, including removed preview lines (**3.1**).
- Accept and Reject of one hunk still call `FileDiffPart.apply` (**3.2**, **3.5**).
- Accept and Reject while a chat response is still staging that file stay local until the save (**3.2**).
- Refreshing the same review keeps the active hunk and the scroll position (**3.1**).
- Accepting or rejecting one hunk updates that span and does not reread the whole file (**3.2**, **3.5**).
- Accept File leaves already rejected hunks rejected (**3.3**).
- Reject File leaves already accepted hunks accepted, and does not touch an older stacked round (**3.4**).
- Undo of a full-file accept or reject rolls the open file back to the latest review checkpoint (**3.8**, **3.9**).
- Accept All and Reject All need a long press, close the change bar, and toast any path that failed (**3.10**).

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

- **3.1** load. [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `show_pending_diff()` calls `FileHistory.parts` with the queue entry's `approve_id`.
- **3.1** band click. [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `on_map_clicked()` calls `navigate_to_line(buffer_line(i))`. `buffer_line()` adds the line count of earlier pending removals.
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
- **3.3** and **3.4** file decision. The bulk menu calls `decide_file(approve_id, 1)` or `decide_file(approve_id, -1)`. [`ollmfilesd/FileDiffPart.vala`](../../ollmfilesd/FileDiffPart.vala) `commit()` rewrites a part when the action is reject and the part is not already rejected, or when the action is not reject and the part is already rejected. It then stores `accepted` as that action.

```vala
			if ((action == -1 && this.accepted != -1) || (action != -1 && this.accepted == -1)) {
```

- **3.4** stacked rounds stay on [stacked hunk approval](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). `FileHistory.decide` commits the live parts of one history id.
- **3.6** a different file at the rejected path. `commit()` throws when the indexed file id is not the history row's file id. The display bug is [unapprove a rejected new file](2026-10-03-ISSUE-unapprove-rejected-new-file.md).
- **3.7** unapprove of an accepted hunk. `commit()` does not enter that rewrite when the action is 0 and the part is already accepted. It sets `accepted` back to 0 and does not change the file text.
- **3.8** and **3.9** no checkpoints. The Reset item calls `decide_file(approve_id, 0)`. Nothing records a review state when the file is opened, or when the agent later edits it.
- **3.10** bulk. `accept-all-files` and `reject-all-files` run on `clicked` of the menu button. The handler starts `decide_file` for every queue row. It does not wait, toast a failure, or stop queue updates until the set finishes.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- No code until one section above is chosen.
- **3.1** refresh keeps the active hunk and the scroll position.
- **3.2** and **3.5** change the span in the open buffer and do not call `file.read()` to drop highlights.
- **3.3** Accept File only accepts hunks that are still open.
- **3.4** Reject File only rejects hunks that are still open, and only the visible round.
- **3.8** and **3.9** keep two checkpoints and roll back to the later one.
- **3.10** Accept All and Reject All are a long press, then the change bar closes. A failed path is toasted and left in the queue.

### LLM

- ℹ️ Spec 3: [`docs/specifications/file-03-approval-and-rejection.md`](../specifications/file-03-approval-and-rejection.md).
- ℹ️ Spec 2 reply is user-confirmed in [who sends the write summary](done/2026-12-12-FIXED-write-summary-reply.md).
- ℹ️ Spec 2 queue follow (**2.4**) is still open in [agent editing does not match spec 2](2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md). It is not part of this report.
- ℹ️ **3.1** added and deleted files, and a deletion with nothing to restore, stay on the closed bugs named from [the spec index](../specifications/file-approval-review-flow.md). Not re-opened here.
- 🚫 Do not propose a full-buffer `file.read()` as the way to clear highlights. The stacked-approval report already rejects that.

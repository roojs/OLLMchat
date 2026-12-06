# File approval and review flow

**Status: Draft for review.** This is a behavior spec, not an implementation plan.

- 🔷 **User requirement** — stated in this discussion or recorded in an earlier report.
- ℹ️ **Reference** — existing behavior or wire details, not a new requirement.
- 💩 **Unconfirmed** — a suggestion, assumption, or question from the draft. It is not a requirement. An example marked 💩 is illustrative, not an acceptance test.

This covers project-file changes from the first reviewable change through the user's decision, the result on disk, and what the editor shows afterward. Chat previews and permission prompts are separate: seeing a diff in chat is not the same as having a file in the review queue, and accepting a change is not a Git commit.

## 1. Application startup and project load

**1.1 Choose the project to load**

- ℹ️ **At application startup:** Restore the saved project and file for this window. With no saved project, there is no project to fetch approvals for.
- ℹ️ **When the user selects a project:** Load that project's own queue.
- 🔷 **When switching projects:** Close the previous project's open file. Its review state follows **4.2**, just like when leaving any file.

**1.2 Activate the project and request a scan**

- 🔷 Tell `ollmfilesd` which project the window is opening. A normal startup restore requests a filesystem rescan even when the daemon already has that project active.
- ℹ️ The scan is queued separately from the approval request.

```text
Start application → restore saved project /work/demo
Client → ProjectManager.rpc_activate_project("/work/demo", skip_fs_scan=false)
Daemon → activates /work/demo and queues a filesystem scan
Client → loads /work/demo's pending approvals (1.3)
```

**1.3 Load the project's review queue**

**1.3.1 Ask the file server what needs review**

- ℹ️ **Client request**
  - Ask for the active project's pending approvals.
  - Send marker `0` on the first load. On refresh, send the last marker returned by the server.
- 🔷 **Server check:** Review the active project's pending file history before replying (**1.3.2**).
- ℹ️ **Server reply:** Return queue updates and the next marker. The marker selects which updates to send, not which files are pending.
- ℹ️ **Client display**
  - Keep one entry per file path, even if the file has several history rows.
- 💩 **Queue loading and errors:** What should the editor show while the request is in flight or if the request fails?

```text
Client → Folder.fetch_pending_approvals(project_path, since_id)
Daemon reconciles the active project's pending history
Daemon → queue deltas and next marker
         reviewed = 0: add or update the path's review entry
         reviewed ≠ 0: remove the path from the pending queue
```

**1.3.2 Reconcile deletions in the pending history**

- 🔷 **When:** When the client asks what needs review, the file server reconciles the pending history before replying. This applies at startup and on refresh.
- 🔷 **Scope:** Use the active project's pending history.
- 🔷 **If a pending file is missing or its state cannot be determined**
  - Treat it as deleted when deciding what goes in the review queue.
  - Look up the deletion and backups (**1.3.3**).
  - Update or remove the existing queue entry before replying (**1.3.4**). Do not return it as a pending modification.

```text
Pending history: note.txt has a modification
Queue request:   note.txt is missing, or the server cannot determine its state
Classification: treat note.txt as deleted for review
Reply:           keep a deletion review if there is a backup to restore;
                 drop the entry if history shows there is nothing to restore.
```

**1.3.3 Find what Reject could actually restore**

1. 🔷 **Check the deletion's own backup first.**
   - Use it if it contains readable, non-empty content.
   - Treat a backup that cannot be read as unavailable. Do not use it as an empty version for a diff or restore.
2. 🔷 **Otherwise, walk back through pending history for the same file.**
   - Start with the newest earlier row. Skip rows with no backup or with a missing, empty, or unreadable backup.
   - Use the first readable backup with content.
   - ℹ️ The history lookup uses the file's ID. A different file that used to have this path has a different ID.
3. 🔷 **Stop at the first reviewed row.**
   - Do not offer already-reviewed content as a pending change.

```text
note.txt is absent; history for this file, newest first:
  #43  deleted   pending   no backup
  #42  modified  pending   backup cannot be read
  #41  modified  pending   backup contains “first draft”
Result: one review entry; show and restore #41
If #41 is also unreadable: no diff, no restore, no review entry
```

**1.3.4 Keep the deletion review only when there is something to review**

- 🔷 **Backup found**
  - Keep one review entry for the missing file. Do not add a separate approval for a deletion row with no backup.
  - Show the backup as removed text. Accept leaves the file absent. Reject restores the exact bytes shown.
- 🔷 **No backup to restore**
  - Keep the deletion in history, but remove it from the queue. This is not a user Accept.
  - A history row without readable content is not a version the user can view, diff, or restore.
  - This includes a pending addition that vanished before any content was backed up.
  - If this was the last open file at startup, do not open a blank editor for it.

```text
What the daemon knows                              Queue result
Deleted; its own backup has content                Keep one deletion review
Deleted; earlier pending backup has content        Keep one review for that snapshot
Deleted; earlier history contains no saved bytes   No review
Deleted; all eligible backups are unreadable       No review
Deleted; only usable backup is already reviewed    No review
Added, then vanished without a saved snapshot      No review
```

**1.3.5 A file operation finds that the queue is out of date**

- 🔷 **Server**
  1. Reply to the file operation first. For example, report that the requested file has been deleted.
  2. If the operation revealed a change that affects the queue, send a separate notification after the reply. The notification tells the client which project's queue is out of date.
- 🔷 **Client**
  - Request a refresh by RPC when it needs the current queue, including after this notification.
  - Use the refreshed queue to show a deletion review or remove the entry. Do not keep showing the old modification review.
- ℹ️ **Refresh RPC:** `Folder.fetch_pending_approvals(project_path, since_id)` (**1.3.1**). The server applies the same backup rules (**1.3.3–1.3.4**).

```text
Client → file operation for note.txt
Server → file operation reply: note.txt is deleted
Server → notification: this project's review queue is out of date
Client → Folder.fetch_pending_approvals(project_path, since_id)
Server → queue update: keep a deletion review if there is a backup;
                       remove the entry if there is nothing to restore.
```

**1.4 Choose what to show when the project opens**

- 🔷 **Try these in order**
  1. **Reopen the last open file for this project.**
     - Do not switch to a different file just because it needs review.
     - A deleted file with no reviewable backup cannot be reopened (**1.3.4**).
  2. **If there is no last open file, or it cannot be reopened, open the file with the oldest reviewable change.**
  3. **If there is no reviewable file to open, show the project’s file navigation automatically.**
     - If no folder is selected, select the project’s top-level folder and show its contents.
     - Do not require a click on the File button or on the top-level folder to see that list.
- 🔷 **The queue is empty**
  - Hide the diff bar. Do not show a “no changes need reviewing” button.
- 🔷 **The open file has no changes to review, but another file does**
  - Keep the current file open and show the review bar so the user can reach the list of files that need review.
  - Keep the bar at the bottom left, where the list appears. Do not stretch it across the full width of the editor.

```text
Last open: README.md; no pending reviews        → README.md, no diff bar
Last open: README.md; a.vala pending            → README.md, review bar at bottom left
Last open: a.vala; a.vala pending               → a.vala opens in review (3.1)
No last open file; b.vala's review is oldest    → b.vala opens in review (3.1)
Last open file unavailable; b.vala is oldest   → b.vala opens in review (3.1)
No file to reopen or review; no folder chosen  → show the top-level folder's contents
```

## 2. Agent editing flow

**2.1 The agent starts an edit**

- ℹ️ The `<<write>>` chat preview is separate from the file write and review queue.

**2.2 The Write tool streams a new file to disk and to the editor**

- 🔷 **Write tool**
  - Take the new file's text from the incoming `<<write>>` body.
  - Send that text to the file server to save it. Use the same stream to fill the file's buffer on the client.
  - After the first successful write, signal `SourceView` locally to open the new file with that buffer.
- 🔷 **SourceView**
  - Listen for the local signal and open the file from its stream-backed buffer. Do not fetch the text back from the server with `File.read`.
  - Show later chunks in that same buffer. Do not reopen the file or wait for a server notification to display the next chunk.
- 🔷 **File server**
  - Save the text and return the write result. The server does not feed the streamed text back to the editor.
- ℹ️ **Existing connection points**
  - `EditMode.Stream` writes the buffer text through `File.rpc_write`. After the first write and file registration, it emits `ProjectManager.file_writing(file)`.
  - `SourceView` listens to `file_writing`. Its open path can display the already-loaded buffer without reading the file from the server.
  - The closing marker does not write already saved text again.
- ✔️ The [streaming regression tests](bugs/done/2026-12-05-FIXED-write-stream-waits-until-close.md) verify that fresh and previously deleted paths write and open before the closer, show later text in the same buffer, and do not write again on close.

```text
First chunk: "one\n"
  Write tool → client buffer: "one\n"
  Write tool → file server: save "one\n"
  File server → Write tool: write succeeded
  Local file_writing signal → SourceView opens the buffer showing "one\n"

Next chunk: "two\n"
  Write tool → same client buffer: "one\ntwo\n"
  Write tool → file server: save "one\ntwo\n"
  SourceView shows both lines from the local buffer. No read-back of either chunk.
```

**2.3 Existing files and edits outside the stream**

- 🔷 **Match `SEARCH` without regard to indentation.** An exact-indentation match has no priority over any other match in the same file.
- 🔷 **If more than one place matches:** Do not change the file. Tell the model to include surrounding lines that make `SEARCH` unique.
- 🔷 **Stage edits in client buffers.** Save the changed set when the model finishes its response, before asking it for another response.
- 🔷 **Load project-file text through the file daemon.** The client may reuse an already-loaded buffer but must not fall back to reading the path on its own filesystem.
- ℹ️ **Current buffer access:** The write handler can use the project file's client-side buffer without opening a tab. For an open file, it can get the same buffer used by the editor. In review mode that buffer can include red lines that are not part of the file.
- ℹ️ **Current save timing:** Existing-file blocks are saved one at a time as they close. The file server receives the resulting text, not the `SEARCH`/`REPLACE` hunks.
- 💩 **Proposed staging:** Use one working copy of the actual file text per path. Apply hunks in the order emitted, then save the final text for each successful file once. Do not match or save the red review-only lines.
- 💩 **Unsaved editor text:** Do not silently include it in a model save or overwrite it. If the editor has unsaved changes or the source changes while staged, report a conflict for that file.
- ℹ️ **Write outside the stream:** For example, when a command writes a file, the daemon detects the disk change independently of the chat preview.
- ℹ️ **Tracking:** [SEARCH/REPLACE matching is fixed](bugs/done/2026-12-05-FIXED-write-search-replace-matching.md); [saving at the response boundary is open](bugs/2026-12-06-FEATURE-write-save-at-response-boundary.md). New-file streaming remains as described in **2.2**.

**2.4 The daemon records the change and the client refreshes the review queue**

- ℹ️ The daemon records the change and owns its review history.
- 🔷 **During a live write:** A server notification can refresh the review queue. It must not replace the live buffer with a copy of the streamed text read back from disk.
- 🔷 **Follow a new change notification**
  - Refresh the active project's queue on `event.project.invalidate_cache`.
  - Outside the live-write flow, follow a newly pending path. If the file is already open, refresh it in place.
  - An ordinary refresh must not choose another file.
- 🔷 **Several saves before review:** Finishing the visible hunks must not expose a second round of older changes for the same file.

```text
Open file = README.md
Ordinary refresh discovers a.vala       → stay on README.md
Active-project notification adds b.vala → follow b.vala
Next notification updates b.vala        → refresh b.vala in the same editor
```

## 3. User approval and rejection flows

### 3.1 Open a file for review

**Load the change for the selected file**

- ℹ️ Opening a pending path shows that path's diff. The client requests it with the queue entry's `approve_id`. A part ID identifies one chunk (hunk).

```text
Queue: a.vala → approve_id 43
Client → FileHistory.parts(43)
Daemon → [hunk 301, hunk 302, hunk 303]
Editor → a.vala, those three hunks, one row in the review queue
```

**Paint the diff and navigate between hunks**

- 🔷 **Pending:** Removals are red and additions are green.
- 🔷 **Decided:** The map shows accepted hunks in blue and rejected hunks in gray during review. Decided lines display as ordinary source text.
- 🔷 **Selecting a band:** Scroll to that hunk's first line, including any removed lines shown in the preview.
- 💩 **Refreshing the same review:** Preserve the active hunk and scroll position if the hunk still exists.

```diff
 one
-before
+after
 three
```

```text
Select the changed band's square → editor goes to “before”, the first line of the hunk
```

**Handle files that were added or deleted**

- 🔷 **Added:** Compare with an absent file. Accept keeps the new file. Reject removes it without creating a new pending deletion.
  - ℹ️ An empty newly added file has no text hunks and can use a file-level decision.
- 🔷 **Deleted with a backup:** Show the removed content in red with the deleted-file message. Accept leaves the path absent. Reject restores the displayed snapshot and updates the existing file entry.
  - ℹ️ Editing is disabled in this view.
- 🔷 **Deleted without restorable content:** There is no review to open. Use **1.3.3–1.3.4**.

```text
Pending change              Accept                 Reject
added note.txt              keep note.txt          remove note.txt, even if empty
deleted note.txt + backup   keep path absent       restore note.txt from backup
deleted note.txt, no backup no decision offered   no decision offered
```

### 3.2 User accepts a chunk

**Record the decision and advance within the file**

- 🔷 Keep the proposed text already on disk. Record the decision and remove that chunk's pending highlights.
- 🔷 Update the changed span and map without rereading and replacing the entire buffer just to remove highlights.
- ℹ️ Accept selects the next pending hunk if one remains. For the last hunk, see **4.1**.

```text
Disk before:  one / after / three
Client → FileDiffPart.apply(301, 1)
Disk after:   one / after / three
Editor:       “after” shown as ordinary text
Map:          301 blue; next pending hunk selected, if any
```

### 3.3 User accepts a file

**Accept the file's review, regardless of the selected chunk**

- ℹ️ Accept File targets the file's review, not the selected hunk. A valid review may have no text hunks.
- 🔷 For an entirely undecided file, keep the proposed content and finish the review. Accepting an addition keeps the file. Accepting a deletion leaves it absent.
- 💩 **Open decision:** If some chunks were already rejected, does Accept File preserve those rejections or override them?

```text
a.vala has three undecided hunks; hunk 302 is selected
Client → FileHistory.decide(43, 1)
Disk:  a.vala keeps all three proposed changes
Queue: a.vala resolved; b.vala unchanged
```

### 3.4 User rejects a file

**Reject the file's review, regardless of the selected chunk**

- 🔷 Rejecting an addition removes the file, even if it is empty. Rejecting a deletion restores the snapshot in **3.1**.
- 💩 **Open decisions for a modified file**
  - For stacked edits, which baseline should Reject File restore?
  - If some chunks were already accepted, does Reject File preserve or override those decisions?

```text
note.txt is pending as a new file, with zero text hunks
Client → FileHistory.decide(note.txt's approve_id, -1)
Disk:  note.txt is absent, not a zero-byte file
Queue: note.txt resolved; no new pending deletion
```

### 3.5 User rejects a chunk

**Restore the old side of that chunk only**

- ℹ️ For an insertion, Reject removes the inserted text. For a removal, it puts the removed text back. A whole-file addition or deletion uses **3.1**.
- ℹ️ The next pending chunk is selected if one remains. The daemon updates later hunk positions when the rejection changes the line count.
- 🔷 Repaint the affected span without leaving the decided chunk highlighted.
- 🔷 If Reject removes a newly added file, show the deleted state and keep its gray band available for Unapprove (**3.6**).

```text
Disk before:  one / after / three
Client → FileDiffPart.apply(301, -1)
Disk after:   one / before / three
Editor:       “before” shown as ordinary text
Map:          301 gray; next pending hunk selected, if any
```

### 3.6 User undoes a chunk rejection or changes it to Accept

**Reopen the chunk before making a new decision**

- 🔷 Select the gray band and use **Unapprove**. Restore the proposed text and return the chunk to pending.
- 🔷 If Reject removed a new file, restore its saved bytes and show the whole addition in green.
  - ℹ️ The restore code checks for a different file at that path before copying the backup.
- ℹ️ Once pending, the chunk can be accepted (**3.2**) or rejected again (**3.5**).

```text
Rejected:   disk has “before”; hunk 301 is gray
Unapprove:  FileDiffPart.apply(301, 0)  → disk has “after”; 301 is pending
Accept:     FileDiffPart.apply(301, 1)  → disk still has “after”; 301 is blue
```

### 3.7 User undoes a chunk acceptance

**Make it pending without changing the saved text**

- 🔷 Unapprove returns a decided chunk in the current review to pending and restores its red/green preview. Undoing Accept does not rewrite the file or use the editor's undo stack.
- ℹ️ To restore the old text, **Reject** the pending chunk (**3.5**).
- 💩 **Open decision:** After the last Accept resolves the file, should the blue marker also let the user unapprove individual chunks?

```text
Accepted:   disk has “after”; hunk 301 is blue
Unapprove:  FileDiffPart.apply(301, 0)  → disk still has “after”; 301 is pending
Reject:     FileDiffPart.apply(301, -1) → disk has “before”; 301 is rejected
```

### 3.8 User undoes a full-file acceptance

**Distinguish resetting a pending file from reopening a completed review**

- ℹ️ The existing **Reset** action targets a file still in the queue (`FileHistory.decide(history_id, 0)`). It does not expose a completed file's review after that file leaves the queue.
- 💩 **Proposed meaning:** Undo Full-File Accept reopens the same review without reverting the accepted text.
- 💩 **Open decisions**
  - Where does the action live once the queue entry is gone? Does it only apply while that file is still open?
  - If some chunks had already been decided individually, which decisions should undo restore?
  - What happens on disk when undoing an accepted deletion?

💩 **Example of the proposal**

```text
Accept File:           a.vala leaves the queue; accepted text stays on disk
Undo Full-File Accept: proposed → a.vala returns to review; disk is unchanged
Next decision:         the user may accept or reject again; undo alone did neither
```

### 3.9 User wants to undo a full-file rejection

**Separate this from undoing one chunk**

- 💩 **Open decision:** Should the app reopen a review after Reject File? If so, which saved version goes back on disk?
- ℹ️ The rejected-new-file chunk flow in **3.6** does not specify general whole-file undo.

```text
Before review:  a.vala contained the agent's proposed text
Reject File:    a.vala contains the restored text; its review is resolved
Undo request:   how to restore the reviewed proposal and reopen it is not yet specified
```

### 3.10 User accepts or rejects all pending files

**Scope of “all files”**

- ℹ️ The existing bulk actions send one decision per entry in the project's pending queue.
- 💩 **Proposed selection:** Use the set pending when the user clicks. Exclude reviews that arrive while the action is running.
- 💩 **Open decisions**
  - How should the editor show a batch where only some decisions succeeded?
  - Which file, if any, should the editor show afterward?

💩 **Example of the proposed selection**

```text
Pending when clicked:   [a.vala, b.vala]
Accept all:             a.vala succeeds; b.vala fails
New arrival:            c.vala
Pending after refresh:  [b.vala, c.vala]
```

## 4. Shared outcomes and failures

**4.1 Finish the visible review**

- ℹ️ The daemon reports when the file leaves the queue. New edits can put it back in the queue.
- 🔷 Accepting the last visible chunk must not expose another set of old hunks.
- 🔷 If the reviewed file is still on screen after acceptance, show its blue accepted squares. Do not show a “Changes accepted” button.
- 💩 **Open decisions**
  - With more files pending, advance automatically or stay on the reviewed file?
  - Outside the rejected-new-file case in **3.6**, what stays visible after an all-rejected review or when the open path is removed?
- ℹ️ An earlier fix specified advance after accepting a deletion. A later stacked-review report asked to keep the reviewed file open.

```text
Viewing a.vala; accepted its last hunk; daemon returns no more pending files
Expected while still viewing a.vala:
  no pending row, no pending source highlights
  blue accepted marker, no “Changes accepted” button
```

**4.2 Leave the file**

- 🔷 Only the currently open file can have a selected hunk. Closing or switching away from it clears that selection.
- 🔷 Clear the completion marker when the user leaves the file. Do not load it at startup or show it on the next file.
- ℹ️ Leaving a file with undecided hunks does not accept or reject them.

```text
a.vala, blue marker → open README.md, queue empty → no diff bar
Return to a.vala later, still no pending change   → no diff bar
Leave a.vala with one hunk pending               → a.vala stays in the queue
```

**4.3 A decision fails or its reply is lost**

- 💩 **Open decisions**
  - What should the editor show if a decision is refused?
  - If the reply is lost, how should the client check what happened before offering a retry?

💩 **Possible lost-reply flow**

```text
Reject clicked → connection drops before reply → outcome unknown
Reconnect → refresh the queue and file → show the recorded result
```

**4.4 A response returns after the editor has moved**

- 💩 **Proposed handling:** Update the queue, but do not paint another file's response into the open editor or overwrite unsaved text.
- 💩 **Open decision:** If a newer edit arrives for the same path while a decision is in progress, what should the editor display and what should that decision cover?

💩 **Example of the proposed handling**

```text
Request hunks for a.vala → user opens b.vala → a.vala reply arrives
Expected: b.vala stays open with its own buffer, controls, and map
```

## 5. Where to check the contract

**5.1 Implementation and tests**

- **Daemon:** [`FileWithHistory`](../ollmfilesd/FileWithHistory.vala) builds the pending queue; [`FileHistory`](../ollmfilesd/FileHistory.vala) and [`FileDiffPart`](../ollmfilesd/FileDiffPart.vala) own the review decisions.
- **Client:** [`ReviewFiles`](../libocfiles/ReviewFiles.vala) applies queue updates; [`SourceView`](../liboccoder/SourceView.vala), [`ChangeView`](../liboccoder/ChangeView.vala), and [`ReviewBar`](../liboccoder/Diff/ReviewBar.vala) own the editor presentation.
- **Regression tests:** [`review-flow-test`](../tests/review-flow-test.vala) covers initial selection and change notifications; [`stacked-review-scenario-test`](../tests/stacked-review-scenario-test.vala) covers stacked edits and buffer repaint; [`stacked-review-widget-test`](../tests/stacked-review-widget-test.vala) covers completed-review presentation. These are starting points, not proof that every step above already passes.

**5.2 Cite the numbered step in future reports**

- For example: “**1.4** fails: opened `README.md` with an empty queue, but the diff bar was visible.” Put new policy decisions here before using a fix to settle them.
- Earlier decisions and conflicts:
  - [Rescan when restoring a project at startup](bugs/2026-12-05-ISSUE-startup-project-rescan-skipped.md).
  - [File selection and refresh](bugs/done/2026-11-16-FIXED-diff-preview-open-and-map.md) and [advance after a deletion approval](bugs/done/2026-11-14-FIXED-approve-deleted-advance.md).
  - [Stacked approval and repaint](bugs/2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md).
  - [Choosing a snapshot for a missing file](bugs/done/2026-12-05-CLOSED-deleted-file-approval-without-content.md).
  - [Deletion with nothing to show](bugs/done/2026-12-05-CLOSED-deleted-file-shown-empty.md) and [rejecting a file addition](bugs/done/2026-11-15-FIXED-reject-added-file-truncates.md).
  - [Restore a rejected new file on Unapprove](bugs/2026-10-03-ISSUE-unapprove-rejected-new-file.md).

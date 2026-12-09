# 3. File approval and rejection

[Specification index](file-approval-review-flow.md) · Draft for review

## 3.1 Open a file for review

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
- 🔷 **Refreshing the same review:** Preserve the active hunk and scroll position if the hunk still exists.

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
- 🔷 **Deleted without restorable content:** There is no review to open. Use [**1.3.3–1.3.4**](file-01-startup-and-project-load.md#133-find-what-reject-could-actually-restore).

```text
Pending change              Accept                 Reject
added note.txt              keep note.txt          remove note.txt, even if empty
deleted note.txt + backup   keep path absent       restore note.txt from backup
deleted note.txt, no backup no decision offered   no decision offered
```

## 3.2 User accepts a chunk

**Record the decision and advance within the file**

- 🔷 Keep the proposed text already on disk. Record the decision and remove that chunk's pending highlights.
- 🔷 Update the changed span and map without rereading and replacing the entire buffer just to remove highlights.
- ℹ️ Accept selects the next pending hunk if one remains. For the last hunk, see [**4.1**](file-04-finishing-and-leaving-review.md#41-finish-the-visible-review).
- ℹ️ **While a chat response is still staging into this open file:** Accept and Reject stay local until that response finishes and the staged write is saved. See [**2.3**](file-02-agent-editing-flow.md#23-existing-files-and-edits-outside-the-stream).

```text
Disk before:  one / after / three
Client → FileDiffPart.apply(301, 1)
Disk after:   one / after / three
Editor:       “after” shown as ordinary text
Map:          301 blue; next pending hunk selected, if any
```

## 3.3 User accepts a file

**Accept the file's review, regardless of the selected chunk**

- ℹ️ Accept File targets the file's review, not the selected hunk. A valid review may have no text hunks.
- 🔷 For an entirely undecided file, keep the proposed content and finish the review. Accepting an addition keeps the file. Accepting a deletion leaves it absent.
- 🔷 **If some chunks were already rejected:** Accept File only accepts the remaining open chunks. Already rejected chunks stay rejected. It does not undo those rejections or restore their proposed text.
- 🔷 **After Accept File:** Turn every chunk that was not rejected into a blue accepted marker. Rejected chunks stay gray. Keep those markers while the file stays open. Do not recalculate the review. Clear them when the user closes the file or moves on ([**4.2**](file-04-finishing-and-leaving-review.md#42-leave-the-file)).
- 🔷 **Undo after Accept File:** Unapprove undoes that one blue marker only (**3.7**). It does not recalculate the other markers or reopen a full-file acceptance as a batch.

```text
a.vala has three undecided hunks; hunk 302 is selected
Client → FileHistory.decide(43, 1)
Disk:  a.vala keeps all three proposed changes
Queue: a.vala resolved; b.vala unchanged

a.vala: hunk 301 rejected, hunks 302 and 303 still open
Accept File → 302 and 303 blue; 301 stays gray
Unapprove 302 → 302 pending again; 303 stays blue; 301 stays gray
Leave a.vala → clear the markers
```

## 3.4 User rejects a file

**Reject the file's review, regardless of the selected chunk**

- 🔷 Rejecting an addition removes the file, even if it is empty. Rejecting a deletion restores the snapshot in **3.1**.
- 🔷 **If some chunks were already accepted:** Reject File only rejects the remaining open chunks. Already accepted chunks stay accepted. It does not undo those acceptances.
- 🔷 **Stacked edits:** Reject File only rejects the currently visible open chunks. It does not restore older stacked rounds or otherwise act on hidden stacked history.

```text
note.txt is pending as a new file, with zero text hunks
Client → FileHistory.decide(note.txt's approve_id, -1)
Disk:  note.txt is absent, not a zero-byte file
Queue: note.txt resolved; no new pending deletion

a.vala: hunk 301 accepted, hunks 302 and 303 still open
Reject File → 302 and 303 rejected; 301 stays accepted

a.vala shows the newest stacked round only
Reject File → reject those visible open chunks; leave older stacked rounds untouched
```

## 3.5 User rejects a chunk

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

## 3.6 User undoes a chunk rejection or changes it to Accept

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

## 3.7 User undoes a chunk acceptance

**Make it pending without changing the saved text**

- 🔷 Unapprove returns a decided chunk in the current review to pending and restores its red/green preview. Undoing Accept does not rewrite the file or use the editor's undo stack.
- ℹ️ To restore the old text, **Reject** the pending chunk (**3.5**).
- 🔷 **After Accept File or the last Accept:** Blue markers stay available for individual Unapprove until the user closes the file or moves on. Unapprove undoes that one chunk only. It does not recalculate the remaining markers.

```text
Accepted:   disk has “after”; hunk 301 is blue
Unapprove:  FileDiffPart.apply(301, 0)  → disk still has “after”; 301 is pending
Reject:     FileDiffPart.apply(301, -1) → disk has “before”; 301 is rejected

After Accept File: 302 and 303 are blue
Unapprove 302 → 302 pending; 303 stays blue
```

## 3.8 User undoes a full-file acceptance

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

## 3.9 User wants to undo a full-file rejection

**Separate this from undoing one chunk**

- 💩 **Open decision:** Should the app reopen a review after Reject File? If so, which saved version goes back on disk?
- ℹ️ The rejected-new-file chunk flow in **3.6** does not specify general whole-file undo.

```text
Before review:  a.vala contained the agent's proposed text
Reject File:    a.vala contains the restored text; its review is resolved
Undo request:   how to restore the reviewed proposal and reopen it is not yet specified
```

## 3.10 User accepts or rejects all pending files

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

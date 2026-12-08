# 1. Application startup and project load

[Specification index](file-approval-review-flow.md) · Draft for review

## 1.1 Choose the project to load

- ℹ️ **At application startup:** Restore the saved project and file for this window. With no saved project, there is no project to fetch approvals for.
- ℹ️ **When the user selects a project:** Load that project's own queue.
- 🔷 **When switching projects:** Close the previous project's open file. Its review state follows [**4.2**](file-04-finishing-and-leaving-review.md#42-leave-the-file), just like when leaving any file.

## 1.2 Activate the project and request a scan

- 🔷 Tell `ollmfilesd` which project the window is opening. A normal startup restore requests a filesystem rescan even when the daemon already has that project active.
- ℹ️ The scan is queued separately from the approval request.

```text
Start application → restore saved project /work/demo
Client → ProjectManager.rpc_activate_project("/work/demo", skip_fs_scan=false)
Daemon → activates /work/demo and queues a filesystem scan
Client → loads /work/demo's pending approvals (1.3)
```

## 1.3 Load the project's review queue

### 1.3.1 Ask the file server what needs review

- ℹ️ **First load:** Ask the file server for the full list of files that need review in this project.
- ℹ️ **Refresh:** Keep the list already shown and ask what has changed since the last reply. The editor uses the reply to add or update entries and remove files that no longer need review. Files not mentioned in the reply stay on the list.
- 🔷 **Server check:** Review the active project's pending file history before replying (**1.3.2**).
- ℹ️ **Client display:** Keep one entry per file path, even if the file has several history rows.

```text
First load:  a.vala and b.vala need review.
Refresh:     a.vala no longer needs review; c.vala now needs review.
Editor:      remove a.vala, keep b.vala, and add c.vala.
```

ℹ️ **How the server knows where to start:** Each file history entry has a numeric ID. With each reply the server sends the highest file history ID in its database, even if that entry belongs to another project. The editor sends that number back as `since_id` on the next request. On first load it sends `0`, meaning “start from the beginning.” On refresh the server can send both new entries and updates to older entries in this project, such as a file that has since been reviewed. The number says how far the editor got last time; it does not say which files need review.

### 1.3.2 Reconcile deletions in the pending history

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

### 1.3.3 Find what Reject could actually restore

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

### 1.3.4 Keep the deletion review only when there is something to review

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

### 1.3.5 A file operation finds that the queue is out of date

- 🔷 **Server**
  1. Reply to the file operation first. For example, report that the requested file has been deleted.
  2. If the operation revealed a change that affects the queue, send a separate notification after the reply. The notification tells the client which project's queue is out of date.
- 🔷 **Client**
  - Request a refresh by RPC when it needs the current queue, including after this notification.
  - Use the refreshed queue to show a deletion review or remove the entry. Do not keep showing the old modification review.
- ℹ️ **Refresh:** The client uses the same `Folder.fetch_pending_approvals` request as in **1.3.1**. The server applies the same backup rules (**1.3.3–1.3.4**).

```text
Client → file operation for note.txt
Server → file operation reply: note.txt is deleted
Server → notification: this project's review queue is out of date
Client → asks what changed in the project's review queue
Server → queue update: keep a deletion review if there is a backup;
                       remove the entry if there is nothing to restore.
```

### 1.3.6 Show queue loading and errors

- 🔷 **Use a toast for a queue request failure**, not a header banner. For example: “Could not load the review queue” or “Could not refresh the review queue.”
- 🔷 **Reserve header banners for actions the user can take**, such as pausing a running scan if that control is available. Do not use the header just to announce that the queue is loading or that a request failed.
- 💩 **Proposed loading behavior:** Keep routine refreshes quiet and leave the current list visible. If the first load is slow enough to need feedback, show “Loading review queue…” where the list will appear.
- 💩 **Proposed behavior after a failure:** Keep the last successfully loaded list for this project. If there is no previous list, do not show the failure as an empty queue.

## 1.4 Choose what to show when the project opens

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

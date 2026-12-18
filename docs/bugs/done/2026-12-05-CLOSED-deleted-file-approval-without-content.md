# A deleted file with nothing to restore still asks for approval

**Status:** 🚫 Closed. Replaced by [`2026-12-05-CLOSED-deleted-file-shown-empty.md`](2026-12-05-CLOSED-deleted-file-shown-empty.md). The empty screen was still wrong.

### User decisions required

None.

### User reported

- 🔷 I deleted `sample.txt` and started the app. It says the file needs approval. I open it and it says the file has been deleted.
- 🔷 It offers Accept or Reject. If we had the content and could restore it, Reject should put the file back, and the view should show the deleted lines in red.
- 🔷 If we have no content and the file is deleted, there is no point showing an approval.
- 🔷 If the deletion backup has no content, roll back to the most recent backup that has data, so the file can go back to whatever is available.
- 🔷 If there is an approval before that empty deletion, delete the empty deletion. Do not keep it as the approval.

### Success scenario

- A deleted file with no unreviewed backup that has data is not in the approval list. The empty deletion is marked reviewed.
- A deleted file whose deletion backup is empty, and whose newest unreviewed backup has data, shows that backup in red under the deleted mask. Editing stays off. The empty deletion is not the approval head.
- Reject writes that snapshot back, clears the deleted mark, and removes the file from the approval list.
- Accept leaves the file deleted and removes it from the approval list.
- The next filesystem scan updates that same row. It does not insert a second row for the same path.

### Current behavior

- What you said: after deleting `sample.txt` and starting the app, the file needs approval. Opening it says the file was deleted and offers Accept or Reject. A restore should show the old lines in red. With nothing stored, the approval should not be there.
- Observable product outcome
  - `sample.txt` is on the approval list.
  - The editor shows the deleted mask and no red lines.
  - Accept and Reject stay on the review bar.

### Codebase observed behavior

- [`ollmfilesd/DeleteManager.vala`](../../../ollmfilesd/DeleteManager.vala) `remove_file` writes a `deleted` history row, then sets `delete_id`. It does not change `is_need_approval`.
- [`ollmfilesd/FileHistory.vala`](../../../ollmfilesd/FileHistory.vala) `create_backup` returns without a backup when a `deleted` path is already gone.

```vala
if (this.change_type == "deleted") {
    var src = GLib.File.new_for_path(this.path);
    if (!GLib.FileUtils.test(src.get_path(), GLib.FileTest.EXISTS)) {
        return;
    }
}
```

- [`ollmfilesd/FileWithHistory.vala`](../../../ollmfilesd/FileWithHistory.vala) `pending` keeps a file when `is_need_approval = 1` and a history row is still `reviewed = 0`. `approve_id` is the newest of those rows.
- [`ollmfilesd/FileHistory.vala`](../../../ollmfilesd/FileHistory.vala) `rebuild_parts` forces the backup side to empty when the oldest pending row is `added` with an empty `backup_path`. A missing project file is also empty, so the diff has no hunks.

```vala
var stack_added = oldest.size > 0
    && oldest.get(0).change_type == "added"
    && oldest.get(0).backup_path == "";
if (!stack_added && history.backup_path != "") {
```

- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `handle_file_deleted` hides the editor and shows "This file was deleted". `show_pending_diff` shows the editor again only when the painted buffer is non-empty.
- [`liboccoder/Diff/ReviewBar.vala`](../../../liboccoder/Diff/ReviewBar.vala) `update_diff` leaves Accept and Reject visible when `parts` is empty, the file is the open queue row, and `file_count > 0`. A click with no parts calls `FileHistory.decide` on `approve_id`.
- [`ollmfilesd/FileHistory.vala`](../../../ollmfilesd/FileHistory.vala) `decide` with no hunks and action `-1` calls `revert` on that same row. `revert` errors when `backup_path` is empty. The restore branch copies a backup back and never sets `delete_id` to 0.
- [`ollmfilesd/Folder.vala`](../../../ollmfilesd/Folder.vala) `read_dir_remove` drops the child from the in-memory list. A later scan that sees the path again inserts a new `filebase` row.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, desktop open of `sample.txt` at 09:24:31.

```text
09:24:31.311941: SourceView.vala:693: Failed to read file /home/alan/gitlive/gtktest1/sample.txt: Error opening file /home/alan/gitlive/gtktest1/sample.txt: No such file or directory
09:24:31.311975: SourceView.vala:697: file read path=/home/alan/gitlive/gtktest1/sample.txt loaded=false chars=0
```

- Takeaway: the open treated the path as missing and loaded no characters.

- Source: `~/.cache/ollmchat/ollmfilesd.debug.log`, same morning, after the startup rescan.

```text
09:26:52.051109: FileBase.vala:130: mtime_on_disk: File does not exist '/home/alan/gitlive/gtktest1/sample.txt'
```

- Takeaway: the daemon still resolves that path after the file is gone.

- Source: `~/.local/share/ollmchat/files.sqlite`, `filebase` id `113063`, queried 2026-12-05. The path is not on disk.

```text
43193 added    reviewed=0 backup_path empty
43194 modified reviewed=0 backup_path ~/.cache/ollmchat/edited/2026-12-05-43194-sample.txt (3414 bytes)
43195 deleted  reviewed=0 backup_path empty     delete_id=43195 is_need_approval=1
```

- Takeaway: the approval points at the `deleted` row. That row has no backup. The only bytes on disk are the earlier edit snapshot.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✔️ Phase 1 — empty deletion is not the approval head

- An empty deletion is marked reviewed.
- If an unreviewed backup with data sits before it, that backup stays the approval. A missing file is painted as that backup against an empty project file.
- If the walk hits an already-approved row first, or there is no backup with data, `is_need_approval` is cleared. The file stays soft-deleted.
- Reject copies that backup back, sets `delete_id` to 0, and puts the same row back on its parent.
- [`ollmfilesd/DeleteManager.vala`](../../../ollmfilesd/DeleteManager.vala) `remove_file` does this when the deletion is recorded.
- [`ollmfilesd/FileWithHistory.vala`](../../../ollmfilesd/FileWithHistory.vala) `pending` does the same for rows already stored, including `sample.txt` history `43195`.
- [`ollmfilesd/FileHistory.vala`](../../../ollmfilesd/FileHistory.vala) `rebuild_parts` and `revert` load the newest unreviewed backup that has data when the project file is missing, and stop at an already-approved row.

### LLM

- ℹ️ Project `/home/alan/gitlive/gtktest1`. Two `filebase` rows share the path. `113062` is an older soft-delete (`delete_id=43191`, `is_need_approval=0`). `113063` is the row in the queue.
- ℹ️ `43194` backup is 3414 bytes at `~/.cache/ollmchat/edited/2026-12-05-43194-sample.txt`. `43195` `backup_path` is empty because [`create_backup`](../../../ollmfilesd/FileHistory.vala) returns when the path is already absent.
- ℹ️ Chosen rule: use that 3414-byte backup for the red view and for Reject. `43195` is marked reviewed so it is not the approval head. `delete_id` still points at it until Reject clears it.
- ℹ️ An already-approved row stops the walk. The empty deletion is then dropped from the approval list instead of reopening approved bytes.
- ℹ️ Related closed log: [`docs/bugs/done/2026-11-12-FIXED-review-deleted-and-file-list.md`](2026-11-12-FIXED-review-deleted-and-file-list.md).
- ℹ️ Startup rescan that recorded `43195`: [`docs/bugs/done/2026-12-05-FIXED-startup-project-rescan-skipped.md`](2026-12-05-FIXED-startup-project-rescan-skipped.md).
- 🚫 Closed because the same deleted `sample.txt` screen is now [`2026-12-05-CLOSED-deleted-file-shown-empty.md`](2026-12-05-CLOSED-deleted-file-shown-empty.md). This report is not an open bug.
- ✔️ Needs a rebuilt `ollmfilesd` and a daemon restart before the next open of `sample.txt` uses the new rule. The pending fetch marks `43195` reviewed on that start.

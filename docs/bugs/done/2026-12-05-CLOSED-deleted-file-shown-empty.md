# A deleted file opens as an empty editor

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 I loaded the app. It opened `sample.txt`, said the file was deleted, then showed an empty file.
- 🔷 That screen is not valid.
- 🔷 If the file is deleted and the history before it is only an empty file or another deletion, it must not be shown as a change to review.

### Success scenario

- Startup does not open a deleted file that is not on the approval list.
- A deleted file with nothing to paint does not show an empty editor.

### Current behavior

- What you said: the app opened `sample.txt`, said it was deleted, then showed an empty file.
- Observable product outcome
  - The approval list was empty.
  - The editor still opened that path and showed a blank file under the deleted message.

### Codebase observed behavior

- [`libocfiles/ProjectManager.vala`](../../../libocfiles/ProjectManager.vala) `restore_active_state` activates whatever `File.fetch` returns for the last window path.
- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `handle_file_deleted` hides the editor. `show_pending_diff` then set the editor visible and returned when the path was not on the review list, so the blank buffer was shown.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, desktop open at 13:25:45.

```text
13:25:45.525197: ReviewBar.vala:1764: review queue files=0 visible=false
13:25:45.547835: SourceView.vala:704: file read path=/home/alan/gitlive/gtktest1/sample.txt loaded=false chars=0
13:25:45.564892: ReviewBar.vala:1764: review queue files=0 visible=true
```

- Takeaway: the list was empty. The open still loaded the deleted path with no characters, and the bar appeared because a file was open.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✔️ Phase 1 — do not open or uncover that empty file

- Why
  - The review list was already empty. Opening the last path still ran, the read failed, and the editor was uncovered.
- [`libocfiles/ProjectManager.vala`](../../../libocfiles/ProjectManager.vala) `restore_active_state`

#### Remove

```vala
				var file = yield project.fetch_file(file_path);
				if (file != null) {
					this.activate_file(file);
					return;
				}
```

#### Replace with

```vala
				var file = yield project.fetch_file(file_path);
				if (file != null && file.delete_id > 0 &&
					!this.review_files.file_map.has_key(file.path)) {
					return;
				}
				if (file != null) {
					this.activate_file(file);
					return;
				}
```

- [`liboccoder/SourceView.vala`](../../../liboccoder/SourceView.vala) `show_pending_diff`

#### Remove

```vala
				this.scrolled_window.visible = true;
				if (!this.manager.review_files.file_map.has_key(file.path)) {
					return;
				}
```

#### Replace with

```vala
				if (!this.manager.review_files.file_map.has_key(file.path)) {
					if (!this.deleted_banner.visible) {
						this.scrolled_window.visible = true;
						return;
					}
					this.scrolled_window.visible = false;
					this.deleted_banner.valign = Gtk.Align.CENTER;
					return;
				}
				this.scrolled_window.visible = true;
```

### LLM

- ℹ️ The earlier approval report is closed: [`docs/bugs/done/2026-12-05-CLOSED-deleted-file-approval-without-content.md`](2026-12-05-CLOSED-deleted-file-approval-without-content.md).
- ✔️ Applied in `restore_active_state` and `show_pending_diff` after you approved this proposal.
- 🚫 "Last file is not in the project" is an existing alert when startup cannot find the saved path. It is not part of this fix.
- ✅ Closed for now. Open a new report if the empty deleted file shows up again.

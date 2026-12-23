# Review source view stays unhighlighted after an append write

**Status:** ⏳

### User decisions required

- 💩 Quit the running `ollmchat` from 21:23 and start `/usr/bin/ollmchat --debug` so the installed Phase 2 client is the process under test.
- 💩 Daemon rebuild still reports a short `project_chars` after write (`417`, then `500`).

### User reported

- 🔷 Last session appended content to the file, but the green area did not get highlighted on the source view.
- 🔷 The review bar did get a green marker area, but the source view did not.
- 🔷 Opening the last edited file, which still had a pending approval, showed the review bar. The source view did not paint the pending change.
- 🔷 File open succeeded. The write changed the file. LLM activity added lines. The source view did not highlight them. The review bar showed the green area.
- 🔷 It worked that time.
- 🔷 Hold on, it disappeared shortly after.
- 🔷 The edit painted green on the source view after the LLM finished. After a click, the source-view green disappeared and the review bar stayed green.

### Success scenario

- After the same gtktest1 append, the review bar shows the pending hunk.
- The source view paints the added lines green.
- Unchanged lines stay unhighlighted.
- Opening the last edited file while that approval is still pending paints the same pending hunk in the source view.
- The green source-view highlight stays until the hunk is accepted or rejected.
- Returning focus to the window leaves that highlight in place.

### Current behavior

- What you said
  - Okay, we're doing some testing of the right tool, so you need to use that um to make modifications. Um, I need you to start off by adding ten lines to the end of this file you must use the write tool do you use bash to edit the file
- Tool calls (22:20 session)
  - `read` — `/home/alan/gitlive/gtktest1/testing_file.txt`
  - `bash` — `wc -l /home/alan/gitlive/gtktest1/testing_file.txt`
  - `bash` — `echo test`
  - `bash` — `tail` of the last line
  - `bash` — `echo done`
  - `<<write>>` SEARCH/REPLACE appending after `Line forty: the last line waited patiently for line forty-one.`
  - `bash` — `wc -l` and tail of the new lines
- Observable outcome
  - The write changed the disk file to 50 lines.
  - The review bar showed one pending hunk.
  - After a later click, the source-view green highlight was gone and the review bar stayed green.
  - History `43330` is still pending.

### Codebase observed behavior

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala)
  - Draws the green map band from each part’s `new_line_start` / `new_line_end`.
  - Does not need source-buffer marks.
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala)
  - `show_pending_diff` loads `FileHistory.parts`.
  - When `!file.pending_update`, it clears parts, `yield file.read()`, then `ChangeView.proposal` + `ChangeView.apply`.
  - Invalidate starts `show_pending_diff` after `check_changed`.
  - `apply_staged_edits` paints staged hunks and calls `review_bar.update_diff`.
- [`liboccoder/ChangeView.vala`](../../liboccoder/ChangeView.vala)
  - `apply` writes the proposal into the editor buffer.
  - Adds `diff-add` tags and source marks on added lines.
- [`libocfiles/File.vala`](../../libocfiles/File.vala)
  - `read` calls `buffer.replace_text`.
  - That replaces buffer text and drops tags/marks.
  - `rpc_write` clears `buffer.is_modified` and leaves `last_modified` unchanged.
  - `check_changed` sends `last_modified` to `File.changed.check`.
- [`ollmapp/Window.vala`](../../ollmapp/Window.vala)
  - Phase 2 is in the tree: a pending-review file calls `show_pending_diff` on focus or banner Refresh.
  - A clean file that is not pending still uses `reload_file_from_disk`.

```704:712:ollmapp/Window.vala
					if (this.project_manager.review_files.file_map.has_key(
						this.project_manager.active_file.path)) {
						var tabs = (Adw.ViewStack) this.tab_view();
						var coder = (OLLMcoder.CoderView) tabs.get_child_by_name(
							this.history_manager.get_active_agent().name + "-widget");
						coder.editor.show_pending_diff.begin(coder.editor.current_file);
						return;
					}
					this.project_manager.reload_file_from_disk.begin();
```

- [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala)
  - `reload_file_from_disk` yields `active_file.read()` and does not repaint.
- [`ollmfilesd/File.vala`](../../ollmfilesd/File.vala)
  - `changed_check` reports `CHANGED` when disk mtime is newer than the client stamp.
  - `rpc_write` calls `realize` → `write_real`.
- [`ollmfilesd/FileBuffer.vala`](../../ollmfilesd/FileBuffer.vala)
  - `write_real` writes disk and does not refresh `DummyFileBuffer.lines`.
- [`ollmfilesd/DummyFileBuffer.vala`](../../ollmfilesd/DummyFileBuffer.vala)
  - `get_text` reloads disk only when `lines` is null.
- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala)
  - `rebuild_parts` diffs the backup against `file.buffer.get_text()`.
  - `file_diff_part` stores checksum, not hunk text.

### Debugging

#### Current debug output

- **Client append** — `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-23 22:21. Running client PID 39818 started 21:23 and still maps the deleted pre-Phase-2 `/usr/bin/ollmchat`.

```
22:21:33.303: review bar visible=true files=0 parts=1 hunks=1
22:21:34.342: id=39 method=File.rpc_write
22:21:34.349: notification method=event.project.invalidate_cache
22:21:34.438: id=41 method=File.changed.check
22:21:34.498: review bar visible=true files=1 parts=1 hunks=1
22:21:34.498: id=44 method=FileHistory.parts
22:22:10.151: id=50 method=File.changed.check
22:22:10.152: id=51 method=File.read
```

- **Daemon append** — `~/.cache/ollmchat/ollmfilesd.debug.log`, `/usr/bin/ollmfilesd` started 22:19.

```
22:21:34.342: recv id=39 method=File.rpc_write
22:21:34.509: rebuild path=/home/alan/gitlive/gtktest1/testing_file.txt backup_chars=2464 project_chars=500 patches=1 parts=1 add_len=500 new_start=1 new_end=41 sum=e5b400ba62a028bc0db808b0926bff07c144b364e1a156717ddb7860eaa12b8d
22:22:10.151: recv id=50 method=File.changed.check
22:22:10.152: recv id=51 method=File.read
```

- **DB after append** — `file_history` 43330 `reviewed=0`. `file_diff_part` 178 `accepted=0` checksum `e5b400ba…`. Backup `2026-12-23-43330-testing_file.txt` is 2464 bytes. Disk is 3109 bytes.
#### Debug code added (remove when complete)

- [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `rebuild_parts` after the patch loop: `rebuild path=… backup_chars=… project_chars=… patches=… parts=… add_len=… new_start=… new_end=… sum=…`
- [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `show_pending_diff` after `apply`: `pending paint path=… parts=… pending_update=… lines=… add_len=… new_start=… new_end=… last_add_tag=…`
- Run `/usr/bin/ollmchat --debug` and `/usr/bin/ollmfilesd` after install. Grep `rebuild path=` and `pending paint`.
- The running client is still PID 39818 from 21:23. Its mapped `/usr/bin/ollmchat` is the deleted 2990672-byte binary. Installed `/usr/bin/ollmchat` is 2993560 bytes from 22:19.

### Proposed fix

### ✔️ Phase 1 — paint after `File.read` inside `show_pending_diff`

The 2026-12-23 paint/reload/serial changes stay in the tree. The 21:44 restore used that path and painted.

### ✔️ Phase 2 — keep pending highlight across a focus reload

- Root cause of the 21:50 disappear
  - Staged paint and the write left the source-view tags in place.
  - Client `last_modified` stayed at the pre-write stamp.
  - Window focus ran `File.changed.check`, saw a newer disk mtime, then `File.read`.
  - `replace_text` dropped the tags.
  - The review bar was not redrawn, so its green band could stay.
- Why this change
  - [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) already restores tags in `show_pending_diff` after a disk change.
  - Window focus and banner Refresh currently skip that path.
- Where
  - [`ollmapp/Window.vala`](../../ollmapp/Window.vala) banner Refresh handler and `notify["is-active"]` callback.
  - Use the existing `agent-pi-widget` / `*-widget` page name and `CoderView.editor.show_pending_diff`.

#### Remove

```vala
			this.file_change_banner.refresh_button.clicked.connect(() => {
				this.file_change_banner.hide();
				this.project_manager.reload_file_from_disk.begin();
			});
```

#### Replace with

```vala
			this.file_change_banner.refresh_button.clicked.connect(() => {
				this.file_change_banner.hide();
				if (this.project_manager.review_files.file_map.has_key(
					this.project_manager.active_file.path)) {
					var tabs = (Adw.ViewStack) this.tab_view();
					var coder = (OLLMcoder.CoderView) tabs.get_child_by_name(
						this.history_manager.get_active_agent().name + "-widget");
					coder.editor.show_pending_diff.begin(coder.editor.current_file);
					return;
				}
				this.project_manager.reload_file_from_disk.begin();
			});
```

#### Remove

```vala
					this.project_manager.reload_file_from_disk.begin();
```

#### Replace with

The `reload_file_from_disk` call in the `notify["is-active"]` callback.

```vala
					if (this.project_manager.review_files.file_map.has_key(
						this.project_manager.active_file.path)) {
						var tabs = (Adw.ViewStack) this.tab_view();
						var coder = (OLLMcoder.CoderView) tabs.get_child_by_name(
							this.history_manager.get_active_agent().name + "-widget");
						coder.editor.show_pending_diff.begin(coder.editor.current_file);
						return;
					}
					this.project_manager.reload_file_from_disk.begin();
```

- Open after Phase 2
  - The 22:22 click/focus wipe ran on the 21:23 client, which does not have Phase 2.
  - That log is `File.changed.check` then `File.read` with no `FileHistory.parts`.
  - Daemon rebuild at 22:21 used `project_chars=500` and stored checksum `e5b400ba…`.
  - Disk after that write is 3109 bytes. Backup is 2464 bytes.
  - The short `project_chars` rebuild is still open.

### LLM

- ℹ️ Session `2026-12-23-22-20-38` is the latest append. Earlier sessions: `21-24-43`, `21-47-26`.
- ℹ️ Project `/home/alan/gitlive/gtktest1`, file `testing_file.txt`, model `qwen4:latest`.
- ℹ️ Installed `/usr/bin/ollmchat` is 22:19. Running client PID 39818 started 21:23, exe size 2990672, mapped inode deleted.
- ℹ️ Installed `/usr/bin/ollmfilesd` started 22:19 and is the daemon under test.
- ℹ️ 21:44 client restore excerpt: `File.read`, `FileHistory.parts`, `File.read`, bar `hunks=1`, then `FileDiffPart.apply`, then bar hidden.
- ℹ️ 21:44 daemon rebuild: `project_chars=3078` `new_start=41` `new_end=50`.
- ℹ️ 21:50 client: staged bar paint, `rpc_write`, `FileHistory.parts`, then 21:50:21 `changed.check` + `File.read`.
- ℹ️ 21:50 daemon rebuild: `project_chars=417` `new_start=1` `new_end=40`.
- ℹ️ 21:27 client excerpt remains historical: write, invalidate, `FileHistory.parts`, `File.read`, bar `hunks=1`, no source-view highlight.
- ✔️ 21:44 restore rebuild was correct: `new_start=41` `new_end=50` `sum=ac00904d…`.
- ✔️ 21:44:39 `FileDiffPart.apply` matches DB `accepted=-1`. That reject hid the bar at 21:44:44. Disk then read as 2464 bytes.
- ✔️ 21:50:00.066 bar paint is `apply_staged_edits`, before `rpc_write`.
- ✔️ 21:50:00.833 `FileHistory.parts` is the flush parts load. No `File.read` follows until 21:50:21.
- ✔️ 21:50:21 `File.changed.check` then `File.read` with no `FileHistory.parts` and no later bar update is the Window focus reload.
- ✔️ `File.rpc_write` does not refresh client `last_modified`, so the next focus check reports `CHANGED`.
- 💩 The 21:44 “worked, then disappeared” pair can be the restore paint plus the Reject four seconds later.
- 💩 The 21:50 staged highlight can vanish at the 21:50:21 focus `File.read`.
- 💩 `write_real` leaves daemon `DummyFileBuffer.lines` stale. A stale 40-line cache would be about 2464 chars, not 417. The 417-char project text is still unidentified.
- 🚫 Do not treat the 21:44 Reject as the 21:50 tag wipe.
- 🚫 Do not paper over `File.read` with a tag-preserving `replace_text`.
- ✔️ Phase 2 is in [`ollmapp/Window.vala`](../../ollmapp/Window.vala). Focus and banner Refresh call `show_pending_diff` when the open file is pending review.
- ✔️ `ninja -C build` succeeded. `/usr/bin/ollmchat` was installed at 22:19.
- ✔️ 22:21:33 staged paint ran. The user saw source-view green after the write.
- ✔️ 22:22:10 `File.changed.check` then `File.read` with no later bar update matches the old focus reload.
- ✔️ No `pending paint` line appears in the 22:21 client log.
- ⏳ Phase 2 has not been verified on a restarted client.
- ⏳ Daemon `project_chars=500` stays open after Phase 2.
- ℹ️ Gray-band Unapprove after reject is [`docs/bugs/2026-12-23-ISSUE-reject-gray-band-unapprove.md`](2026-12-23-ISSUE-reject-gray-band-unapprove.md).

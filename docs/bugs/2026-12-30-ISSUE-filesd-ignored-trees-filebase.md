# Gitignored trees stay in `filebase` and `load_files_from_db` hydrates them on every cold activate

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 Continue investigating (startup fileserver 100% CPU / not completing).

### Success scenario

- Cold `ProjectManager.rpc_activate_project` for `/home/alan/gitlive/OLLMchat` does not construct tens of thousands of `FileBase` objects under gitignored directories.
- The project tree still shows the ignored folder names (`subprojects`, `build`, `.pixiewood`, …).
- `ProjectFiles` / review / vector index behaviour for real project files does not change.
- No scan path calls `DeleteManager.remove` on those trees (that deletes from disk).

### Current behavior

- What you said
  - Continue investigating after the pending-approvals hang was applied.
- Tool calls
  - None from the app. This is activate + DB load.
- Observable product outcome
  - `Folder.fetch_pending_approvals` now replies in ~80–120 ms.
  - Cold activate still spends ~1.6 s in `load_files_from_db` before it replies.
  - `filebase` still holds the gitignored Meson/`build-*` trees as live rows (`delete_id = 0`, `is_ignored = 0` on the children).

### Codebase observed behavior

- [`ollmfilesd/ProjectManager.vala`](../../ollmfilesd/ProjectManager.vala) yields `load_files_from_db` on the activate RPC when `children.items.size == 0`, then replies, then starts `read_dir`.

```289:297:ollmfilesd/ProjectManager.vala
					if (this.db != null && project.children.items.size == 0) {
						yield project.load_files_from_db();
						project.project_files.update_from(project);
					}
				}
				this.active_project_changed(project);
			}

			request.reply(new OLLMrpc.Response() {
```

- [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `load_children` selects every `delete_id = 0` row under the project path prefix. There is no ignore filter.

```1466:1469:ollmfilesd/Folder.vala
			yield query.select_async("WHERE (" +
				string.joinv(" OR ", path_conds) + ") AND id NOT IN (" +
				string.joinv(", ", seen_ids.to_array()) + ") AND delete_id = 0",
				new_files);
```

- The same file's `read_dir` skips recurse when `child.is_ignored`. [`ollmfilesd/ProjectFiles.vala`](../../ollmfilesd/ProjectFiles.vala) `update_from_recursive` also returns at an ignored folder (keeps the folder, does not index children).
- [`ollmfilesd/FileBase.vala`](../../ollmfilesd/FileBase.vala) `compare` is false when `base_type` differs (`d` vs `fa`). [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `read_dir_update` then calls `delete_manager.remove` on the old row. [`ollmfilesd/DeleteManager.vala`](../../ollmfilesd/DeleteManager.vala) `remove_folder` walks children and `remove_file` calls `gfile.delete_async()`.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmfilesd.debug.log`, daemon started 18:33, first restore 18:50 (cold `children.items.size == 0`).

```text
18:50:41.363069: ProjectManager.vala:288: opening project path=/home/alan/gitlive/OLLMchat
18:50:43.007080: ProjectManager.vala:311: filesystem scan queued path=/home/alan/gitlive/OLLMchat
```

  - Takeaway: ~1.64 s between open and scan queued is `load_files_from_db`. Pending then replies in ~120 ms.

- Source: `files.sqlite` 2026-12-30, live `delete_id = 0` under `/home/alan/gitlive/OLLMchat`.

```text
live rows 53200  (ignored=1: 24, ignored=0: 53176)
  subprojects          44556  (root is_ignored=1, children is_ignored=0)
  build-docs-test       3885
  build-default         1064
  build-android-poc      394
  build-* / dist-*      rest of the ignored-root children
filebase total 113070  delete_id!=0 43032
```

  - Takeaway: git `check-ignore` matches `subprojects/`, `build/`, `.android-sdk`, `.pixiewood`. Only the **root** row is `is_ignored = 1`. Descendants stay live and get loaded.

- Source: same DB, the 2026-09-26 history burst (origin of the pending hang's 42k rows).

```text
2026-09-26 10:15:31  42474 deleted  (d=6338, f=36077, fa=59)
  .android-sdk     23715  (filebase type d id=16683, later live fa id=111244)
  .pixiewood       18029  (filebase type d id=16685, later live d id=111245)
  .android-tools     604  (filebase type d id=16684, later live d id=111246)
```

  - Takeaway: one timestamp, three sibling trees. Soft-deleted `filebase` rows remain. They are **not** the 53k live load (those queries use `delete_id = 0`).

- Source: `~/.cache/ollmchat/ollmfilesd.debug.log`, 2026-12-30 09:56, cold activate after Phase 1+2.

```text
09:56:09.365281: opening project path=/home/alan/gitlive/OLLMchat
09:56:09.982304: load children=2529 ignored_roots=24
09:56:10.010977: filesystem scan queued path=/home/alan/gitlive/OLLMchat
09:56:10.015165: oll_mfilesd_file_base_get_id: assertion 'self != NULL' failed
09:56:10.015192: oll_mfilesd_file_base_saveToDB: assertion 'self != NULL' failed
09:56:10.015207: oll_mfilesd_file_base_get_mime_type: assertion 'self != NULL' failed
09:56:10.015368: Update:   NOT NULL constraint failed: filebase.mime_type
Trace/breakpoint trap (core dumped)
```

  - Takeaway: skip-load worked (~0.6 s, 2529 rows). Scan then aborted on a null `points_to` for ignored `.android-sdk`.

#### Debug code added (remove when complete)

- [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `load_children` after the live select: `GLib.debug("load children=%d ignored_roots=%d", new_files.size, ignored_rows.size)`.
- [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `fetch_children` before the reply: `GLib.debug("children=%d with_counts=%d map=%d path=%s", …)`.
- Remove both when this report is done.

### Proposed fix

- Root cause: a folder can become gitignored after its descendants were already inserted with `is_ignored = 0`. Scan and `ProjectFiles` then skip the folder. `load_files_from_db` still hydrates every live descendant.
- Wrong “fix”: `DeleteManager.remove` on those trees (deletes files on disk). Raising timeouts. Skipping `load_files_from_db`. Adding `is_ignored = 0` alone to the load `WHERE` (the 44k `subprojects` children already have `is_ignored = 0`).
- In-tree pattern: same skip as `read_dir` / `ProjectFiles.update_from_recursive` — keep the ignored folder row, do not load or follow what is under it.
- Edits are **Remove** / **Replace with** / **Add** from the tree. Verify surrounding context before applying.

### ✔️ Phase 1 — do not load descendants of ignored folders

### 1. `ollmfilesd/Folder.vala` — `load_children()`: exclude descendants of ignored folders

**Why:** Cold activate constructs ~53k `FileBase` rows. ~50k of those sit under folders that already have `is_ignored = 1`. `read_dir` and `ProjectFiles.update_from_recursive` already skip those folders. Load must do the same.

**Where:** `load_children` after `path_conds` is built. Part 1 replaces the live `select_async`. Part 2 inserts one `continue` in the second `foreach`.

**Depends on:** none.

##### Part 1 — skip SQL on the live-row select

#### Remove

```vala
			var query = FileBase.query(this.manager.db, this.manager);
			var new_files = new Gee.ArrayList<FileBase>();
			yield query.select_async("WHERE (" +
				string.joinv(" OR ", path_conds) + ") AND id NOT IN (" +
				string.joinv(", ", seen_ids.to_array()) + ") AND delete_id = 0",
				new_files);
```

#### Replace with

Same place in `load_children`. Query ignored rows for the same prefixes first. Exclude `instr(path, ignored + '/') = 1`. Keep the ignored folder row itself. Inline next to existing `path_conds` — no new method.

```vala
			var query = FileBase.query(this.manager.db, this.manager);
			var ignored_rows = new Gee.ArrayList<FileBase>();
			yield query.select_async("WHERE (" +
				string.joinv(" OR ", path_conds) +
				") AND is_ignored = 1 AND delete_id = 0",
				ignored_rows);
			string[] skip_conds = {};
			foreach (var ignored_row in ignored_rows) {
				skip_conds += "instr(path, '" +
					ignored_row.path.replace("'", "''") + "/') != 1";
			}
			var skip_sql = "";
			if (skip_conds.length > 0) {
				skip_sql = " AND " + string.joinv(" AND ", skip_conds);
			}
			var new_files = new Gee.ArrayList<FileBase>();
			yield query.select_async("WHERE (" +
				string.joinv(" OR ", path_conds) + ") AND id NOT IN (" +
				string.joinv(", ", seen_ids.to_array()) +
				") AND delete_id = 0" + skip_sql,
				new_files);
			GLib.debug("load children=%d ignored_roots=%d", new_files.size, ignored_rows.size);
```

##### Part 2 — do not follow ignored aliases

#### Add

Immediately before `if (file_base.target_path == "")` in the second `foreach` of `load_children`. Skip ignored aliases so `next_paths` does not walk a target such as `/home/alan/Android/Sdk`.

```vala
				if (file_base.is_ignored) {
					continue;
				}
```

### ✔️ Phase 2 — persist `is_ignored = 1` on those descendants

### 2. `ollmfilesd/Folder.vala` — `load_children()`: mark descendants ignored in SQLite

**Why:** After Phase 1 the ~50k rows still have `is_ignored = 0`. Any other `delete_id = 0` query without a skip will load them again.

**Where:** `load_children`, immediately after the `ignored_rows` `select_async` from §1 Part 1, before `skip_conds` is built.

**Depends on:** §1 Part 1 (`ignored_rows`).

#### Add

Immediately after the `ignored_rows` `select_async` in `load_children`. `UPDATE` live descendants under each ignored root. No `DELETE`. No `DeleteManager`. No table aliases.

```vala
			foreach (var ignored_row in ignored_rows) {
				this.manager.db.exec(
					"UPDATE filebase SET is_ignored = 1 WHERE delete_id = 0 AND is_ignored = 0 AND instr(path, '" +
					ignored_row.path.replace("'", "''") + "/') = 1");
			}
```

### ✔️ Phase 3 — ignored aliases do not resolve `points_to` on scan

### 3. `ollmfilesd/Folder.vala` — `read_dir_update()`: skip ignored aliases

**Why:** Phase 1 Part 2 does not follow an ignored alias, so `old_item.points_to` stays null. Scan still builds a stub target (`id=0`). `read_dir_update` then copies the null over the stub (`old_item.target_path` matches) and calls `points_to.id` / `saveToDB` / `mime_type`. That is the 09:56 abort. Recurse already skips ignored children. Scan must not resolve their targets either.

**Where:** `read_dir_update`, the `FileAlias` `points_to` block at the start of the method.

**Depends on:** Phase 1 Part 2 (ignored aliases are not followed at load).

#### Replace with

```vala
			if (!new_item.is_ignored &&
					new_item is FileAlias && new_item.points_to_id > -1 &&
					new_item.points_to != null) {
```

### LLM

- ℹ️ Found while finishing [`docs/bugs/2026-12-29-ISSUE-filesd-pending-approvals-cpu.md`](2026-12-29-ISSUE-filesd-pending-approvals-cpu.md). That hang was `pending()` walking deleted history. This is the next activate cost.
- ℹ️ 18:50 cold activate: `opening project` 18:50:41.363 → `filesystem scan queued` 18:50:43.007 (~1.64 s `load_files_from_db`). 19:02 already had children in memory (`opening project rescan already active`) so that 90 ms path is not this bug.
- ℹ️ Live ignored **roots** (24): `.android-sdk` (fa), `.android-tools`, `.buildconfig`, `.git`, `.pixiewood`, `.sqgipkg`, `android/pair-listen-probe/{.gradle,app/build,build,local.properties}`, `build`, `build-agent`, `build-agent-verify`, `build-alan-test`, `build-android-poc`, `build-default`, `build-docs-test`, `build-linux-x86_64`, `build-phase1-v4-enabled`, `build-test`, `build-tests`, `build-v1`, `dist-linux-x86_64`, `subprojects`.
- ℹ️ `git check-ignore -v` matches `.android-sdk`, `.pixiewood`, `.android-tools`, `build/`, `subprojects/`. Nested `subprojects/glib/meson.build` is ignored by the **project** gitignore. Nested checkouts have their own `.git`; if scan ever recursed into `subprojects`, `GitProvider.path_is_ignored` would use that inner repo and would **not** apply `subprojects/`.
- ℹ️ `.gitignore` used `.android-sdk/` (trailing slash) from 2026-06-14 until 2026-10-02 (`50d9a8b2`). That does not ignore a **symlink**. The Sept 26 deleted trees were `base_type = d` (real directories at index time), not aliases. Trailing-slash symlink miss is related history, not the 53k live `subprojects` load.
- ℹ️ 2026-09-26 10:15:31: one scan soft-deleted three sibling trees. `.android-sdk` later came back as `fa` → `/home/alan/Android/Sdk` (Oct 18). `Android/Sdk` itself has one live folder row, not 23k children. `compare()` `d` vs `fa` plus `DeleteManager.remove_folder` is a landmine; do not use it to “clean” ignored trees.
- 🚫 Do not call `DeleteManager.remove` / `gfile.delete_async` to drop these rows. `subprojects` and `.pixiewood` are still on disk (810 MB / 1.5 GB).
- 🚫 Do not `DELETE FROM filebase` in Phase 1. Skip-load is enough to make activate cheap. Phase 2 is persist `is_ignored`.
- 🚫 Do not extract a helper for the skip SQL. Inline next to existing `path_conds` `string[]` / `joinv`.
- 🚫 Do not add `is_ignored = 0` alone to the load `WHERE`. The 44k `subprojects` children already have `is_ignored = 0`; that filter still loads them.
- ✔️ Pending RPC filter is already in tree ([`ollmfilesd/FileWithHistory.vala`](../../ollmfilesd/FileWithHistory.vala) `pending()`). Do not reopen that here.
- ℹ️ Standards for the proposal: `temporary-variables`, `this-prefix`, `reducing-nesting`, `brace-placement`, `defensive-code-null-checks`, `line-length-breaking`, `method-names-new-methods`, `sql-table-aliases`, `building-strings-in-loops`, `arraylist-for-strings`, `debug-warning-statements`, `agent-compliance-gate`.
- ✔️ Applied Phase 1 skip-load, Phase 2 descendant `UPDATE`, and Phase 3 ignored-alias scan skip.
- ✔️ 09:56 cold activate with skip: `load children=2529 ignored_roots=24`, then scan queued, then crash. `.android-sdk` is ignored `fa` → `/home/alan/Android/Sdk`. Phase 1 Part 2 left `old_item.points_to` null. `read_dir_update` copied that null over the scan stub and dereferenced it.

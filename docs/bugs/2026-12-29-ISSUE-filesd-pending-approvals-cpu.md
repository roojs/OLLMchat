# File daemon pegs CPU on startup and never finishes `Folder.fetch_pending_approvals`

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 We are getting startup issues with the fileserver taking 100% CPU and not completing on ollmchat.
- 🔷 Can we test and see what's going on.
- 🔷 Ok carry on writing up the issue.

### Success scenario

- Restoring Agent Π on `/home/alan/gitlive/OLLMchat` replies to `Folder.fetch_pending_approvals` well under the 120 s client timeout.
- `ollmfilesd` does not sit at 100% CPU for minutes after `scan_start`.
- The review list is the files with `is_need_approval = 1`, not tens of thousands of stale history rows.
- Later incremental refreshes (`since_id` > 0) still get leave-queue deltas.
- `Folder.fetch_dir` / `fetch_files` / `fetch_children` after activate are not starved behind this RPC.

### Current behavior

- What you said
  - Startup issues with the fileserver taking 100% CPU and not completing.
- Tool calls
  - None. This is startup, before chat.
- Observable product outcome
  - Opening the last project sends `ProjectManager.rpc_activate_project`, then `Folder.fetch_pending_approvals`.
  - `ollmfilesd` pegs one core and does not reply.
  - The client either waits until the socket is killed, or times the call out at 120 s.
  - Later file-tree RPCs then time out as well because the daemon is still in that call.

### Codebase observed behavior

- [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala) `activate_project` waits for `rpc_activate_project`, then always `review_files.refresh()` on a project open.

```316:319:libocfiles/ProjectManager.vala
			if (pending && project != null && project.is_project) {
				this.review_files.clear();
				yield this.review_files.refresh();
			}
```

- [`libocfiles/ReviewFiles.vala`](../../libocfiles/ReviewFiles.vala) first fetch uses `since_marker = 0` (full replay). `reviewed != 0` rows are drop-from-queue deltas. On replay the map is already empty, so those rows are skipped.

```118:152:libocfiles/ReviewFiles.vala
				var replay = this.since_marker == 0;
				…
				if (replay) {
					… this.items.clear();
					this.file_map.clear();
				}
				foreach (var file in files) {
					if (file.reviewed != 0) {
						if (!this.file_map.has_key(file.path)) {
							continue;
						}
```

- [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `fetch_pending_approvals` is a **sync** RPC. It runs `FileWithHistory.pending()` to completion on the daemon main thread, then replies.
- [`ollmfilesd/FileWithHistory.vala`](../../ollmfilesd/FileWithHistory.vala) `pending()` does two full-history passes **before** the list the UI wants:
  - Heal: `SELECT` every `reviewed = 0` row in the project, then per unique `filebase_id` a chain query, backup `query_info`/`read`, `SELECT MAX(id)`, and possible updates.
  - A `change_type == "deleted"` head is treated as missing **without** checking disk, so every deleted pending row enters that inner work.
  - List: SQL with three correlated subqueries. With `since_id = 0`, `id > 0 OR since_id > 0` matches almost the whole table. The `reviewed != 0 AND is_need_approval = 0` branch is the leave-queue delta and is included on that full replay.

```81:85:ollmfilesd/FileWithHistory.vala
			GLib.debug("start since_id=%lld path=%s", since_id, project.path);
			var pending_rows = new Gee.ArrayList<FileHistory>();
			FileHistory.query(manager.db).select(
				"WHERE reviewed = 0" + root_scope + " ORDER BY id DESC",
				pending_rows);
```

```93:106:ollmfilesd/FileWithHistory.vala
				var missing = head.change_type == "deleted";
				if (!missing) {
					try {
						var disk_info = GLib.File.new_for_path(head.path).query_info(
							…
						missing = disk_info.get_file_type() != GLib.FileType.REGULAR;
					} catch (GLib.Error e) {
						missing = true;
					}
				}
				if (!missing) {
					continue;
				}
```

```237:261:ollmfilesd/FileWithHistory.vala
	(
		file_history.id > """ + since_id.to_string() + """
		OR
		file_history.since_id > """ + since_id.to_string() + """
	)""" + root_scope + """
	…
		(
			file_history.reviewed != 0
			AND
			COALESCE(filebase.is_need_approval, 0) = 0
		)
		OR
		(
			file_history.reviewed = 0
			AND
			filebase.is_need_approval = 1
		)
```

- [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `call_timeout_seconds` default is **120**.
- [`ollmfilesd/ProjectManager.vala`](../../ollmfilesd/ProjectManager.vala) `activate_project` replies **before** `read_dir`. `fetch_pending_approvals` does not: the UI waits on the heal + list.
- `file_history` has **no** indexes (`sqlite_master` only has `vector_metadata` indexes).

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, user launch 2026-12-29 16:48, project `/home/alan/gitlive/OLLMchat`. Daemon then SIGKILL.

```text
16:48:32.129021: SocketSessionBase.vala:339: id=8 method=Folder.fetch_pending_approvals
16:48:32.138465: Session.vala:461: notification method=event.filesystem.scan_end object_type=Project
16:50:10.229022: SocketSessionBase.vala:386: socket closed … pending=3 hup=true
16:50:10.229222: Session.vala:323: disconnect abort Folder.fetch_pending_approvals id=8
```

  - Takeaway: scan finished; pending never replied (~98 s) until the daemon was killed.

- Source: `journalctl --user -u ollmfilesd` for that unit.

```text
Dec 29 16:50:10 ollmfilesd.service: Main process exited, code=killed, status=9/KILL
Dec 29 16:50:10 ollmfilesd.service: Consumed 1min 41.963s CPU time, 207.1M memory peak.
```

- Source: `~/.local/share/ollmchat/files.sqlite` during the 17:11 hang (before heal finished).

```text
file_history rows=43316
reviewed=0: 43057 (deleted 42989, modified 47, added 21)
reviewed=1: 259
filebase is_need_approval=1: 13
OLLMchat reviewed=0 history: 42874 rows / 42864 filebase_ids
deleted pending paths: ~26k still exist on disk, ~16k missing
```

  - Takeaway: the review UI cares about **13** files. The RPC was walking **~43k** unreviewed history rows, almost all `deleted`.

- Source: gdb-parented `/usr/bin/ollmfilesd --debug` + `/usr/bin/ollmchat --debug`, 2026-12-29 17:11. CPU samples in `/tmp/ollm-startup-repro/cpu-samples.txt`.

```text
t=13.5s daemon_cpu=100.0
… held ~100% through t=100.6s
pending still outstanding after 100s
```

```text
17:11:18.194338: ProjectManager.vala:311: filesystem scan queued path=/home/alan/gitlive/OLLMchat
17:11:18.245817: Connection.vala:415: recv id=4 method=Folder.fetch_pending_approvals
(no further filesd lines)
```

  - Takeaway: CPU is in `pending()`, not in `read_dir`. The main thread never returns to the scan idle.

- Source: same logs after debug lines in `pending()` / `fetch_pending_approvals`, launch 18:10. Heal had already marked ~42900 deleted rows `reviewed = 1`.

```text
18:10:01.868862: Folder.vala:511: path=/home/alan/gitlive/OLLMchat since_id=0
18:10:01.872523: FileWithHistory.vala:86: reviewed=0 rows=8
18:10:01.874998: FileWithHistory.vala:186: cleanup unique=8
18:13:50.968046: FileWithHistory.vala:273: list rows=36471
18:13:51.621438: Folder.vala:530: reply rows=512 marker=43418
```

```text
18:12:01.858733: Session.vala:379: call timed out Folder.fetch_pending_approvals id=4 after 120 s
18:12:04.817272: Session.vala:379: call timed out Folder.fetch_dir id=5 after 120 s
18:13:51.649002: Session.vala:440: unexpected response id 4
```

  - Takeaway: with heal cheap, the **list query** is the hang (~3 m 49 s, 36471 SQL rows). Client already aborted at 120 s. `check_path_ignored` then dropped the payload to 512, still not the 13 pending files.
  - A later `COUNT(*)` of that same JOIN without the correlated subqueries is **0.02 s / 36705 rows**. Cost is mapping three subqueries per history row in Vala, not SQLite counting.

- Source: after apply, `build/ollmfilesd/ollmfilesd --debug` (started 18:33) + ollmchat restore of `/home/alan/gitlive/OLLMchat` at 18:50:40.

```text
18:50:43.013925: SocketSessionBase.vala:339: id=4 method=Folder.fetch_pending_approvals
18:50:43.137220: Session.vala:449: replied id=4
18:50:43.137401: ReviewBar.vala:2265: review queue files=1 visible=true
18:50:43.304929: SocketSessionBase.vala:339: id=8 method=Folder.fetch_pending_approvals
18:50:43.349047: Session.vala:449: replied id=8
```

```text
18:50:43.040426: Folder.vala:511: path=/home/alan/gitlive/OLLMchat since_id=0
18:50:43.054700: FileWithHistory.vala:88: reviewed=0 rows=8
18:50:43.057632: FileWithHistory.vala:188: cleanup unique=8
18:50:43.136354: FileWithHistory.vala:288: list rows=8
18:50:43.136620: Folder.vala:530: reply rows=6 marker=43418
18:50:43.305220: Folder.vala:511: path=/home/alan/gitlive/OLLMchat since_id=43418
18:50:43.348504: FileWithHistory.vala:288: list rows=1
18:50:43.348732: Folder.vala:530: reply rows=1 marker=43418
```

  - Takeaway: first pending replies in ~120 ms (6 rows). Incremental `since_id=43418` replies in ~45 ms (1 row). Scan continues. Daemon CPU ~0.3% after 20 min. No 120 s timeout.

- Source: `files.sqlite` 2026-12-30, origin of the ~42k `deleted` history rows.

```text
2026-09-26 10:15:31  42474 deleted
  /home/alan/gitlive/OLLMchat/.android-sdk   23715
  /home/alan/gitlive/OLLMchat/.pixiewood/…   ~18000
.gitignore already lists .android-sdk, .android-tools, .pixiewood
filebase under those prefixes: 42471 rows, almost all delete_id != 0
live delete_id=0 under the whole project: 53200 (subprojects 44556, build-* thousands)
```

  - Takeaway: the 42k history rows are one 2026-09-26 soft-delete of those trees. They are not live `filebase`. The remaining activate cost is hydrating **live** gitignored descendants (`subprojects` / `build-*`). That is [`docs/bugs/2026-12-30-ISSUE-filesd-ignored-trees-filebase.md`](2026-12-30-ISSUE-filesd-ignored-trees-filebase.md).

#### Debug code added (remove when complete)

None left. Temporary `GLib.debug()` in `pending()` / `fetch_pending_approvals` was removed after the 18:50 / 19:02 verify runs.

### Proposed fix

- Root cause: `pending()` treats **all** project `file_history` as work on the startup RPC.
  - Heal walks every `reviewed = 0` row (tens of thousands of stale `deleted` rows that are not `is_need_approval`).
  - Full replay (`since_id = 0`) also returns every `reviewed != 0` leave-queue row. After heal pokes `since_id`, that is ~36k rows the client **throws away** because replay already cleared the map.
- Wrong “fix”: raise the 120 s timeout, skip pending on startup, or add indexes so the 36k-row query is merely faster. The client does not want those rows.
- In-tree pattern: `activate_project` replies before the heavy walk. This RPC should return the **current** pending set on `since_id = 0`, and only walk files the review list actually owns.

### ✔️ 1. `ollmfilesd/FileWithHistory.vala` — `pending()`: heal only `is_need_approval` files

Restrict the heal `SELECT` to filebase rows the review UI can show. Do not load every `reviewed = 0` history row in the project.

#### Remove

```vala
			FileHistory.query(manager.db).select(
				"WHERE reviewed = 0" + root_scope + " ORDER BY id DESC",
				pending_rows);
```

#### Replace with

Heal `SELECT` in `pending()`, same call. Limit to `filebase.is_need_approval = 1`.

```vala
			FileHistory.query(manager.db).select(
				"WHERE reviewed = 0" +
				" AND filebase_id IN (SELECT id FROM filebase WHERE is_need_approval = 1)" +
				root_scope + " ORDER BY id DESC",
				pending_rows);
```

### ✔️ 2. `ollmfilesd/FileWithHistory.vala` — `pending()`: `since_id = 0` list is current pending only

On full replay, drop the `reviewed != 0` leave-queue branch. Incremental fetches (`since_id > 0`) keep both branches.

#### Remove

The `AND ( (reviewed != 0 …) OR (reviewed = 0 …) )` fragment inside `q` in `pending()`:

```vala
	AND
	(
		(
			file_history.reviewed != 0
			AND
			COALESCE(filebase.is_need_approval, 0) = 0
		)
		OR
		(
			file_history.reviewed = 0
			AND
			filebase.is_need_approval = 1
		)
	)
```

#### Replace with

Same place in `q`. Default string is the incremental filter. When `since_id == 0`, only current pending.

```vala
	AND
	(
		file_history.reviewed = 0
		AND
		filebase.is_need_approval = 1
	)
```

#### Add

Immediately before `var q = """` in `pending()`: if `since_id > 0`, use the current two-branch filter as the `AND (` … `)` body instead of the current-pending-only fragment. Inline in `pending()` — no new method. Build that fragment in a `var` and concatenate it into `q` next to `root_scope`.

```vala
			var delta = """
	AND
	(
		file_history.reviewed = 0
		AND
		filebase.is_need_approval = 1
	)
""";
			if (since_id > 0) {
				delta = """
	AND
	(
		(
			file_history.reviewed != 0
			AND
			COALESCE(filebase.is_need_approval, 0) = 0
		)
		OR
		(
			file_history.reviewed = 0
			AND
			filebase.is_need_approval = 1
		)
	)
""";
			}
```

Then `q` uses `""" + root_scope + delta + """` in place of `""" + root_scope + """` plus the removed `AND (` block.

### LLM

- ℹ️ Repro: restore window project `/home/alan/gitlive/OLLMchat`, Agent Π, `ollmchat --debug` against systemd or `OLLMFILESD_DAEMON=1 /usr/bin/ollmfilesd --debug`.
- ℹ️ First hang 16:48 was the user’s launch. 17:11 was gdb + CPU sampling under `/tmp/ollm-startup-repro/`. 18:10 was after heal had flipped ~42900 `deleted` rows to `reviewed = 1`.
- ℹ️ Two hotspots, same method: **heal** while `reviewed = 0` is huge; **list query** once those rows are `reviewed = 1` and `since_id` was poked.
- ℹ️ `activate_project` already replies before scan. This bug is the **next** sync RPC on the same connection.
- 🚫 Do not “fix” by skipping `review_files.refresh()` on restore. That hides the queue.
- 🚫 Do not add `file_history` indexes as the first change. A 0.02 s `COUNT(*)` of 36k rows is not the product bug; returning those rows is.
- 🚫 Do not extract a helper for the SQL fragment.
- ✔️ Applied heal `SELECT` restriction and `since_id = 0` list filter in `FileWithHistory.pending()`.
- ✔️ 18:50 restore: pending id=4 replied in ~120 ms (`list rows=8` / `reply rows=6`); id=8 incremental `since_id=43418` `list rows=1`. Review bar `files=1`. Daemon not at 100% CPU.
- ✔️ 19:02 restore: same path, ~73 ms / 8 list rows / 6 reply rows. No timeout.
- ✔️ SQLite check 2026-12-30: new `since_id=0` filter counts **8** rows in 0.011 s; old leave-queue filter still **36472**.
- ✔️ Removed temporary `GLib.debug()` from `FileWithHistory.pending` and `Folder.fetch_pending_approvals`. Rebuilt `build/ollmfilesd/ollmfilesd`.
- ℹ️ Live DB after heal: `file_history` 43342, `reviewed=0` 190, `is_need_approval=1` 13.
- ℹ️ Window config was set to Agent Π + OLLMchat for the 17:11/18:10 repro (`088c4db4-9d69-4623-b227-48f728253790`). Original backup: `/tmp/ollm-startup-repro/config.2.json.before` (Chatter, empty project).
- ℹ️ Related: [`docs/bugs/done/2026-07-07-FIXED-ollmfilesd-second-startup-rpc-blocked.md`](done/2026-07-07-FIXED-ollmfilesd-second-startup-rpc-blocked.md) (scan blocking RPC). This is pending blocking RPC, not scan.
- ℹ️ Standards read for the proposal Vala: `temporary-variables`, `this-prefix`, `reducing-nesting`, `brace-placement`, `defensive-code-null-checks`, `line-length-breaking`, `method-names-new-methods`, `sql-table-aliases`, `debug-warning-statements`, `agent-compliance-gate`.
- ⏳ User confirm review queue looks right on restore → promote **✅** and move to `docs/bugs/done/`.
- ℹ️ Running daemon PID 3336532 is still the pre-remove-debug build binary; restart it (or install) to pick up the debug-stripped rebuild.
- ℹ️ 2026-12-30: `file_history.deleted` burst is **42474 rows at 2026-09-26 10:15:31**, almost all `.android-sdk` and `.pixiewood`. Those `filebase` rows are `delete_id != 0`. Follow-up (live ignored **children** still loaded on activate): [`docs/bugs/2026-12-30-ISSUE-filesd-ignored-trees-filebase.md`](2026-12-30-ISSUE-filesd-ignored-trees-filebase.md).
- ℹ️ `/usr/bin/ollmfilesd` (19:02) and `build/ollmfilesd/ollmfilesd` (09:18) both contain the heal `IN (SELECT … is_need_approval = 1)` string. systemd `ollmfilesd` is **inactive**; the live process is the 18:33 build daemon.

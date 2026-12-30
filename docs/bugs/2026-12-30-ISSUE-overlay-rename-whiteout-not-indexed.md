# Overlay apply drops a sandbox rename because the source path is treated as unindexed

**Status:** ⏳

### User decisions required

None.

### User reported

- 🔷 The LLM failed with the overlay problem.
- 🔷 It attempted a perfectly valid operation and we failed because we were blocking or we didn't handle it correctly.

### Success scenario

- A sandbox `git mv` of a tracked project file moves that file on the live tree.
- The old path is gone. The new path has the same bytes.
- A later sandbox `git mv` of that new path also lands on the live tree.
- `read` of the destination path succeeds after the rename.
- Git index and disk agree: the live tree is not left with a staged rename whose destination file is missing.

### Current behavior

- What you said
  - Close the Android experience bug as out of date.
  - After that session, the overlay apply of the rename had failed.
- Tool calls
  - `read` `/home/alan/gitlive/OLLMchat/docs/bugs/2026-07-20-user-experience.md`
  - `bash` `git mv docs/bugs/2026-07-20-user-experience.md docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md && ls docs/bugs/done/2026-07-20*`
  - `read` `/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md` lines 1–10
  - `bash` `git mv docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md.bak -f`
  - `bash` `git mv docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md.bak docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md -f && ls docs/bugs/done/2026-07-20*`
  - `read` `/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md` lines 100–127
- Observable product outcome
  - Each sandbox `git mv` exited 0 and `ls` inside the overlay saw the destination.
  - After the first `git mv`, `read` of the new path succeeded.
  - After the move to `.bak` and back, `read` of the restored path failed.
  - The live tree kept `docs/bugs/2026-07-20-user-experience.md`.
  - `docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md` was missing on disk.
- Verbatim session text
  - First `git mv` reply:

```text
docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md
Exit code: 0
```

  - Failed `read` reply:

```text
ERROR: File not found or is not a regular file: /home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md
```

### Codebase observed behavior

- [`ollmfilesd/FileVerification.vala`](../../ollmfilesd/FileVerification.vala) `has_file` returns `UNKNOWN` when `file_cache` has no key. It does not look at `project_files` or `delete_id`.

```57:64:ollmfilesd/FileVerification.vala
		public override async GLib.FileType has_file(string real_path) throws GLib.Error
		{
			if (this.project == null) {
				return GLib.FileType.UNKNOWN;
			}
			if (!this.manager.file_cache.has_key(real_path)) {
				return GLib.FileType.UNKNOWN;
			}
```

- [`liboctools/FileVerification.vala`](../../liboctools/FileVerification.vala) `has_file` fills a cache miss with `Folder.fetch_file` before deciding `UNKNOWN`.

```51:56:liboctools/FileVerification.vala
			if (!this.manager.file_cache.has_key(real_path)) {
				yield this.project.fetch_file(real_path);
			}
			if (!this.manager.file_cache.has_key(real_path)) {
				return GLib.FileType.UNKNOWN;
			}
```

- [`libocbwrap/Scan.vala`](../../libocbwrap/Scan.vala) `handle_file` applies a whiteout only when `has_file` is not `UNKNOWN`. Otherwise it warns and leaves the live path.

```162:176:libocbwrap/Scan.vala
			if (this.is_whiteout(overlay_path)) {
				if (indexed != GLib.FileType.UNKNOWN) {
					yield this.verification.removed(
						indexed,
						real_path,
						overlay_path
					);
					return;
				}
				GLib.warning(
					"Whiteout detected but path not indexed: overlay=%s real=%s",
					overlay_path,
					real_path
				);
				return;
			}
```

- [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `load_files_from_db` builds the folder tree and `project_files`. [`ollmfilesd/FileBase.vala`](../../ollmfilesd/FileBase.vala) `saveToDB` puts a path in `file_cache` on insert. A cold `load children=2529` does not insert those already-stored rows.
- [`ollmfilesd/ProjectManager.vala`](../../ollmfilesd/ProjectManager.vala) `get_file_from_active_project` looks up `project_files.child_map`. Overlay `removed` already falls back to that lookup. Overlay `has_file` does not.
- [`ollmfilesd/DeleteManager.vala`](../../ollmfilesd/DeleteManager.vala) `remove_file` sets `delete_id` and leaves the path in `file_cache`. [`ollmfilesd/FileVerification.vala`](../../ollmfilesd/FileVerification.vala) `has_file` then still reports that deleted path as a regular file.
- [`ollmfilesd/FileVerification.vala`](../../ollmfilesd/FileVerification.vala) `modified` backs up the live path before writing. [`ollmfilesd/FileHistory.vala`](../../ollmfilesd/FileHistory.vala) `create_backup` copies that live path and throws if it is missing.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmfilesd.debug.log`, daemon started 10:06:56 with `--debug`, cold activate of `/home/alan/gitlive/OLLMchat`.

```text
10:07:00.356585: Folder.vala:1506: load children=2529 ignored_roots=24
```

  - Takeaway: the project index was loaded from DB before the chat ran.

- Source: same daemon log, first sandbox `git mv` at 10:09:21.

```text
10:09:21.935981: Bubble.vala:385: running command: … git mv docs/bugs/2026-07-20-user-experience.md docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md && ls docs/bugs/done/2026-07-20*
10:09:22.005857: Scan.vala:171: Whiteout detected but path not indexed: overlay=/home/alan/.cache/ollmchat/overlay-20261230-100921/upper/overlay1/docs/bugs/2026-07-20-user-experience.md real=/home/alan/gitlive/OLLMchat/docs/bugs/2026-07-20-user-experience.md
10:09:22.016514: FileBuffer.vala:402: disk write path=/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md bytes=8861
```

  - Takeaway: overlay apply created the destination and skipped deleting the source.

- Source: same daemon log, `git mv` of the new path to `.bak` at 10:09:34.

```text
10:09:34.397293: FileBuffer.vala:402: disk write path=/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md.bak bytes=8861
```

  - Takeaway: the destination created by the first apply was indexed, so this later rename could write the `.bak` path. `file_history` row 43422 records the CLOSED path as deleted at 10:09:34.

- Source: same daemon log, `git mv` of `.bak` back to the CLOSED path at 10:09:41.

```text
10:09:42.039975: FileHistory.vala:300: FileHistory.create_backup: Failed to create backup for /home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md: Error when getting information for file “/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md”: No such file or directory
10:09:42.040025: FileVerification.vala:271: overlay modified file /home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md: Error when getting information for file “/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md”: No such file or directory
```

  - Takeaway: apply treated the missing CLOSED path as a modify, then aborted because the live file was already gone.

- Source: `files.sqlite` after the session.

```text
113098|/home/alan/gitlive/OLLMchat/docs/bugs/2026-07-20-user-experience.md|0|0||0
113278|/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md|43422|1|deleted|0
113280|/home/alan/gitlive/OLLMchat/docs/bugs/done/2026-07-20-CLOSED-android-user-experience.md.bak|43424|1|deleted|0
```

  - Takeaway: the original row stayed live. Both overlay destinations ended deleted.

#### Debug code added (remove when complete)

- None. The existing `--debug` daemon log already records the whiteout skip and the modify critical.

### Proposed fix

- Root cause: daemon overlay `has_file` only trusts `file_cache`.
  - Cold `load_files_from_db` indexes existing files in `project_files.all_files`.
  - Those loaded rows are not inserted into `file_cache`.
  - A whiteout of a loaded file is treated as unindexed and skipped.
  - The destination is still written.
  - A later delete of that new path stays in `file_cache` with `delete_id` set.
  - Restoring the same path is then applied as `modified` against a missing live file.
- Wrong “fix”
  - Block `git mv` in the sandbox.
  - Skip overlay apply of `.git`.
  - Recreate the missing file in `modified` without fixing `has_file`.
- In-tree pattern
  - Client [`liboctools/FileVerification.vala`](../../liboctools/FileVerification.vala) `has_file` resolves a cache miss before returning `UNKNOWN`.
  - [`ollmfilesd/ProjectFiles.vala`](../../ollmfilesd/ProjectFiles.vala) `all_files` already holds files, folders, and aliases for the active project.
  - Cold load fills `all_files` with `project_files.update_from` after `load_files_from_db`.
- Edits are **Remove** / **Replace with** / **Add** from the tree. Verify surrounding context before applying.

### Phase 1 — daemon `has_file` uses the project index

### 1. `ollmfilesd/FileVerification.vala` — `has_file`: resolve loaded and deleted paths

**Why:**
- Scan decides whiteout vs create vs modify from this result.
- A loaded file missing from `file_cache` must still count as indexed.
- A row with `delete_id != 0` must not count as a live regular file.
- `remove_file` sets `delete_id` and leaves the path in `file_cache` until cleanup.

**Where:** `has_file`, immediately after the `this.project == null` return, through `return GLib.FileType.REGULAR`.

**Depends on:** none.

#### Remove

```vala
			if (!this.manager.file_cache.has_key(real_path)) {
				return GLib.FileType.UNKNOWN;
			}
			var item = this.manager.file_cache.get(real_path);
			if (item.base_type == "d") {
				return GLib.FileType.DIRECTORY;
			}
			if (item.base_type == "fa") {
				return GLib.FileType.SYMBOLIC_LINK;
			}
			return GLib.FileType.REGULAR;
```

#### Replace with

Use a live `file_cache` row when present. Otherwise use `project_files.all_files`. A missing key or `delete_id != 0` is `UNKNOWN`.

```vala
			if (this.manager.file_cache.has_key(real_path)) {
				var item = this.manager.file_cache.get(real_path);
				if (item.delete_id == 0) {
					if (item.base_type == "d") {
						return GLib.FileType.DIRECTORY;
					}
					if (item.base_type == "fa") {
						return GLib.FileType.SYMBOLIC_LINK;
					}
					return GLib.FileType.REGULAR;
				}
			}
			if (!this.project.project_files.all_files.has_key(real_path)) {
				return GLib.FileType.UNKNOWN;
			}
			var indexed = this.project.project_files.all_files.get(real_path);
			if (indexed.delete_id != 0) {
				return GLib.FileType.UNKNOWN;
			}
			if (indexed.base_type == "d") {
				return GLib.FileType.DIRECTORY;
			}
			if (indexed.base_type == "fa") {
				return GLib.FileType.SYMBOLIC_LINK;
			}
			return GLib.FileType.REGULAR;
```

### LLM

- ℹ️ Session: `~/.local/share/ollmchat/history/2026/12/30/10-07-56.json`. Agent Pi, `deepseek/deepseek-v4.1-flash`. User asked to close [`docs/bugs/2026-07-20-user-experience.md`](2026-07-20-user-experience.md). Session stopped at 10:09:49.
- ℹ️ Client log: `~/.cache/ollmchat/ollmchat.debug.log`. Daemon log: `~/.cache/ollmchat/ollmfilesd.debug.log`.
- ℹ️ Earlier tools in that session were `read`, `LS`, and `bash` inspection. They did not change the tree. The overlay failure starts at the first `git mv`.
- ℹ️ The first apply also wrote `.git/index` (`bytes=252410`). Live index after the session is a valid `DIRC` file. That write is why git later showed a staged rename. It is not the missing-file cause.
- ℹ️ DummyFileBuffer reload of `.git/index` logged `disk_chars=4`. Separate from this rename apply. Do not fold the Oct 28 index-truncation report into this one unless a later run shows the live index truncated again.
- ℹ️ `file_history` 43420 marked the CLOSED path deleted at 10:09:22, same second as the first apply. `read` of that path still succeeded at 10:09:32, so the live file was present then. The confirmed disk miss is the 10:09:42 modify.
- ℹ️ Review queue went from 1 file to 2 after the first apply, then 3 after the `.bak` apply. Those pending rows are the overlay destinations, not a user reject during the run.
- ℹ️ Related: [`docs/bugs/2026-10-28-sandbox-git-status-truncates-index.md`](2026-10-28-sandbox-git-status-truncates-index.md) is overlay publish of `.git/index`. This report is rename whiteout / `has_file`.
- ℹ️ Related: [`docs/bugs/2026-12-30-ISSUE-filesd-ignored-trees-filebase.md`](2026-12-30-ISSUE-filesd-ignored-trees-filebase.md) skip-load leaves ignored trees out of the in-memory index. `.git` is an ignored root. This repro path is `docs/bugs/…`, which skip-load still loads (`load children=2529`).
- 🚫 Do not treat the sandbox `git mv` as invalid. Overlay `ls` saw the destination. The live apply is what dropped the rename.
- 🚫 Do not add a helper for the `has_file` lookup. Inline it in `has_file`.
- 🚫 Do not populate `file_cache` for every `load_files_from_db` row as the first fix. `has_file` should use the same project index the rest of the daemon already uses.
- ⏳ After apply: rebuild `ollmfilesd`, restart it, repeat a sandbox `git mv` of a tracked file under `docs/bugs/`, then `read` the destination. Confirm the source is gone and the daemon log has no `Whiteout detected but path not indexed` for that source.
- ℹ️ Standards for the proposal: `temporary-variables`, `this-prefix`, `reducing-nesting`, `brace-placement`, `defensive-code-null-checks`, `avoiding-nullable-types`, `line-length-breaking`, `method-names-new-methods`, `gee-hashmap-access`, `glib-namespace-prefix`, `agent-compliance-gate`.
- ℹ️ Proposed fix now uses one **Remove** / **Replace with** pair for the `has_file` body. No whole-method paste. No helper. Lookup stays inline.

# Desktop file nav shows only the project folder

**Status:** ✔️

### User decisions required

None.

### User reported

- 🔷 Currently loading a llama chat on the file navigation tree on desktop it just says the top level directory none of the tree items are displaying.

### Success scenario

- Opening `/home/alan/gitlive/OLLMchat` on desktop shows the project row and its child folders (`docs`, `ollmfilesd`, `liboccoder`, …).
- The project row stays open with no expander (same as today).
- Ghost hide-empty still leaves out gitignored and empty folders.

### Current behavior

- What you said
  - Currently loading a llama chat on the file navigation tree on desktop it just says the top level directory none of the tree items are displaying.
- Tool calls
  - None from the app for the tree. Startup RPC only.
- Observable product outcome
  - File nav shows the project path as one row.
  - No child folder rows.
  - Clicking the project still loads a file list (`Folder.fetch_dir` / `Folder.fetch_files`).

### Codebase observed behavior

- [`liboccoder/Folder/Tree.vala`](../../liboccoder/Folder/Tree.vala) binds the project row with `hide_expander = true`. It expands only when `!this.folders.loading`. The project has no expander, so a missed expand cannot be opened by click.

```329:331:liboccoder/Folder/Tree.vala
				if (folder.is_project && !this.folders.loading && !tree_row.expanded) {
					tree_row.expanded = true;
				}
```

- [`liboccoder/Folder/TreeStore.vala`](../../liboccoder/Folder/TreeStore.vala) `load` sets `loading = true`, appends the project row (GTK binds it), yields an idle, then `Folder.fetch_children`. Bind therefore runs while `loading` is true and skips expand.
- [`liboccoder/Folder/Tree.vala`](../../liboccoder/Folder/Tree.vala) `notify["loading"]` when the fetch finishes sets spinner off and `tree_view.opacity = 1`. It does not expand the project row. Topic 6 of [`docs/bugs/done/2026-11-21-FIXED-desktop-startup-hang-after-file-nav.md`](../done/2026-11-21-FIXED-desktop-startup-hang-after-file-nav.md) used to expand after fetch; that idle walk was removed and left only the bind guard.
- [`liboccoder/Folder/Tree.vala`](../../liboccoder/Folder/Tree.vala) ghost `hiding` drops a non-project row when `file_count == 0 && folder_count == 0`. That is a second way to show only the project. Skip-SQL on ignored trees still leaves 39 top-level folders with non-zero counts in `files.sqlite`.

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log`, 2026-12-30 09:36, `/usr/bin/ollmchat` installed that minute. Daemon was the 15h process (pre skip-SQL).

```text
09:36:34.964866: id=3 method=ProjectManager.rpc_activate_project
09:36:34.965429: replied id=3
09:36:35.182128: notification method=event.filesystem.scan_end
09:36:35.237724: id=7 method=Folder.fetch_children
09:36:35.301219: replied id=7
09:36:38.738137: id=11 method=Folder.fetch_dir
09:36:38.754670: id=12 method=Folder.fetch_files
```

  - Takeaway: activate replied in 1 ms (project already in memory). One `fetch_children` (~63 ms) after `scan_end`. Later `fetch_dir` is a click on the project row. No second tree fetch. No `children=` line (old daemon).

- Source: `files.sqlite` skip-SQL simulation for live rows under `/home/alan/gitlive/OLLMchat`.

```text
new_files 2529  folders 247  top-level folders 49
top-level unignored with counts: docs, ollmfilesd, liboccoder, … (39 nonzero)
```

  - Takeaway: a cold load after the ignored-tree skip still has folders the ghost would show. An empty visible tree is not “skip SQL returned nothing”.

#### Debug code added (remove when complete)

- [`ollmfilesd/Folder.vala`](../../ollmfilesd/Folder.vala) `fetch_children` before the reply: `GLib.debug("children=%d with_counts=%d map=%d path=%s", …)`.
- [`liboccoder/Folder/Tree.vala`](../../liboccoder/Folder/Tree.vala) when `loading` becomes false: `GLib.debug("tree n=%u expanded=%s", …)`.
- Run the rebuilt desktop binary with `--debug`. Remove both when this report is done.

### Proposed fix

- Root cause: the project row is bound while `TreeStore.loading` is true. Bind skips expand. `loading=false` never expands. The project has no expander, so the child segment stays closed and the UI shows only the top-level directory.
- Wrong “fix”: return the expander on the project row. Disable hide-empty. Reload the tree on every `scan_end` (hang history).
- In-tree pattern: Topic 6 of the 2026-11-21 startup hang — expand the **project row only** after the fetch. Keep bind expand so a later bind still opens it. Empty child models while loading stay list models (2026-11-02), not `null`.

### ✔️ Phase 1 — expand the project row after fetch

### 1. `liboccoder/Folder/Tree.vala` — bind: open the project even while loading

**Why:** The first bind happens when `load` appends the project, before `fetch_children`. The `!loading` guard skips that expand and GTK does not bind again.

**Where:** `tree_factory.bind`, the `is_project` expand.

**Depends on:** none.

#### Replace with

```vala
				if (folder.is_project && !tree_row.expanded) {
					tree_row.expanded = true;
				}
```

### 2. `liboccoder/Folder/Tree.vala` — `loading` false: expand row 0

**Why:** Bind may not have run while opacity is 0. Topic 6 opened the project when the fetch finished. That is the event the old guard was waiting for.

**Where:** `this.folders.notify["loading"]`, after `tree_view.opacity = 1`.

**Depends on:** none.

#### Add

```vala
				var model = (Gtk.TreeListModel) this.tree_selection.model;
				if (model.get_n_items() > 0) {
					var row = model.get_row(0);
					if (!row.expanded) {
						row.expanded = true;
					}
					GLib.debug("tree n=%u expanded=%s",
						model.get_n_items(), row.expanded.to_string());
				}
```

### 3. `ollmfilesd/Folder.vala` — `fetch_children` count log

**Why:** Confirm the daemon sent folders with non-zero counts. If `with_counts=0`, hide-empty is a second bug.

**Where:** existing `children=` debug, same site.

**Depends on:** none.

#### Replace with

```vala
			var with_counts = 0;
			foreach (var obj in list) {
				var child = obj as Folder;
				if (child == null) {
					continue;
				}
				if (child.file_count == 0 && child.folder_count == 0) {
					continue;
				}
				with_counts++;
			}
			GLib.debug("children=%d with_counts=%d map=%d path=%s",
				list.size, with_counts,
				project != null ? project.project_files.folder_map.size : 0,
				path);
```

### LLM

- ℹ️ Not [`docs/bugs/done/2026-11-02-FIXED-desktop-file-nav-root-only.md`](done/2026-11-02-FIXED-desktop-file-nav-root-only.md) (empty segment returned `null`). Same symptom, different cause.
- ℹ️ Not the ignored-tree skip in [`docs/bugs/2026-12-30-ISSUE-filesd-ignored-trees-filebase.md`](2026-12-30-ISSUE-filesd-ignored-trees-filebase.md). 09:36 was the old daemon. Skip-SQL still hydrates 247 folders / 39 visible top-level.
- ℹ️ [`docs/bugs/done/2026-10-30-FIXED-argusrm-hide-empty-docs.md`](done/2026-10-30-FIXED-argusrm-hide-empty-docs.md) is the zero-count hide path. Phase 3 log distinguishes it (`with_counts`).
- ℹ️ 2026-11-21 Topic 6 expanded the project after fetch; Topic 7 revert deleted that idle and left only `bind` + `!loading`.
- ℹ️ ✔️ Phase 1 applied in `Tree.vala` (bind + `loading=false` expand) and `fetch_children` count log. Rebuilt `build/ollmapp/ollmchat` and `build/ollmfilesd/ollmfilesd`.
- ℹ️ Installed `/usr/bin/ollmchat` (09:36) does not auto-reconnect. Verify: run `build/ollmapp/ollmchat --debug` and confirm child folders plus `tree n=` / `children=` lines.
- ℹ️ Coding-standards slugs: `temporary-variables`, `this-prefix`, `reducing-nesting`, `switch-case`, `defensive-code-null-checks`, `method-names-new-methods`, `line-length-breaking`, `brace-placement`, `debug-warning-statements`, `agent-compliance-gate`.

# Startup on an already-open project skips the file-server rescan

**Status:** ✅

### User decisions required

None.

### User reported

- 🔷 Check the startup flow. It is starting in an existing project, so it should tell the server it wants to look at that project, and the file server should rescan. That rescan does not seem to be happening.

### Success scenario

- A client start that restores a project sends `ProjectManager.rpc_activate_project`.
- The file server runs a filesystem scan for that path even when the project is already the daemon's active project.
- `ollmfilesd.debug.log` shows `filesystem scan queued` after that startup call.
- A second open with the scan skipped (`skip_fs_scan` true) still logs `opening project skipped already active` and does not walk the tree.

### Current behavior

- What you said: startup in an existing project should message the server to look at that project, and that message should start a file-server rescan.
- Observable product outcome: the client sends the look-at-project call, and the file server answers without scanning.

### Codebase observed behavior

- [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala) `restore_active_state` calls `activate_project`, which sends `ProjectManager.rpc_activate_project` with `disable_initial_scan` forced false.
- [`ollmfilesd/ProjectManager.vala`](../../ollmfilesd/ProjectManager.vala) `activate_project` used to return as soon as `active_project` was already that folder, before `read_dir`.

```vala
if (this.active_project == project && project != null) {
    GLib.debug ("opening project skipped already active path=%s", project.path);
    request.reply(new OLLMrpc.Response() {
        msg = "ok"
    });
    return;
}
```

### Debugging

#### Current debug output

- Source: `~/.cache/ollmchat/ollmchat.debug.log` and `~/.cache/ollmchat/ollmfilesd.debug.log`, desktop start 2026-12-05 09:14:45, project `/home/alan/gitlive/gtktest1`. The daemon was already running from an earlier open of the same project.

```text
09:14:47.087139: ProjectManager.vala:445: restoring window config project path=/home/alan/gitlive/gtktest1
09:14:47.087163: ProjectManager.vala:238: opening project path=/home/alan/gitlive/gtktest1
09:14:47.087246: SocketSessionBase.vala:259: id=3 method=ProjectManager.rpc_activate_project
09:14:47.087557: Connection.vala:389: recv id=3 method=ProjectManager.rpc_activate_project
09:14:47.087600: ProjectManager.vala:272: opening project skipped already active path=/home/alan/gitlive/gtktest1
```

- Takeaway: the startup RPC arrived. The daemon skipped the scan because gtktest1 was already active. The earlier open at 09:07:54 did log `filesystem scan queued`.

#### Debug code added (remove when complete)

None.

### Proposed fix

### ✔️ Phase 1 — Rescan an already-active project

- Why: `rpc_activate_project` with `skip_fs_scan` false is the client's "look at this project" message. The daemon stays up across client restarts, so the project is usually already active and the old return dropped the walk.
- [`ollmfilesd/ProjectManager.vala`](../../ollmfilesd/ProjectManager.vala) `activate_project`

#### Remove

```vala
			// Skip if this project is already active (avoid redundant scans)
			if (this.active_project == project && project != null) {
				GLib.debug ("opening project skipped already active path=%s", project.path);
				request.reply(new OLLMrpc.Response() {
					msg = "ok"
				});
				return;
			}

			// Activate new project
			this.active_project = project;
```

#### Replace with

```vala
			if (this.active_project == project && project != null && skip_fs_scan) {
				GLib.debug ("opening project skipped already active path=%s", project.path);
				request.reply(new OLLMrpc.Response() {
					msg = "ok"
				});
				return;
			}

			if (this.active_project == project && project != null) {
				GLib.debug ("opening project rescan already active path=%s", project.path);
			}
			if (this.active_project != project || project == null) {
				this.active_project = project;
```

- The rest of the method (load when the child list is empty, `active_project_changed`, the reply, `read_dir`, vector queue) stays. `active_project_changed` runs only inside the branch that assigns a different project.

### LLM

- ℹ️ Client path: `startup_activate_session` → agent `activate` → `restore_active_state(win_cfg.project)` → `activate_project`. Window config project was `/home/alan/gitlive/gtktest1`.
- ℹ️ Daemon pid stayed up (`ensure_daemon` `pid_running=true`). First activate 09:07:54 scanned. Later hellos at 09:14:19 and 09:14:47 both hit the skip.
- ℹ️ `read_dir` already drops children that are gone (`read_dir_remove`). The skipped scan left `sample.txt` in the cache after it was no longer on disk (`mtime_on_disk: File does not exist`).
- 🚫 Do not skip the RPC on the client. The client already sends it on a fresh process. The drop was only the daemon early return.
- ✔️ Applied in `ollmfilesd/ProjectManager.vala`. Needs a rebuilt `ollmfilesd` and a daemon restart before the next client start will scan.
- ✅ Archived 2026-12-18. User closed with other **✔️** reports; device verify deferred to a later global sweep.

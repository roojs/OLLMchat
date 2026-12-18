# Finishing and leaving a review does not match spec 4

**Status:** ⏳

### User decisions required

- None.

### User reported

- 🔷 Close the spec 3 matching work.
- 🔷 Open a spec 4 issue.
- 🔷 Summarize the work into components and how big each change is.
- 🔷 The split waits until that summary is in.
- 🔷 Phase 4.1 and 4.2 first, 4.3 second, and 4.4 third.
- 🔷 Write the proposed code for the first phase.
- 🔷 While the review bar is already showing, a new file updates the file count. No toast.
- 🔷 Toast only when the review bar was hidden and then appears.
- 🔷 Remove the Phase 1 code blocks and propose the Phase 2 code.
- 🔷 A disconnect should be handled lower in the API flow, not in the review bar.
- 🔷 Connection-lost dialog on the window.
- 🔷 No unbounded automatic retry loop on `call`.
- 🔷 Retry belongs in [`libocrpc/Client/Session`](../../libocrpc/Client/Session.vala), not app subclasses, not an `inner` wrapper.
- 🔷 `retries` on the session (construct, default **0**). Files daemon clients pass **1** for **4.3**.
- 🔷 Signals `retrying` and `lost` on `Session`. Not `notification`. Not `connection_*` names.
- 🔷 Keep retry logic in `Session.call()` with loops; no trivial helpers; no per-method filter.
- 🔷 Backing away from app subclasses; modify `OLLMrpc.Client.Session` instead.

### Success scenario

- Accepting the last visible hunk stays on that file (**4.1**).
- The finished file shows its blue accepted squares and no “Changes accepted” button (**4.1**).
- An all-rejected file stays open with its decided markers until the user leaves (**4.1**).
- A new edit while a file is open updates the queue. It does not switch files (**4.1**).
- While the review bar is already visible, the file count updates and there is no toast (**4.1**).
- A new edit that shows a hidden review bar toasts once (**4.1**).
- Closing or switching away clears the selected hunk (**4.2**).
- The completion marker is gone after leaving, and it is not shown on the next file or at startup (**4.2**).
- Leaving with an undecided hunk does not accept or reject it (**4.2**).
- Any files-daemon `call` that loses the connection retries once automatically and toasts that it is retrying (**4.3**).
- The next failure on that `call` shows a connection-lost dialog with Retry and Close; Close disables the file connection and switches to the non-file agent (**4.3**).
- The editor is locked while a decision is in flight (**4.4**).
- Extra Accept and Reject clicks, and incoming edits, wait until that decision finishes (**4.4**).
- A late reply for a file that is no longer open updates the queue only (**4.4**).

### Current behavior

- What you said
  - Spec 3 matching is closed.
  - Spec 4 needs the same component summary before any split.
- After the last hunk
  - The open file can leave the queue while other files are still pending.
  - The editor then opens the first queued path.
- Finished look
  - With nothing left in the queue, the file button says “Changes accepted” or “Changes rejected”.
- New edit while a file is open
  - A write to a different file opens that file.
  - A new queue row opens that path.
  - There is no toast that a new change arrived.
- Leave
  - Opening a file that is not in the queue can keep the finished review bar.
- Failed decision
  - A failed hunk, file, undo, or bulk call logs a warning and stops.
  - Bulk also toasts the path.
  - Nothing retries, and nothing offers Close application.
- In flight
  - A second hunk click during a send is dropped.
  - The editor stays editable.
  - A new write is not held until the decision returns.

### Codebase observed behavior

- **4.1** auto-advance. [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `refreshed`: when the open path has left the queue and `queue.size >= 1`, it calls `open_pending_path` on `queue.get(0)`.

```vala
					if (this.review_bar.queue.size >= 1) {
						this.open_pending_path(this.review_bar.queue.get(0).path);
						return;
					}
```

- **4.1** hunk navigation stays on the file. [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) `next()` only moves `active` and calls `navigate_to_line`.
- **4.1** finished label. `sync_pending()` with an empty queue and every hunk decided sets `file_nav_btn.label` to “Changes rejected” or “Changes accepted”.
- **4.1** decided colors. The map already uses `oc-diff-accepted` and `oc-diff-rejected`.
- **4.1** switch on write. `file_writing` calls `open_file` when the written file is not `current_file`.
- **4.1** switch on a new row. `refreshed` sets `follow_new_change` from `event.project.invalidate_cache`, then `open_pending_path(arrived_path)` when that path is not the open file.
- **4.2** marker sticks. `show_pending_diff()` returns without `update_diff` when the path is not in `file_map`. `sync_pending()` can already have painted the finished label from the previous parts.
- **4.2** close. `close_file()` calls `update_diff` with an empty part list. It does not set `active` to -1.
- **4.2** undecided leave. `close_file()` and `open_file()` do not call `FileHistory.decide` or `FileDiffPart.apply`.
- **4.2** startup. Nothing restores a completion label. `pending_files` starts empty.
- **4.3** one try. `send_part()`, `decide_file()`, and `undo_file()` warn and return. `bulk()` warns, toasts `rows.get(i).path`, and continues.
- **4.3** existing dialog. [`ollmapp/Agent/Manager.vala`](../../ollmapp/Agent/Manager.vala) `on_unavailable()` is Retry / Close for a missed desktop probe. It disables the file connection. It is not the decision dialog.
- **4.4** hunk lock. `part_sending` makes a second `send_part()` return. It does not change `editable`.
- **4.4** file decision. `decide_file()` has no in-flight flag.
- **4.4** late paint. `show_pending_diff()` returns when `current_file != file` before `ChangeView.apply`. `paint_span()` and the `decide_file()` buffer edit still run on the `File` captured when the call started.

### Debugging

#### Current debug output

None yet.

#### Debug code added (remove when complete)

None.

### Proposed fix

- Phase 1 is **4.1** and **4.2**. Phase 2 is **4.3**. Phase 3 is **4.4**.
- Apply in that order. Phase 1 is applied. Phase 3 has no fences yet. Phase 2 fences are below.
- `next()` already stays inside the open file.
- Leaving with an undecided hunk already does not decide it.
- Startup already does not load a completion label.
- `close_file()` already calls `update_diff` with an empty part list. Clearing `active` there covers close.

### ✔️ Phase 1 — Stay on the file and clear it on leave (4.1, 4.2)

- A file that is already open is not replaced when another file is written or joins the queue.
- A new queue row while a file is open updates the queue and leaves that file open.
- The file control is the indicator while the review bar is already visible. “A new change arrived” is toasted only when that bar was hidden and this refresh shows it.
- Accepting or rejecting the last hunk stays on that file, including when other files are queued.
- The map keeps the blue and red squares. The file button is not set to “Changes accepted” or “Changes rejected”.
- Other queued files stay on the existing “changes need reviewing” button, so the next file is a manual choice.
- Closing, or opening a path that is not queued, clears the selected hunk and hides that finished bar.
- Applied in [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) and [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala).

### ✔️ Phase 2 — Retry when the connection is lost (4.3)

- Retry lives in [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala) `call()`. **`retries`** on the session (0 everywhere else; files daemon passes 1 for one automatic resend, then **`lost`** — **4.3**).
- Signals **`retrying`** and **`lost`**. Public **`lost_reply`** (`LostReply` enum) is what the window sets from **`on_lost_connection()`** (like **`on_unavailable`**).
- When **`retries == 0`**, `call()` is only `yield this.issue_call(request)` (unchanged for HF **`HttpBin`**, tests, and Argus pins).
- When **`retries > 0`**, the loop uses `attempt` and `lost_error`; each lost send does `attempt++`; while `attempt <= retries` emit **`retrying`** and `continue`; else **`lost`**, then poll **`lost_reply`** once per second until it changes or **one minute** passes, then fail the call. 🚫 **`IdleSource`** or sub-second polls.
- [`HttpBin`](../../libocrpc/Client/HttpBin.vala) still overrides `call()`; leave **`retries` at 0**. Socket, TLS, and **`HttpJson`** use inherited `Session.call()` → `issue_call` / `send_head`.
- Desktop still builds **`HttpJson`** for `http://` file-server URLs; treat that path as legacy unless product drops it. Android remote uses **`TlsSession`** only.
- [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala) and [`ollmapp/Window.vala`](../../ollmapp/Window.vala) / Android set **`retries = 1`** on files-daemon sessions only.
- The review bar does not add a dialog. [`ollmapp/Agent/Manager.vala`](../../ollmapp/Agent/Manager.vala) desktop-probe dialog is unchanged.
- 🚫 No [`FilesdSession`](../../libocfiles/FilesdSession.vala) app subclasses.

### 1. `libocrpc/Client/Session.vala`

**Why:** Lost-connection retry is generic session behaviour. Default zero keeps other callers unchanged.

**Where:** `LostReply` enum before `Session`; members after `allow_reconnect`, `failed`, and `sending`; `call()` body.

**Depends on:** none.

#### Add — in `namespace OLLMrpc.Client` immediately before `public abstract class Session`

```vala
	public enum LostReply {
		UNSET,
		RETRY,
		CLOSE
	}
```

#### Add — after `public bool allow_reconnect { get; set; default = false; }`

```vala
		public uint retries { get; construct set; }
```

#### Add — after `public signal void failed`

```vala
		public signal void retrying();
		public signal void lost();
```

#### Add — after `protected bool sending { get; set; default = false; }`

```vala
		public LostReply lost_reply { get; set; }

		private bool lost_open = false;
```

#### Remove

```vala
		public virtual async Response call(Request request) throws GLib.Error
		{
			return yield this.issue_call(request);
		}
```

#### Replace with — lost-connection retry, dialog wait, one-minute cap; give up after `while (true)`

```vala
		public virtual async Response call(Request request) throws GLib.Error
		{
			if (this.retries < 1) {
				return yield this.issue_call(request);
			}
			GLib.Error? lost_error = null;
			var attempt = 0;
			while (true) {
				try {
					var response = yield this.issue_call(request);
					this.lost_reply = LostReply.UNSET;
					this.lost_open = false;
					return response;
				} catch (GLib.Error e) {
					if (e.code != (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED &&
						!e.message.contains("disconnected")) {
						throw e;
					}
					lost_error = e;
				}
				attempt++;
				if (attempt <= this.retries) {
					this.retrying();
					continue;
				}
				if (this.lost_reply == LostReply.RETRY) {
					this.lost_reply = LostReply.UNSET;
					this.lost_open = false;
				}
				if (!this.lost_open) {
					this.lost_open = true;
					this.lost();
				}
				/* Wait every second for lost_reply to change; up to one minute. */
				for (var second = 0; second < 60; second++) {
					if (this.lost_reply != LostReply.UNSET) {
						break;
					}
					var tick = new Gee.Promise<bool>();
					GLib.Timeout.add_seconds(1, () => {
						tick.set_value(true);
						return false;
					});
					yield tick.future.wait_async();
				}
				switch (this.lost_reply) {
					case LostReply.RETRY:
						attempt = 0;
						lost_error = null;
						continue;

					default:
						break;
				}
			}
			this.lost_reply = LostReply.UNSET;
			this.lost_open = false;
			if (lost_error != null) {
				throw lost_error;
			}
			throw new RpcErrorCode.NOT_CONNECTED("Connection lost");
		}
```

### 2. `libocfiles/ProjectManager.vala`

**Why:** Local default client enables **4.3** without a subclass.

**Where:** signals after `notification`; `ProjectManager()`; `replace_rpc`.

**Depends on:** `### 1`.

#### Add — immediately after `public signal void notification(OLLMrpc.Notification notif);`

```vala
		public signal void retrying();

		public signal void lost();
```

#### Remove — `ProjectManager()` as in tree today

```vala
		public ProjectManager()
		{
			Object();
			this.rpc = new OLLMrpc.Client.SocketSession(
				GLib.Path.build_filename(
					GLib.Environment.get_user_data_dir(),
					"ollmchat"
				),
				"ollmfilesd.pid",
				"ollmfilesd.sock"
			);
			this.delete_manager = new DeleteManager(this);
			this.review_files = new ReviewFiles(this);
			this.rpc.notification.connect((notif) => {
				this.notification(notif);
			});
			this.rpc.failed.connect((request, error) => {
				if (this.rpc.connected) {
					return;
				}
				this.notification(new OLLMrpc.Notification() {
					method = "client.filesd.unreachable",
					id = error.code
				});
			});
		}
```

#### Replace with — `retries = 1` on default socket; forward `retrying` / `lost`

```vala
		public ProjectManager()
		{
			Object();
			this.rpc = new OLLMrpc.Client.SocketSession(
				GLib.Path.build_filename(
					GLib.Environment.get_user_data_dir(),
					"ollmchat"
				),
				"ollmfilesd.pid",
				"ollmfilesd.sock"
			) {
				retries = 1
			};
			this.delete_manager = new DeleteManager(this);
			this.review_files = new ReviewFiles(this);
			this.rpc.notification.connect((notif) => {
				this.notification(notif);
			});
			this.rpc.failed.connect((request, error) => {
				if (this.rpc.connected) {
					return;
				}
				this.notification(new OLLMrpc.Notification() {
					method = "client.filesd.unreachable",
					id = error.code
				});
			});
			this.rpc.retrying.connect(() => {
				this.retrying();
			});
			this.rpc.lost.connect(() => {
				this.lost();
			});
		}
```

#### Remove — `replace_rpc` as in tree today

```vala
		public void replace_rpc(OLLMrpc.Client.Session rpc)
		{
			if (this.rpc.connected) {
				this.rpc.disconnect();
			}
			if (this.active_file != null) {
				this.active_file.is_active = false;
				this.active_file = null;
				this.active_file_changed(null);
			}
			if (this.active_project != null) {
				this.active_project.is_active = false;
				this.active_project = null;
				this.active_project_changed(null);
			}
			while (this.projects.get_n_items() > 0) {
				this.projects.remove((Folder) this.projects.get_item(0));
			}
			this.file_cache.clear();
			this.review_files.clear();
			this.rpc = rpc;
			this.rpc.notification.connect((notif) => {
				this.notification(notif);
			});
			this.rpc.failed.connect((request, error) => {
				if (this.rpc.connected) {
					return;
				}
				this.notification(new OLLMrpc.Notification() {
					method = "client.filesd.unreachable",
					id = error.code
				});
			});
		}
```

#### Replace with — same method; forward `retrying` / `lost` on new `rpc`

```vala
		public void replace_rpc(OLLMrpc.Client.Session rpc)
		{
			if (this.rpc.connected) {
				this.rpc.disconnect();
			}
			if (this.active_file != null) {
				this.active_file.is_active = false;
				this.active_file = null;
				this.active_file_changed(null);
			}
			if (this.active_project != null) {
				this.active_project.is_active = false;
				this.active_project = null;
				this.active_project_changed(null);
			}
			while (this.projects.get_n_items() > 0) {
				this.projects.remove((Folder) this.projects.get_item(0));
			}
			this.file_cache.clear();
			this.review_files.clear();
			this.rpc = rpc;
			this.rpc.notification.connect((notif) => {
				this.notification(notif);
			});
			this.rpc.failed.connect((request, error) => {
				if (this.rpc.connected) {
					return;
				}
				this.notification(new OLLMrpc.Notification() {
					method = "client.filesd.unreachable",
					id = error.code
				});
			});
			this.rpc.retrying.connect(() => {
				this.retrying();
			});
			this.rpc.lost.connect(() => {
				this.lost();
			});
		}
```

### 3. `ollmapp/Window.vala`

**Where:** `in_lost_connection` after `reconnecting`; **`on_lost_connection()`**; signal hooks in `initialize_client`.

**Depends on:** `### 1` and `### 2`.

#### Add — immediately after `public bool reconnecting = false;`

```vala
		private bool in_lost_connection = false;
```

#### Add — immediately before `private async void load_config_and_initialize()`

```vala
		private void on_lost_connection()
		{
			if (this.in_lost_connection) {
				return;
			}
			if (this.project_manager == null) {
				return;
			}
			this.in_lost_connection = true;
			var alert = new Adw.AlertDialog(
				"Connection lost",
				"The connection to the filesystem daemon has been lost."
			);
			alert.add_response("close", "Close");
			alert.add_response("retry", "Retry");
			alert.set_response_appearance(
				"retry", Adw.ResponseAppearance.SUGGESTED
			);
			alert.set_close_response("close");
			alert.set_default_response("retry");
			alert.choose.begin(this, null, (obj, res) => {
				this.in_lost_connection = false;
				var response = alert.choose.end(res);
				if (response == "retry") {
					this.project_manager.rpc.lost_reply =
						OLLMrpc.Client.LostReply.RETRY;
					return;
				}
				if (response == "close") {
					this.project_manager.rpc.lost_reply =
						OLLMrpc.Client.LostReply.CLOSE;
					this.history_manager.config.filesd_client.state =
						FilesdClient.State.DISABLED;
					this.history_manager.config.save();
					var empty = this.history_manager.create_new_session();
					empty.project_path =
						this.history_manager.session.project_path;
					empty.agent_name = "chatter";
					this.chat_widget.switch_to_session.begin(empty);
				}
			});
		}
```

#### Remove — in `initialize_client`, remote files-daemon `rpc` construction

```vala
				OLLMrpc.Client.Session rpc;
#if ANDROID
				rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url);
#else
				if (config.filesd_client.url.has_prefix("http://") || config.filesd_client.url.has_prefix("https://")) {
					rpc = new OLLMrpc.Client.HttpJson(config.filesd_client.url);
				} else {
					rpc = new OLLMrpc.Client.SocketSession("", "", config.filesd_client.url);
				}
#endif
				this.project_manager.replace_rpc(rpc);
```

#### Replace with — `retries = 1` on each remote session type

```vala
				OLLMrpc.Client.Session rpc;
#if ANDROID
				rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url) {
					retries = 1
				};
#else
				if (config.filesd_client.url.has_prefix("http://") || config.filesd_client.url.has_prefix("https://")) {
					rpc = new OLLMrpc.Client.HttpJson(config.filesd_client.url) {
						retries = 1
					};
				} else {
					rpc = new OLLMrpc.Client.SocketSession("", "", config.filesd_client.url) {
						retries = 1
					};
				}
#endif
				this.project_manager.replace_rpc(rpc);
```

#### Add — in `initialize_client`, immediately after the `this.project_manager.notification.connect` block (before file-change banner connects)

```vala
			this.project_manager.retrying.connect(() => {
				this.toast_overlay.add_toast(new Adw.Toast("Retrying…"));
			});
			this.project_manager.lost.connect(() => {
				this.on_lost_connection();
			});
```

### 4. `ollmapp/android/OllmchatWindow.vala`

**Where:** same **`on_lost_connection()`** as `### 3`; `TlsSession` in `initialize_client` and `reconnect`.

**Depends on:** `### 1`–`### 3`.

#### Add — immediately after `public bool reconnecting = false;`

```vala
		private bool in_lost_connection = false;
```

#### Add — immediately before `public async void reconnect(bool report_give_up = true)`

```vala
		private void on_lost_connection()
		{
			if (this.in_lost_connection) {
				return;
			}
			if (this.project_manager == null) {
				return;
			}
			this.in_lost_connection = true;
			var alert = new Adw.AlertDialog(
				"Connection lost",
				"The connection to the filesystem daemon has been lost."
			);
			alert.add_response("close", "Close");
			alert.add_response("retry", "Retry");
			alert.set_response_appearance(
				"retry", Adw.ResponseAppearance.SUGGESTED
			);
			alert.set_close_response("close");
			alert.set_default_response("retry");
			alert.choose.begin(this, null, (obj, res) => {
				this.in_lost_connection = false;
				var response = alert.choose.end(res);
				if (response == "retry") {
					this.project_manager.rpc.lost_reply =
						OLLMrpc.Client.LostReply.RETRY;
					return;
				}
				if (response == "close") {
					this.project_manager.rpc.lost_reply =
						OLLMrpc.Client.LostReply.CLOSE;
					this.history_manager.config.filesd_client.state =
						FilesdClient.State.DISABLED;
					this.history_manager.config.save();
					this.project_manager.replace_rpc(
						new OLLMrpc.Client.SocketSession(
							GLib.Path.build_filename(
								GLib.Environment.get_user_data_dir(),
								"ollmchat"),
							"ollmfilesd.pid",
							"ollmfilesd.sock"
						) {
							retries = 1
						}
					);
					var empty = this.history_manager.create_new_session();
					empty.project_path =
						this.history_manager.session.project_path;
					empty.agent_name = "just-ask";
					this.chat_widget.switch_to_session.begin(empty);
				}
			});
		}
```

#### Remove — in `initialize_client`, `TlsSession` when desktop is available

```vala
				var rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url);
				rpc.configure_tls.connect((connection) => {
					connection.certificate = persistent_tls.certificate;
					connection.database = persistent_tls.trust;
				});
				this.project_manager.replace_rpc(rpc);
```

#### Replace with — `retries = 1`

```vala
				var rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url) {
					retries = 1
				};
				rpc.configure_tls.connect((connection) => {
					connection.certificate = persistent_tls.certificate;
					connection.database = persistent_tls.trust;
				});
				this.project_manager.replace_rpc(rpc);
```

#### Remove — in `reconnect`, `TlsSession` after `persistent_tls.ensure()`

```vala
				var rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url);
				rpc.configure_tls.connect((connection) => {
					connection.certificate = persistent_tls.certificate;
					connection.database = persistent_tls.trust;
				});
				this.project_manager.replace_rpc(rpc);
```

#### Replace with — `retries = 1`

```vala
				var rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url) {
					retries = 1
				};
				rpc.configure_tls.connect((connection) => {
					connection.certificate = persistent_tls.certificate;
					connection.database = persistent_tls.trust;
				});
				this.project_manager.replace_rpc(rpc);
```

#### Add — in `initialize_client`, immediately after the `this.project_manager.notification.connect` block

```vala
			this.project_manager.retrying.connect(() => {
				this.toast_overlay.add_toast(new Adw.Toast("Retrying…"));
			});
			this.project_manager.lost.connect(() => {
				this.on_lost_connection();
			});
```

### Phase 3 — Hold the editor while a decision is in flight (4.4)

- [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala) and [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) `file_writing` and `refreshed`.
- Lock the editor for the in-flight call.
- Queue another Accept or Reject, and queue an incoming edit, until that call finishes.
- A late `show_pending_diff()` already returns when the file is no longer current.
- `paint_span()` and the `decide_file()` buffer edit still run on the `File` the call started on.
- Fences are written when Phase 2 is applied.

### LLM

- ℹ️ Spec 4: [`docs/specifications/file-04-finishing-and-leaving-review.md`](../specifications/file-04-finishing-and-leaving-review.md).
- ℹ️ Spec 3 is closed in [full-file undo](done/2026-12-13-FIXED-approval-full-file-undo.md), [review refresh and bulk decide](done/2026-12-12-FIXED-approval-review-refresh-and-bulk.md), and [file approval and rejection](done/2026-12-12-FIXED-approval-rejection-spec-mismatches.md).
- ℹ️ An older stacked round of the same file stays on [stacked hunk approval](2026-11-24-ISSUE-stacked-modified-chunk-approval-loop.md). “Do not expose another set of old hunks” for that case is that ticket.
- ℹ️ Spec 2 queue follow (**2.4**) stays on [agent editing does not match spec 2](2026-12-12-ISSUE-agent-editing-flow-spec-mismatches.md).
- ℹ️ Retry of `FileHistory.decide` or `FileDiffPart.apply` can repeat a decision the daemon already stored when the first reply was lost after the write.
- ℹ️ `show_pending_diff()` already bails when `current_file` changed. The open editor is not repainted by that late call. The hold component is the lock, the queued clicks, and the queued write.
- ℹ️ Split: Phase 1 is **4.1** and **4.2**, Phase 2 is **4.3**, Phase 3 is **4.4**.
- ✔️ Phase 1 is applied in [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) and [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala). ✔️ Phase 2 applied in [`libocrpc/Client/Session.vala`](../../libocrpc/Client/Session.vala), [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala), [`ollmapp/Window.vala`](../../ollmapp/Window.vala), [`ollmapp/android/OllmchatWindow.vala`](../../ollmapp/android/OllmchatWindow.vala). Phase 3 open.
- ℹ️ Phase 2: `Session.retries`, signals `retrying` / `lost`, `lost_reply` (`LostReply`). Window **`in_lost_connection`** + **`on_lost_connection()`**. Dialog **Close** disables filesd and switches to **chatter** / **just-ask** (not `quit()`). Session **`lost_open`** is RPC-only. Files daemon clients use `retries = 1` in the session initializer. 🚫 No app `FilesdSession` subclasses.
- ℹ️ `HttpBin` overrides `call()` and does not enable session retry. `HttpJson` for `http://` filesd URLs inherits `Session.call` if that path stays.
- 🚫 App extend/wrap/`inner` — user chose library change on `Session` instead.
- ℹ️ A retry can repeat a decision the daemon already stored when the first reply was lost after the write.
- ℹ️ `next()`, undecided leave, and startup stay as they are. `close_file()` is covered by `update_diff` clearing `active`.
- ℹ️ Toast rule: the file control (left, right, “File N of M”) is the indicator while `review_bar.visible` is already true, including the finished-squares bar. The toast runs only when a new queue path is what changes that flag from false to true. `SourceView` constructs the bar with `visible = false`.

# Finishing and leaving a review does not match spec 4

**Status:** ⏳

### User decisions required

- 💩 Approve **Phase 2** before it is applied.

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
- 🔷 App session wraps the transport `OLLMrpc.Client.Session`, Argus-style, not retry logic inside `libocrpc`.
- 🔷 No unbounded `while (true)` retry loop on `call`.
- 🔷 Wrapper emits signals for review-decision retry and connection lost. Do not use `notification` for those.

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
- The first failed or lost decision retries once and toasts that it is retrying (**4.3**).
- The second failure shows a connection-lost dialog with Retry and Close application (**4.3**).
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

### Phase 2 — Retry a failed decision (4.3)

- Review-decision retry lives in new [`libocfiles/FilesdSession.vala`](../../libocfiles/FilesdSession.vala).
- That class wraps a transport [`OLLMrpc.Client.Session`](../../libocrpc/Client/Session.vala) (socket, TLS, or HTTP). Same separation as Argus `controller/Session.vala`: app-owned session on top of the library transport, not policy inside `libocrpc`.
- [`libocrpc`](../../libocrpc/Client/Session.vala) is unchanged. No retry loop in `Session.call` or [`HttpBin.call`](../../libocrpc/Client/HttpBin.vala).
- Only `FileDiffPart.apply` and `FileHistory.decide` use the wrapper path. Everything else is `yield inner.call(request)`.
- Lost connection: one `inner.call`, then `decision_retrying` and one automatic `inner.call`, then `decision_connection_lost` and a dialog wait. User **Retry** runs the same bounded path again. There is no `while (true)` on automatic retries.
- `resolve_connection_lost` on the wrapper unblocks the waiting `call`. Close throws and the app quits from the window.
- A daemon `response.error` is not a lost connection. It still throws with no retry.
- [`libocfiles/ProjectManager.vala`](../../libocfiles/ProjectManager.vala) always stores a `FilesdSession` in `rpc` (constructor and `replace_rpc` wrap the transport).
- The review bar does not add a dialog. It keeps its existing catch after `rpc.call`.
- [`ollmapp/Agent/Manager.vala`](../../ollmapp/Agent/Manager.vala) desktop-probe dialog is unchanged.

### 1. `libocfiles/FilesdSession.vala` — new wrapper session

**Why:** **4.3** is OLLMchat policy. The RPC library should not own review retry or GTK dialog coupling.

**Where:** new file; add to [`libocfiles/meson.build`](../../libocfiles/meson.build) `ocfiles_gir_src` before `ProjectManager.vala`.

**Depends on:** none.

#### Add — whole file (forwarding trimmed; see **LLM** for full delegate list)

`inner` owns the socket. Wire `notification`, `failed`, and `invoke` are re-emitted from `inner`. `connected`, `connect_error`, `connect`, and `disconnect` delegate to `inner`.

```vala
namespace OLLMfiles
{
	/**
	 * Files daemon RPC with review-decision retry (**4.3**).
	 *
	 * Wraps a transport {@link OLLMrpc.Client.Session}. The
	 * project manager always uses this type for {@link rpc}.
	 */
	public class FilesdSession : OLLMrpc.Client.Session
	{
		public OLLMrpc.Client.Session inner { get; construct; }

		public signal void decision_retrying();
		public signal void decision_connection_lost();

		private GLib.Promise<bool>? connection_lost_wait = null;

		public FilesdSession(OLLMrpc.Client.Session transport)
		{
			Object(inner: transport);
			transport.notification.connect((notif) => {
				this.notification(notif);
			});
			transport.failed.connect((request, error) => {
				this.failed(request, error);
			});
			transport.invoke.connect((call) => {
				this.invoke(call);
			});
		}

		public bool connected {
			get { return this.inner.connected; }
		}

		public string connect_error {
			get { return this.inner.connect_error; }
		}

		public override async bool connect(
			OLLMrpc.Request hello_request,
			OLLMrpc.ClientBoot? boot = null
		) {
			return yield this.inner.connect(hello_request, boot);
		}

		public override void disconnect()
		{
			this.inner.disconnect();
		}

		public void resolve_connection_lost(bool retry)
		{
			if (this.connection_lost_wait == null) {
				return;
			}
			var wait = this.connection_lost_wait;
			this.connection_lost_wait = null;
			wait.set_value(retry);
		}

		public override async OLLMrpc.Response call(
			OLLMrpc.Request request
		) throws GLib.Error {
			if (request.method != "FileDiffPart.apply" &&
				request.method != "FileHistory.decide") {
				return yield this.inner.call(request);
			}
			return yield this.call_review_decision(request);
		}

		private async OLLMrpc.Response call_review_decision(
			OLLMrpc.Request request
		) throws GLib.Error {
			try {
				return yield this.inner.call(request);
			} catch (GLib.Error e) {
				if (!this.lost_connection(e)) {
					throw e;
				}
				this.decision_retrying();
				try {
					return yield this.inner.call(request);
				} catch (GLib.Error e2) {
					if (!this.lost_connection(e2)) {
						throw e2;
					}
					if (!(yield this.wait_connection_lost())) {
						throw new OLLMrpc.RpcErrorCode.NOT_CONNECTED(
							"Connection lost");
					}
					return yield this.call_review_decision(request);
				}
			}
		}

		private bool lost_connection(GLib.Error e)
		{
			return e.code == (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED
				|| e.message.contains("disconnected");
		}

		private async bool wait_connection_lost()
		{
			if (this.connection_lost_wait == null) {
				this.connection_lost_wait = new GLib.Promise<bool>();
				this.decision_connection_lost();
			}
			return yield this.connection_lost_wait.future.wait_async();
		}
	}
}
```

### 2. `libocfiles/ProjectManager.vala` — wrap transport; forward signals

**Why:** Callers keep `manager.rpc.call`. They always hit `FilesdSession` without choosing the wrapper.

**Where:** `ProjectManager()` `rpc = …`; `replace_rpc`; signals after `notification`.

**Depends on:** `### 1`.

#### Add — after `public signal void notification`

```vala
		public signal void decision_retrying();
		public signal void decision_connection_lost();
```

#### Replace — constructor `this.rpc = new OLLMrpc.Client.SocketSession(…)`

Wrap the socket session:

```vala
			this.rpc = new FilesdSession(
				new OLLMrpc.Client.SocketSession(
					GLib.Path.build_filename(
						GLib.Environment.get_user_data_dir(),
						"ollmchat"
					),
					"ollmfilesd.pid",
					"ollmfilesd.sock"
				));
```

#### Add — private `wire_filesd_session`

Connect `notification`, `failed`, `decision_retrying`, and `decision_connection_lost` from `rpc` (the `FilesdSession`) to the manager signals. Call from constructor after `this.rpc = …` and from `replace_rpc` after `this.rpc = new FilesdSession(transport)` instead of assigning `transport` directly.

#### Add — after `wire_filesd_session` definition

```vala
		public void resolve_decision_connection_lost(bool retry)
		{
			var wrapped = this.rpc as FilesdSession;
			if (wrapped == null) {
				return;
			}
			wrapped.resolve_connection_lost(retry);
		}
```

#### Replace — `replace_rpc` parameter use

Assign `this.rpc = new FilesdSession(rpc);` then `wire_filesd_session()` instead of `this.rpc = rpc`.

### 3. `ollmapp/Window.vala` — guard and `choose_rpc_connection_lost`

**Why:** The desktop window already forwards `project_manager.notification` into `this.notification`.

**Where:** field after `reconnecting`; method before `load_config_and_initialize`.

**Depends on:** `### 2`.

##### Part 1 — field

#### Remove

```vala
		public bool reconnecting = false;
```

#### Replace with

```vala
		public bool reconnecting = false;
		private bool rpc_connection_lost_open = false;
```

##### Part 2 — dialog handler

#### Add — immediately before `load_config_and_initialize`

Shows the spec 4.3 dialog and calls `project_manager.resolve_decision_connection_lost`.

```vala
		private async void choose_rpc_connection_lost()
		{
			if (this.rpc_connection_lost_open || this.project_manager == null) {
				return;
			}
			this.rpc_connection_lost_open = true;
			var alert = new Adw.AlertDialog(
				"Connection lost",
				"The connection has been lost.");
			alert.add_response("close", "Close application");
			alert.add_response("retry", "Retry");
			alert.set_response_appearance(
				"retry", Adw.ResponseAppearance.SUGGESTED);
			alert.set_close_response("close");
			alert.set_default_response("retry");
			var response = yield alert.choose(this, null);
			this.rpc_connection_lost_open = false;
			if (response == "retry") {
				this.project_manager.resolve_decision_connection_lost(true);
				return;
			}
			this.project_manager.resolve_decision_connection_lost(false);
			(this.app as Gtk.Application).quit();
		}

```

### 4. `ollmapp/Window.vala` — connect `decision_retrying` and `decision_connection_lost`

**Why:** Toasts and dialogs stay in the shell. `FilesdSession` only signals.

**Where:** `load_config_and_initialize`, after `project_manager.notification.connect`.

**Depends on:** `### 2` and `### 3` Part 2.

#### Add — after `this.project_manager.notification.connect` block

```vala
			this.project_manager.decision_retrying.connect(() => {
				this.toast_overlay.add_toast(new Adw.Toast("Retrying…"));
			});
			this.project_manager.decision_connection_lost.connect(() => {
				this.choose_rpc_connection_lost.begin();
			});
```

### 5. `ollmapp/android/OllmchatWindow.vala` — same dialog on Android

**Why:** Android forwards `project_manager.notification` the same way.

**Where:** field after `reconnecting`; method before `load_config_and_initialize`.

**Depends on:** `### 3` and `### 4` (same behavior on Android).

##### Part 1 — field

#### Remove

```vala
		public bool reconnecting = false;
```

#### Replace with

```vala
		public bool reconnecting = false;
		private bool rpc_connection_lost_open = false;
```

##### Part 2 — dialog handler

#### Add — immediately before `load_config_and_initialize`

Same handler as desktop `Window.vala` `### 5` Part 2.

```vala
		private async void choose_rpc_connection_lost()
		{
			if (this.rpc_connection_lost_open || this.project_manager == null) {
				return;
			}
			this.rpc_connection_lost_open = true;
			var alert = new Adw.AlertDialog(
				"Connection lost",
				"The connection has been lost.");
			alert.add_response("close", "Close application");
			alert.add_response("retry", "Retry");
			alert.set_response_appearance(
				"retry", Adw.ResponseAppearance.SUGGESTED);
			alert.set_close_response("close");
			alert.set_default_response("retry");
			var response = yield alert.choose(this, null);
			this.rpc_connection_lost_open = false;
			if (response == "retry") {
				this.project_manager.resolve_decision_connection_lost(true);
				return;
			}
			this.project_manager.resolve_decision_connection_lost(false);
			(this.app as Gtk.Application).quit();
		}

```

##### Part 3 — session signal connects

Same `decision_retrying` and `decision_connection_lost` connects as `### 4`, after `project_manager.notification.connect` in `load_config_and_initialize`.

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
- ✔️ Phase 1 is applied in [`liboccoder/SourceView.vala`](../../liboccoder/SourceView.vala) and [`liboccoder/Diff/ReviewBar.vala`](../../liboccoder/Diff/ReviewBar.vala). Phases 2 and 3 are still open.
- ℹ️ Phase 2: [`FilesdSession`](../../libocfiles/FilesdSession.vala) wraps the transport session. One automatic retry, then dialog; user **Retry** re-enters `call_review_decision`. 🚫 No `while (true)` in `libocrpc`. 🚫 No retry in base `Session.call`.
- ℹ️ Argus reference: `argusrm/controller/Session.vala` subclasses `TlsSession` for reconnect policy; OLLMchat uses composition so socket, TLS, and HTTP transports share one wrapper.
- ℹ️ `FilesdSession` may need extra forwards (`call_timeout_seconds`, `allow_resume`, …) if a caller sets them on `manager.rpc` before connect; grep before apply.
- ℹ️ A retry can repeat a decision the daemon already stored when the first reply was lost after the write.
- ℹ️ `next()`, undecided leave, and startup stay as they are. `close_file()` is covered by `update_diff` clearing `active`.
- ℹ️ Toast rule: the file control (left, right, “File N of M”) is the indicator while `review_bar.visible` is already true, including the finished-squares bar. The toast runs only when a new queue path is what changes that flag from false to true. `SourceView` constructs the bar with `visible = false`.

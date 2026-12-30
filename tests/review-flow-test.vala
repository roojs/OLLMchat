/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * Drives the real SourceView and review bar through a stub file server.
 */

/**
 * Editor review flow against the real widgets.
 *
 * A stub answers the file-server calls. The test opens a project that
 * already has a pending file, then a file that is not pending, then
 * finishes that pending file and stays on it, then delivers a change
 * notification without switching away.
 */
public class ReviewFlowTest : RpcTestAppBase, OLLMrpc.MockDispatch
{
	private OLLMfiles.ProjectManager manager;
	private OLLMcoder.SourceView editor;
	private OLLMcoder.Diff.ReviewBar bar;
	private OLLMrpc.Transport.SocketListen listen;
	private Gee.ArrayList<OLLMfiles.FileWithHistory> pending =
		new Gee.ArrayList<OLLMfiles.FileWithHistory>();
	private Gee.ArrayList<OLLMfiles.FileDiffPart> parts =
		new Gee.ArrayList<OLLMfiles.FileDiffPart>();
	private Gee.HashMap<string, string> bodies =
		new Gee.HashMap<string, string>();
	private Gee.ArrayList<string> calls = new Gee.ArrayList<string>();
	private int replies = 0;
	private string project_path = "/tmp/ollm-review-flow";
	private string stream_case = "";
	private int writes = 0;
	private OLLMrpc.Request? first_write = null;
	internal bool stream_failed = false;
	private int64 parts_request_history_id = -1;

	public ReviewFlowTest()
	{
		base("com.roojs.ollmchat.test-review-flow");
	}

	protected override string get_app_name()
	{
		return "test-review-flow";
	}

	protected override void run_rpc_test(ApplicationCommandLine command_line) throws Error
	{
		this.fail(command_line, "run_test owns this flow");
	}

	/**
	 * Answer one file-server call from the scripted queue.
	 *
	 * @param request inbound call on the stub socket
	 * @return true after a reply
	 */
	public bool dispatch(OLLMrpc.Request request)
	{
		this.calls.add(request.method);
		switch (request.method) {
			case "RPC-Daemon.hello":
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", new OLLMrpc.Daemon() {
						ready = true,
						server = "review-flow",
						version = OLLMchat.VERSION
					})
				});
				break;

			case "ProjectManager.rpc_activate_project":
				request.reply(new OLLMrpc.Response());
				break;

			case "Folder.fetch_pending_approvals":
				if (this.pending.size < 1) {
					request.reply(new OLLMrpc.Response() {
						msg = "10"
					});
					break;
				}
				var rows = new Gee.ArrayList<GLib.Object>();
				foreach (var row in this.pending) {
					rows.add(row);
				}
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", rows),
					msg = "10"
				});
				break;

			case "File.read":
				var read_path = request.args.get(0).get_string();
				if (!this.bodies.has_key(read_path)) {
					request.reply(new OLLMrpc.Response() {
						error = new OLLMrpc.Error.INTERNAL_ERROR("no body " + read_path)
					});
					break;
				}
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", new OLLMfiles.File(this.manager) {
						path = read_path,
						id = this.stream_case == "" ? 0 : 1,
						is_text = true
					}),
					msg = this.bodies.get(read_path)
				});
				break;

			case "File.fetch":
				var fetch_path = request.args.get(1).get_string();
				if (this.stream_case == "fresh") {
					request.reply(new OLLMrpc.Response());
					break;
				}
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", new OLLMfiles.File(this.manager) {
						path = fetch_path,
						id = this.stream_case == "" ? 0 : 1,
						is_text = true
					})
				});
				break;

			case "File.exists":
				var path = request.args.get(0).get_string();
				var type = this.bodies.has_key(path) || GLib.FileUtils.test(path, GLib.FileTest.IS_REGULAR)
					? GLib.FileType.REGULAR : GLib.FileType.UNKNOWN;
				request.reply(new OLLMrpc.Response() { msg = ((int) type).to_string() });
				break;

			case "File.register":
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", new OLLMfiles.File(this.manager) {
						path = request.args.get(0).get_string(),
						id = 1,
						is_text = true
					})
				});
				break;

			case "File.rpc_write":
				var write_path = request.args.get(0).get_string();
				if (this.stream_case == "" ||
					write_path != GLib.Path.build_filename(this.project_path, "sample.txt")) {
					request.reply(new OLLMrpc.Response() {
						error = new OLLMrpc.Error.INTERNAL_ERROR("unexpected write path " + write_path)
					});
					break;
				}
				if (this.stream_case.has_prefix("remote")) {
					this.bodies.set(write_path, request.args.get(1).get_string());
					this.writes++;
					request.reply(new OLLMrpc.Response() { msg = "ok" });
					break;
				}
				try {
					GLib.FileUtils.set_contents(write_path, request.args.get(1).get_string());
				} catch (GLib.Error e) {
					request.reply(new OLLMrpc.Response() {
						error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
					});
					break;
				}
				this.writes++;
				if (this.writes == 1 && this.stream_case != "existing") {
					this.first_write = request;
					return true;
				}
				request.reply(new OLLMrpc.Response() { msg = "ok" });
				break;

			case "File.changed.check":
				request.reply(new OLLMrpc.Response() {
					msg = "0"
				});
				break;

			case "FileHistory.parts":
				var history_id = request.args.get(0).get_int64();
				var oldest_pending = false;
				if (request.args.size > 1) {
					oldest_pending = request.args.get(1).get_boolean();
				}
				if (oldest_pending && this.pending.size > 0 && history_id == this.pending.get(0).id) {
					history_id = 43320;
				}
				this.parts_request_history_id = history_id;
				this.reply_parts_for_history(request, history_id);
				break;

			case "FileDiffPart.apply":
				var action = request.args.get(1).get_int();
				var part = this.parts.get(0);
				var row = this.pending.get(0);
				if (part.id != request.args.get(0).get_int64() || (action != -1 && action != 0)) {
					request.reply(new OLLMrpc.Response() {
						error = new OLLMrpc.Error.INTERNAL_ERROR("unexpected review decision")
					});
					break;
				}
				try {
					if (action == -1) {
						GLib.File.new_for_path(row.path).delete();
						this.bodies.unset(row.path);
					}
					if (action == 0) {
						GLib.FileUtils.set_contents(row.path, part.hunk_add);
						this.bodies.set(row.path, part.hunk_add);
					}
				} catch (GLib.Error e) {
					request.reply(new OLLMrpc.Response() {
						error = new OLLMrpc.Error.INTERNAL_ERROR(e.message)
					});
					break;
				}
				row.reviewed = action == -1 ? 1 : 0;
				part.accepted = action;
				part.new_line_end = action == -1 ? 0 : part.hunk_add.split("\n").length;
				request.reply(new OLLMrpc.Response() {
					msg = action == -1 ? "2" : "",
					retval = OLLMrpc.val("o", part)
				});
				break;

			default:
				request.reply(new OLLMrpc.Response() {
					error = new OLLMrpc.Error.INTERNAL_ERROR("unhandled " + request.method)
				});
				break;
		}
		this.replies++;
		return true;
	}

	protected override async void run_test(
		ApplicationCommandLine command_line,
		string[] remaining_args
	) throws Error
	{
		var path_case = remaining_args.length > 1 ? remaining_args[1] : "";
		this.stream_failed = path_case != "";
		Gtk.init();
		if (path_case == "offline-review") {
			yield this.offline(command_line);
			this.stream_failed = false;
			return;
		}
		if (path_case == "gtktest1-bare-existing") {
			yield this.gtktest1_bare_existing(command_line);
			this.stream_failed = false;
			return;
		}
		if (path_case == "gtktest1-review-baseline") {
			yield this.gtktest1_review_paint(command_line);
			this.stream_failed = false;
			return;
		}
		if (path_case == "gtktest1-review-legacy-parts") {
			this.gtktest1_review_legacy_parts(command_line);
			this.stream_failed = false;
			return;
		}
		OLLMfiles.rpc_register();
		OLLMrpc.Request.register_mock(this);
		var sock = GLib.Path.build_filename(GLib.Environment.get_tmp_dir(),
			"ollm-review-flow-" + GLib.get_monotonic_time().to_string() + ".sock");
		this.listen = new OLLMrpc.Transport.SocketListen(sock);
		this.check(command_line, this.listen.start(), "stub socket did not listen");
		this.manager = new OLLMfiles.ProjectManager();
		var rpc = new OLLMrpc.Client.SocketSession("", "review-flow.pid", sock);
		this.manager.replace_rpc(rpc);
		this.manager.buffer_provider = new OLLMcoder.BufferProvider();
		var connected = yield rpc.connect(new OLLMrpc.Request() {
			method = "RPC-Daemon.hello",
			args = OLLMrpc.args("iss", 1, "review-flow", OLLMchat.VERSION)
		});
		if (!connected) {
			this.fail(command_line, "connect failed " + rpc.connect_error.message);
		}
		this.editor = new OLLMcoder.SourceView(this.manager);
		var child = this.editor.get_first_child();
		while (child != null) {
			if (child is OLLMcoder.Diff.ReviewBar) {
				this.bar = (OLLMcoder.Diff.ReviewBar) child;
			}
			child = child.get_next_sibling();
		}
		this.check(command_line, this.bar != null, "review bar missing");
		if (path_case != "") {
			try {
				yield this.write_stream(command_line, path_case);
				this.stream_failed = false;
			} finally {
				this.listen.stop();
			}
			return;
		}

		var pending_a = this.project_path + "/pending-a.vala";
		var pending_b = this.project_path + "/pending-b.vala";
		var pending_c = this.project_path + "/pending-c.vala";
		var readme_path = this.project_path + "/README.md";
		this.bodies.set(pending_a, "old line\n");
		this.bodies.set(pending_b, "bee line\n");
		this.bodies.set(pending_c, "cee line\n");
		this.bodies.set(readme_path, "readme body\n");
		this.pending.add(new OLLMfiles.FileWithHistory() {
			id = 1,
			path = pending_a,
			last_change_type = "modified",
			approve_id = 1,
			reject_id = 1
		});
		this.parts.add(this.hunk(1, "old line", "new line"));
		var project = new OLLMfiles.Folder(this.manager) {
			path = this.project_path,
			is_project = true
		};
		yield this.manager.activate_project(project, true);
		yield this.settle();
		command_line.print("activate %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file == null,
			"activate opened a file " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.parts.size == 0,
			"activate bar " + this.snapshot());
		this.check(command_line, this.accept_state() == "false",
			"activate accept shown " + this.snapshot());

		this.pending.clear();
		yield this.editor.open_file(new OLLMfiles.File(this.manager) {
			path = readme_path,
			is_text = true
		});
		yield this.settle();
		command_line.print("readme %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == readme_path,
			"readme stolen " + this.snapshot());
		this.check(command_line, this.editor.source_view.buffer.text.contains("readme body"),
			"readme buffer " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.parts.size == 0 &&
			this.bar.queue.size == 1 &&
			this.bar.queue.get(0).path == pending_a,
			"readme bar " + this.snapshot());
		this.check(command_line, this.accept_state() == "false",
			"readme accept shown " + this.snapshot());

		yield this.editor.open_file(new OLLMfiles.File(this.manager) {
			path = pending_a,
			is_text = true
		});
		yield this.settle();
		command_line.print("pending-a %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == pending_a,
			"pending-a not open " + this.snapshot());
		this.check(command_line, this.bar.visible && this.accept_state() == "true" &&
			this.bar.parts.size == 1,
			"pending-a bar " + this.snapshot());

		this.pending.add(new OLLMfiles.FileWithHistory() {
			id = 1,
			path = pending_a,
			last_change_type = "modified",
			approve_id = 1,
			reviewed = 1
		});
		this.pending.add(new OLLMfiles.FileWithHistory() {
			id = 2,
			path = pending_b,
			last_change_type = "modified",
			approve_id = 2,
			reject_id = 2
		});
		this.parts.add(this.hunk(2, "bee line", "bee new"));
		yield this.manager.review_files.refresh();
		yield this.settle();
		command_line.print("stay %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == pending_a,
			"finish left pending-a " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.queue.size == 1 &&
			this.bar.queue.get(0).path == pending_b,
			"finish bar " + this.snapshot());

		yield this.editor.open_file(new OLLMfiles.File(this.manager) {
			path = pending_b,
			is_text = true
		});
		yield this.settle();
		command_line.print("pending-b %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == pending_b,
			"pending-b not open " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.parts.size == 1 &&
			this.bar.parts.get(0).file_history_id == 2,
			"pending-b bar " + this.snapshot());

		this.pending.clear();
		this.pending.add(new OLLMfiles.FileWithHistory() {
			id = 2,
			path = pending_b,
			last_change_type = "modified",
			approve_id = 2,
			reviewed = 1
		});
		yield this.manager.review_files.refresh();
		yield this.settle();
		command_line.print("stay-b %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == pending_b,
			"last file left pending-b " + this.snapshot());

		this.pending.clear();
		yield this.editor.open_file(new OLLMfiles.File(this.manager) {
			path = readme_path,
			is_text = true
		});
		yield this.settle();
		command_line.print("readme-again %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == readme_path,
			"empty queue stole readme " + this.snapshot());
		this.check(command_line, !this.bar.visible,
			"bar stayed after leaving the finished file " + this.snapshot());

		this.pending.add(new OLLMfiles.FileWithHistory() {
			id = 3,
			path = pending_c,
			last_change_type = "added",
			approve_id = 3,
			reject_id = 3
		});
		this.parts.add(this.hunk(3, "", "cee line"));
		this.listen.broadcast(new OLLMrpc.Notification() {
			method = "event.project.invalidate_cache",
			message = this.project_path
		});
		yield this.settle();
		command_line.print("notify %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == readme_path,
			"notification left readme " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.queue.size == 1 &&
			this.bar.queue.get(0).path == pending_c,
			"notification bar " + this.snapshot());
		this.listen.stop();
	}

	/**
	 * Drive review paint and SEARCH/REPLACE on a GtkSource buffer.
	 *
	 * No daemon and no RPC. Paint the pending hunk, match the four
	 * contextual hunks against ''contents()'', apply the ranges, then
	 * paint the staged hunks from ''staged_before'' the same way
	 * {@link OLLMcoder.SourceView} does.
	 *
	 * @param command_line test output and exit status
	 */
	/**
	 * gtktest1 session shape: bare whole-file body on an existing project file.
	 * Target: {@link OLLMfiles.FileChange.apply_changes} errors, buffer unchanged.
	 */
	private async void gtktest1_bare_existing(ApplicationCommandLine command_line) throws Error
	{
		var stamp = GLib.get_monotonic_time().to_string();
		var path = "/tmp/ollm-gtktest1-bare-" + stamp + ".txt";
		var lines = new string[25];
		for (var i = 0; i < lines.length; i++) {
			lines[i] = "Line %d".printf(i + 1);
		}
		var before = string.joinv("\n", lines) + "\n";
		GLib.FileUtils.set_contents(path, before, before.length);
		this.manager = new OLLMfiles.ProjectManager();
		this.manager.buffer_provider = new OLLMcoder.BufferProvider();
		var file = new OLLMfiles.File(this.manager) {
			path = path,
			id = 1,
			is_text = true
		};
		this.manager.buffer_provider.create_buffer(file);
		file.buffer.replace_text(before);
		var bare = "";
		for (var j = 23; j <= 35; j++) {
			bare += "Line %d\n".printf(j);
		}
		var change = new OLLMfiles.FileChange(file) {
			replacement = bare
		};
		yield change.apply_changes();
		command_line.print("gtktest1-bare-existing result=%s error=%s buffer_lines=%d\n",
			change.result, change.has_error.to_string(), file.buffer.get_line_count());
		this.check(command_line, change.has_error,
			"gtktest1-bare-existing: expected has_error");
		this.check(command_line, change.has_error && change.result.has_prefix("Rejected:") &&
			change.result.contains("SEARCH/REPLACE hunks"),
			"gtktest1-bare-existing: wrong result " + change.result);
		this.check(command_line, file.buffer.contents() == before,
			"gtktest1-bare-existing: buffer must not change");
		GLib.FileUtils.remove(path);
	}

	/**
	 * gtktest1 stacked pending rows: queue ''approve_id'' is newest
	 * but paint uses ''FileHistory.parts(id, oldest_pending=true)''.
	 */
	private async void gtktest1_review_paint(
		ApplicationCommandLine command_line
	) throws Error
	{
		const int64 OLDEST_HIST = 43320;
		const int64 NEWEST_HIST = 43324;
		var stamp = GLib.get_monotonic_time().to_string();
		this.project_path = "/tmp/ollm-gtktest1-review-" + stamp;
		var file_path = this.project_path + "/testing_file.txt";
		var disk_lines = new string[35];
		for (var i = 0; i < disk_lines.length; i++) {
			disk_lines[i] = "Line %d".printf(i + 1);
		}
		this.bodies.set(file_path, string.joinv("\n", disk_lines) + "\n");
		var append = "";
		for (var j = 26; j <= 35; j++) {
			append += "Line %d\n".printf(j);
		}
		this.parts.clear();
		this.pending.clear();
		this.parts_request_history_id = -1;
		this.parts.add(this.gtktest1_append_hunk(OLDEST_HIST, 1, 26, append));
		this.parts.add(this.gtktest1_append_hunk(NEWEST_HIST, 2, 1, "Line twenty-three\n"));
		this.pending.add(new OLLMfiles.FileWithHistory() {
			id = 113069,
			path = file_path,
			last_change_type = "modified",
			approve_id = NEWEST_HIST,
			reject_id = NEWEST_HIST
		});
		OLLMfiles.rpc_register();
		OLLMrpc.Request.register_mock(this);
		var sock = GLib.Path.build_filename(GLib.Environment.get_tmp_dir(),
			"ollm-gtktest1-review-" + stamp + ".sock");
		this.listen = new OLLMrpc.Transport.SocketListen(sock);
		this.check(command_line, this.listen.start(), "stub socket did not listen");
		this.manager = new OLLMfiles.ProjectManager();
		var rpc = new OLLMrpc.Client.SocketSession("", "gtktest1-review.pid", sock);
		this.manager.replace_rpc(rpc);
		this.manager.buffer_provider = new OLLMcoder.BufferProvider();
		var connected = yield rpc.connect(new OLLMrpc.Request() {
			method = "RPC-Daemon.hello",
			args = OLLMrpc.args("iss", 1, "gtktest1-review", OLLMchat.VERSION)
		});
		if (!connected) {
			this.fail(command_line, "connect failed " + rpc.connect_error.message);
		}
		this.editor = new OLLMcoder.SourceView(this.manager);
		var child = this.editor.get_first_child();
		while (child != null) {
			if (child is OLLMcoder.Diff.ReviewBar) {
				this.bar = (OLLMcoder.Diff.ReviewBar) child;
			}
			child = child.get_next_sibling();
		}
		this.check(command_line, this.bar != null, "review bar missing");
		var project = new OLLMfiles.Folder(this.manager) {
			path = this.project_path,
			is_project = true
		};
		yield this.manager.activate_project(project, true);
		yield this.editor.open_file(new OLLMfiles.File(this.manager) {
			path = file_path,
			is_text = true
		});
		yield this.settle();
		command_line.print("gtktest1-review-baseline parts_request=%lld approve_id=%lld bar_parts=%d\n",
			this.parts_request_history_id, NEWEST_HIST, this.bar.parts.size);
		this.check(command_line, this.manager.review_files.file_map.get(file_path).approve_id == NEWEST_HIST,
			"gtktest1-review-baseline: queue head must stay newest");
		this.check(command_line, this.parts_request_history_id == OLDEST_HIST,
			"gtktest1-review-baseline: paint must use oldest history row");
		this.check(command_line, this.bar.parts.size > 0 &&
			this.bar.parts.get(0).file_history_id == OLDEST_HIST,
			"gtktest1-review-baseline: bar hunks from oldest row");
		command_line.print("gtktest1-review-baseline lines=%d diff_add=%d text_lines=%d\n",
			this.editor.current_buffer.get_line_count(),
			this.gtktest1_count_diff_add_lines(),
			this.editor.current_buffer.text.split("\n").length);
		this.check(command_line, this.editor.current_buffer.get_line_count() == 35,
			"gtktest1-review-baseline: editor line count");
		this.check(command_line,
			this.editor.current_buffer.get_source_marks_at_line(0, "diff-add").length() == 0,
			"gtktest1-review-baseline: line 1 must not be green");
		for (var line = 25; line < 35; line++) {
			this.check(command_line,
				this.editor.current_buffer.get_source_marks_at_line(line, "diff-add").length() > 0,
				"gtktest1-review-baseline: line %d should be green append".printf(line + 1));
		}
		this.check(command_line, this.gtktest1_count_diff_add_lines() == 10,
			"gtktest1-review-baseline: expected ten green append lines");
		this.listen.stop();
	}

	/**
	 * Legacy ''FileHistory.parts(approve_id)'' with newest row (**43324**)
	 * would paint one green line at the top (gtktest1 bug symptom).
	 */
	private void gtktest1_review_legacy_parts(ApplicationCommandLine command_line) throws Error
	{
		const int64 NEWEST_HIST = 43324;
		this.parts.clear();
		this.parts.add(this.gtktest1_append_hunk(NEWEST_HIST, 2, 1, "Line twenty-three\n"));
		this.parts_request_history_id = -1;
		var request = new OLLMrpc.Request() {
			method = "FileHistory.parts",
			args = OLLMrpc.args("xb", NEWEST_HIST, false)
		};
		this.check(command_line, this.dispatch(request), "legacy parts dispatch failed");
		this.check(command_line, this.parts_request_history_id == NEWEST_HIST,
			"legacy parts must target newest history id");
	}

	private void reply_parts_for_history(OLLMrpc.Request request, int64 history_id)
	{
		var matched = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		foreach (var part in this.parts) {
			if (part.file_history_id != history_id) {
				continue;
			}
			matched.add(part);
		}
		if (matched.size < 1) {
			request.reply(new OLLMrpc.Response() {
				id = request.id
			});
			return;
		}
		request.reply(new OLLMrpc.Response() {
			id = request.id,
			retval = OLLMrpc.val("o", matched)
		});
	}

	private int gtktest1_count_diff_add_lines()
	{
		var n = 0;
		for (var line = 0; line < this.editor.current_buffer.get_line_count(); line++) {
			if (this.editor.current_buffer.get_source_marks_at_line(line, "diff-add").length() > 0) {
				n++;
			}
		}
		return n;
	}

	private OLLMfiles.FileDiffPart gtktest1_append_hunk(
		int64 history_id,
		int64 part_id,
		int line_start,
		string added
	) {
		var line_count = added.split("\n").length;
		if (added.has_suffix("\n")) {
			line_count--;
		}
		return new OLLMfiles.FileDiffPart() {
			id = part_id,
			file_history_id = history_id,
			hunk_remove = "",
			hunk_add = added,
			old_line_start = line_start,
			old_line_end = line_start - 1,
			new_line_start = line_start,
			new_line_end = line_start + line_count - 1
		};
	}

	private async void offline(ApplicationCommandLine command_line) throws Error
	{
		this.manager = new OLLMfiles.ProjectManager();
		this.manager.buffer_provider = new OLLMcoder.BufferProvider();
		var file = new OLLMfiles.File(this.manager) {
			path = "/tmp/ollm-offline-review.txt",
			is_text = true
		};
		this.manager.buffer_provider.create_buffer(file);
		var source = "π\nseparate\nparagraph\n    before\n    old\n        inside\n    after\n\n" +
			"\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\told\n\t\tinside";
		file.buffer.replace_text(source);
		var view = new OLLMcoder.ChangeView((GtkSource.Buffer) file.buffer);
		var hunks = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		hunks.add(this.hunk(1, "    old", "    old"));
		hunks.get(0).old_line_start = 5;
		hunks.get(0).old_line_end = 5;
		hunks.get(0).new_line_start = 5;
		hunks.get(0).new_line_end = 5;
		view.apply(view.proposal(file, hunks));
		command_line.print("paint contents=%s text=%s parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(), view.parts.size);
		var buffer = (GtkSource.Buffer) file.buffer;
		var start = Gtk.TextIter();
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		var end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);

		var rows = new Gee.ArrayList<OLLMfiles.FileChangePart>();
		rows.add(new OLLMfiles.FileChangePart(0, "before\nold\ninside\n"));
		rows.add(new OLLMfiles.FileChangePart(1, ""));
		rows.add(new OLLMfiles.FileChangePart(2, "before\nnew\n\n    nested\n"));
		rows.add(new OLLMfiles.FileChangePart(0, "new\n"));
		rows.add(new OLLMfiles.FileChangePart(1, ""));
		rows.add(new OLLMfiles.FileChangePart(2, "updated  \n"));
		rows.add(new OLLMfiles.FileChangePart(0, "after\n"));
		rows.add(new OLLMfiles.FileChangePart(1, ""));
		rows.add(new OLLMfiles.FileChangePart(2, ""));
		rows.add(new OLLMfiles.FileChangePart(0, "old\ninside\n"));
		rows.add(new OLLMfiles.FileChangePart(1, ""));
		rows.add(new OLLMfiles.FileChangePart(2, "last\n  child"));
		var edit = new OLLMfiles.FileChange.with_changes(file, rows);
		edit.from_source = true;
		edit.source_text = file.buffer.contents();
		yield edit.apply_changes();
		command_line.print("match result=%s staged=%s edits=%d\n",
			edit.result, edit.source_text.escape(), edit.edits.size);
		for (var i = 0; i < edit.edits.size; i++) {
			command_line.print("edit %d start=%d end=%d replace=%s remove=%s\n",
				i, edit.edits.get(i).start, edit.edits.get(i).end,
				edit.edits.get(i).replacement.escape(), edit.edits.get(i).removed.escape());
		}
		this.check(command_line, edit.result == "applied", "offline-review: match failed " + edit.result);

		file.staged_before = file.buffer.contents();
		var first_before = file.staged_before;
		file.buffer.apply_ranges(edit.edits, edit.source_text);
		command_line.print("ranges contents=%s text=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape());
		this.check(command_line, buffer.get_selection_bounds(out start, out end) &&
			buffer.get_text(start, end, true) == "oldish",
			"offline-review: ranges cleared an unrelated selection");
		var ranged_text = file.buffer.get_text();
		command_line.print("ranges newline=%s gtk_lines=%d source_lines=%d\n",
			ranged_text.has_suffix("\n").to_string(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length);
		var saved_parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		saved_parts.add_all(view.parts);
		command_line.print("saved parts=%d\n", saved_parts.size);
		for (var i = 0; i < saved_parts.size; i++) {
			command_line.print("saved part %d unchanged=%s old=%d-%d new=%d-%d add=%s\n",
				i, saved_parts.get(i).unchanged.to_string(),
				saved_parts.get(i).old_line_start, saved_parts.get(i).old_line_end,
				saved_parts.get(i).new_line_start, saved_parts.get(i).new_line_end,
				saved_parts.get(i).hunk_add.escape());
		}

		file.staged_edits.clear();
		foreach (var hunk in edit.edits) {
			file.staged_edits.add(hunk);
		}
		var parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		var differ = new OLLMfiles.Diff.Differ(file.staged_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		for (var i = 0; i < parts.size; i++) {
			command_line.print("staged part %d old=%d-%d new=%d-%d remove=%s add=%s\n",
				i, parts.get(i).old_line_start, parts.get(i).old_line_end,
				parts.get(i).new_line_start, parts.get(i).new_line_end,
				parts.get(i).hunk_remove.escape(), parts.get(i).hunk_add.escape());
		}
		file.staged_parts = parts;
		var first_parts = parts;
		var next = view.proposal(file, parts);
		command_line.print("C live parts=%d next parts=%d\n", view.parts.size, next.parts.size);
		if (view.parts.size > 0 && next.parts.size > 0) {
			command_line.print("C compare0=%d\n", view.parts.get(0).compare(next.parts.get(0)));
		}
		view.apply(next);
		command_line.print("C contents=%s text=%s parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(), view.parts.size);
		var has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("C select=%s text=%s\n", has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("C mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.empty = true;
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("D contents=%s select=%s text=%s\n",
			file.buffer.contents().escape(), has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("D mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);

		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		command_line.print("B live parts=%d next parts=%d\n", view.parts.size, next.parts.size);
		for (var i = 0; i < view.parts.size; i++) {
			command_line.print("B live part %d unchanged=%s old=%d-%d new=%d-%d add=%s compare=%d\n",
				i, view.parts.get(i).unchanged.to_string(),
				view.parts.get(i).old_line_start, view.parts.get(i).old_line_end,
				view.parts.get(i).new_line_start, view.parts.get(i).new_line_end,
				view.parts.get(i).hunk_add.escape(),
				view.parts.get(i).compare(next.parts.get(i)));
		}
		view.apply(next);
		command_line.print("B contents=%s text=%s parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(), view.parts.size);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("B select=%s text=%s\n", has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("B mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		view.apply(view.proposal(file, parts));
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("B refresh contents=%s select=%s text=%s\n",
			file.buffer.contents().escape(), has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("B refresh mark=%d line=%d text=%s gtk_lines=%d source_lines=%d\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length);
		var second = new Gee.ArrayList<OLLMfiles.FileChange>();
		second.add(new OLLMfiles.FileChange() {
			start = 2,
			end = 3,
			replacement = "SEPARATE\n",
			removed = "separate\n"
		});
		file.buffer.apply_ranges(second, file.buffer.contents());
		command_line.print("E ranges contents=%s text=%s select=%s gtk_lines=%d source_lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_selection_bounds(out start, out end).to_string(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length);
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		for (var i = 0; i < parts.size; i++) {
			command_line.print("E staged part %d old=%d-%d new=%d-%d remove=%s add=%s\n",
				i, parts.get(i).old_line_start, parts.get(i).old_line_end,
				parts.get(i).new_line_start, parts.get(i).new_line_end,
				parts.get(i).hunk_remove.escape(), parts.get(i).hunk_add.escape());
		}
		next = view.proposal(file, parts);
		command_line.print("E painted parts=%d next parts=%d\n", view.parts.size, next.parts.size);
		if (view.parts.size > 0 && next.parts.size > 0) {
			command_line.print("E painted compare0=%d\n", view.parts.get(0).compare(next.parts.get(0)));
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("G contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("G mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var live = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			view.parts.clear();
			view.parts.add_all(live.parts);
		}
		command_line.print("F live parts=%d next parts=%d\n", view.parts.size, next.parts.size);
		if (view.parts.size > 0) {
			command_line.print("F live part 0 unchanged=%s old=%d-%d new=%d-%d add=%s\n",
				view.parts.get(0).unchanged.to_string(),
				view.parts.get(0).old_line_start, view.parts.get(0).old_line_end,
				view.parts.get(0).new_line_start, view.parts.get(0).new_line_end,
				view.parts.get(0).hunk_add.escape());
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("F contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("F mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		command_line.print("E live parts=%d next parts=%d\n", view.parts.size, next.parts.size);
		for (var i = 0; i < view.parts.size && i < next.parts.size; i++) {
			command_line.print("E live part %d unchanged=%s old=%d-%d new=%d-%d add=%s compare=%d\n",
				i, view.parts.get(i).unchanged.to_string(),
				view.parts.get(i).old_line_start, view.parts.get(i).old_line_end,
				view.parts.get(i).new_line_start, view.parts.get(i).new_line_end,
				view.parts.get(i).hunk_add.escape(),
				view.parts.get(i).compare(next.parts.get(i)));
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("E contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("E mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		var before_second = file.buffer.contents();
		file.buffer.apply_ranges(second, file.buffer.contents());
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(before_second, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		for (var i = 0; i < parts.size; i++) {
			command_line.print("L staged part %d old=%d-%d new=%d-%d remove=%s add=%s\n",
				i, parts.get(i).old_line_start, parts.get(i).old_line_end,
				parts.get(i).new_line_start, parts.get(i).new_line_end,
				parts.get(i).hunk_remove.escape(), parts.get(i).hunk_add.escape());
		}
		next = view.proposal(file, parts);
		command_line.print("L painted parts=%d next parts=%d gtk_lines=%d source_lines=%d\n",
			view.parts.size, next.parts.size, buffer.get_line_count(),
			(int) file.buffer.contents().split("\n").length);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < view.parts.size && i < next.parts.size; i++) {
			command_line.print("L live part %d unchanged=%s old=%d-%d new=%d-%d add=%s compare=%d\n",
				i, view.parts.get(i).unchanged.to_string(),
				view.parts.get(i).old_line_start, view.parts.get(i).old_line_end,
				view.parts.get(i).new_line_start, view.parts.get(i).new_line_end,
				view.parts.get(i).hunk_add.escape(),
				view.parts.get(i).compare(next.parts.get(i)));
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("L contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("L mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		next = view.proposal(file, parts);
		command_line.print("M painted parts=%d next parts=%d compare0=%d\n",
			view.parts.size, next.parts.size,
			view.parts.get(0).compare(next.parts.get(0)));
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("M contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("M mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		file.buffer.replace_text(file.buffer.contents());
		view.parts.clear();
		view.empty = true;
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("H contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("H mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		var remove_tag = buffer.tag_table.lookup("diff-remove");
		Gtk.TextIter cursor;
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("N strip contents=%s text=%s select=%s textsel=%s gtk_lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape(),
			buffer.get_line_count());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("N strip mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("N contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("N mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		var add_tag = buffer.tag_table.lookup("diff-add");
		Gtk.TextIter tag_start;
		Gtk.TextIter tag_end;
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		command_line.print("O strip contents=%s text=%s gtk_lines=%d source_lines=%d parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length,
			view.parts.size);
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		command_line.print("O next parts=%d kept lines=%d\n",
			next.parts.size, (int) view.proposal(file,
				new Gee.ArrayList<OLLMfiles.FileDiffPart>()).parts.get(0).hunk_add.split("\n").length);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < view.parts.size && i < next.parts.size; i++) {
			command_line.print("O live part %d unchanged=%s old=%d-%d new=%d-%d add=%s compare=%d\n",
				i, view.parts.get(i).unchanged.to_string(),
				view.parts.get(i).old_line_start, view.parts.get(i).old_line_end,
				view.parts.get(i).new_line_start, view.parts.get(i).new_line_end,
				view.parts.get(i).hunk_add.escape(),
				view.parts.get(i).compare(next.parts.get(i)));
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("O contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("O mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		if (!file.buffer.get_text().has_suffix("\n")) {
			buffer.get_end_iter(out end);
			buffer.insert(ref end, "\n", -1);
		}
		command_line.print("R ranges contents=%s text=%s gtk_lines=%d source_lines=%d select=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length,
			buffer.get_selection_bounds(out start, out end).to_string());
		next = view.proposal(file, first_parts);
		command_line.print("R kept lines=%d next parts=%d\n",
			(int) view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>()).parts.get(0).hunk_add.split("\n").length,
			next.parts.size);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("R contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("R mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		add_tag = buffer.tag_table.lookup("diff-add");
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		if (file.buffer.get_text().has_suffix("\n")) {
			buffer.get_end_iter(out end);
			start = end;
			start.backward_char();
			buffer.delete(ref start, ref end);
		}
		command_line.print("T strip contents=%s text=%s gtk_lines=%d source_lines=%d select=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length,
			buffer.get_selection_bounds(out start, out end).to_string());
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		command_line.print("T kept lines=%d next parts=%d\n",
			(int) view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>()).parts.get(0).hunk_add.split("\n").length,
			next.parts.size);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < next.parts.size; i++) {
			command_line.print("T next part %d unchanged=%s old=%d-%d new=%d-%d remove=%s add=%s\n",
				i, next.parts.get(i).unchanged.to_string(),
				next.parts.get(i).old_line_start, next.parts.get(i).old_line_end,
				next.parts.get(i).new_line_start, next.parts.get(i).new_line_end,
				next.parts.get(i).hunk_remove.escape(),
				next.parts.get(i).hunk_add.escape());
		}
		for (var i = 0; i < view.parts.size && i < next.parts.size; i++) {
			command_line.print("T live part %d unchanged=%s old=%d-%d new=%d-%d add=%s compare=%d\n",
				i, view.parts.get(i).unchanged.to_string(),
				view.parts.get(i).old_line_start, view.parts.get(i).old_line_end,
				view.parts.get(i).new_line_start, view.parts.get(i).new_line_end,
				view.parts.get(i).hunk_add.escape(),
				view.parts.get(i).compare(next.parts.get(i)));
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("T contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("T mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		add_tag = buffer.tag_table.lookup("diff-add");
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		if (file.buffer.get_text().has_suffix("\n")) {
			buffer.get_end_iter(out end);
			start = end;
			start.backward_char();
			buffer.delete(ref start, ref end);
		}
		view.parts.clear();
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		command_line.print("U strip contents=%s text=%s gtk_lines=%d parts=%d next=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_line_count(), view.parts.size, next.parts.size);
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("U contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("U mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		file.buffer.apply_ranges(second, file.buffer.contents());
		command_line.print("X ranges contents=%s text=%s select=%s gtk_lines=%d source_lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_selection_bounds(out start, out end).to_string(),
			buffer.get_line_count(), (int) file.buffer.contents().split("\n").length);
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		command_line.print("X kept lines=%d next parts=%d live parts=%d\n",
			(int) view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>()).parts.get(0).hunk_add.split("\n").length,
			next.parts.size, view.parts.size);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < view.parts.size && i < next.parts.size; i++) {
			command_line.print("X live part %d unchanged=%s old=%d-%d new=%d-%d add=%s compare=%d\n",
				i, view.parts.get(i).unchanged.to_string(),
				view.parts.get(i).old_line_start, view.parts.get(i).old_line_end,
				view.parts.get(i).new_line_start, view.parts.get(i).new_line_end,
				view.parts.get(i).hunk_add.escape(),
				view.parts.get(i).compare(next.parts.get(i)));
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("X contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("X mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text("aaa\nbbb\nccc");
		view.parts.clear();
		var whole = new OLLMfiles.FileDiffPart() {
			unchanged = true,
			old_line_start = 1,
			old_line_end = 3,
			new_line_start = 1,
			new_line_end = 3,
			hunk_add = "aaa\nbbb\nccc"
		};
		whole.update_sum();
		view.parts.add(whole);
		next = new OLLMcoder.ChangeView(null);
		var y0 = new OLLMfiles.FileDiffPart() {
			unchanged = true,
			old_line_start = 1,
			old_line_end = 1,
			new_line_start = 1,
			new_line_end = 1,
			hunk_add = "aaa"
		};
		y0.update_sum();
		next.parts.add(y0);
		var y1 = new OLLMfiles.FileDiffPart() {
			old_line_start = 2,
			old_line_end = 1,
			new_line_start = 2,
			new_line_end = 3,
			hunk_add = "INS\n"
		};
		y1.update_sum();
		next.parts.add(y1);
		var y2 = new OLLMfiles.FileDiffPart() {
			unchanged = true,
			old_line_start = 2,
			old_line_end = 3,
			new_line_start = 4,
			new_line_end = 5,
			hunk_add = "bbb\nccc"
		};
		y2.update_sum();
		next.parts.add(y2);
		view.apply(next);
		command_line.print("Y contents=%s text=%s gtk_lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_line_count());

		file.buffer.replace_text("aaa\nbbb\nccc");
		view.parts.clear();
		whole = new OLLMfiles.FileDiffPart() {
			unchanged = true,
			old_line_start = 1,
			old_line_end = 3,
			new_line_start = 1,
			new_line_end = 3,
			hunk_add = "aaa\nbbb\nccc"
		};
		whole.update_sum();
		view.parts.add(whole);
		next = new OLLMcoder.ChangeView(null);
		var z0 = new OLLMfiles.FileDiffPart() {
			unchanged = true,
			old_line_start = 1,
			old_line_end = 1,
			new_line_start = 1,
			new_line_end = 1,
			hunk_add = "aaa"
		};
		z0.update_sum();
		next.parts.add(z0);
		var z1 = new OLLMfiles.FileDiffPart() {
			old_line_start = 2,
			old_line_end = 1,
			new_line_start = 2,
			new_line_end = 2,
			hunk_add = "INS"
		};
		z1.update_sum();
		next.parts.add(z1);
		var z2 = new OLLMfiles.FileDiffPart() {
			unchanged = true,
			old_line_start = 2,
			old_line_end = 3,
			new_line_start = 3,
			new_line_end = 4,
			hunk_add = "bbb\nccc"
		};
		z2.update_sum();
		next.parts.add(z2);
		view.apply(next);
		command_line.print("Z contents=%s text=%s gtk_lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			buffer.get_line_count());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		file.buffer.apply_ranges(second, file.buffer.contents());
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < next.parts.size; i++) {
			if (!next.parts.get(i).hunk_add.has_suffix("\n")) {
				continue;
			}
			command_line.print("W trailing part %d add=%s\n",
				i, next.parts.get(i).hunk_add.escape());
			next.parts.get(i).hunk_add = next.parts.get(i).hunk_add + "\n";
			next.parts.get(i).update_sum();
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("W contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("W mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		add_tag = buffer.tag_table.lookup("diff-add");
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < next.parts.size; i++) {
			if (!next.parts.get(i).hunk_add.has_suffix("\n")) {
				continue;
			}
			next.parts.get(i).hunk_add = next.parts.get(i).hunk_add + "\n";
			next.parts.get(i).update_sum();
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("P contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("P mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		view.apply(view.proposal(file, parts));
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("P refresh contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		file.buffer.apply_ranges(second, file.buffer.contents());
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < next.parts.size; i++) {
			if (!next.parts.get(i).hunk_add.has_suffix("\n")) {
				continue;
			}
			next.parts.get(i).hunk_add = next.parts.get(i).hunk_add + "\n";
			next.parts.get(i).update_sum();
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("Q contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("Q mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		add_tag = buffer.tag_table.lookup("diff-add");
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < next.parts.size; i++) {
			if (!next.parts.get(i).hunk_add.has_suffix("\n")) {
				continue;
			}
			next.parts.get(i).hunk_add = next.parts.get(i).hunk_add + "\n";
			next.parts.get(i).update_sum();
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("V first contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("V first mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		file.buffer.apply_ranges(second, file.buffer.contents());
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		for (var i = 0; i < next.parts.size; i++) {
			if (!next.parts.get(i).hunk_add.has_suffix("\n")) {
				continue;
			}
			next.parts.get(i).hunk_add = next.parts.get(i).hunk_add + "\n";
			next.parts.get(i).update_sum();
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("V second contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("V second mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		view.apply(view.proposal(file, parts));
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("V refresh contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		add_tag = buffer.tag_table.lookup("diff-add");
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		next = view.proposal(file, first_parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("S first contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("S first mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		file.buffer.apply_ranges(second, file.buffer.contents());
		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (!cursor.has_tag(remove_tag)) {
				if (!cursor.forward_line()) {
					break;
				}
				continue;
			}
			var line_end = cursor;
			if (!line_end.ends_line()) {
				line_end.forward_to_line_end();
			}
			if (!line_end.is_end()) {
				line_end.forward_char();
			}
			buffer.delete(ref cursor, ref line_end);
		}
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		differ = new OLLMfiles.Diff.Differ(first_before, file.buffer.contents());
		differ.diff();
		foreach (var patch in differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			parts.add(part);
		}
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		view.apply(next);
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("S second contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		end = start;
		end.forward_chars(6);
		command_line.print("S second mark=%d line=%d text=%s\n",
			start.get_offset(), start.get_line(), buffer.get_text(start, end, true).escape());
		view.apply(view.proposal(file, parts));
		has_select = buffer.get_selection_bounds(out start, out end);
		command_line.print("S refresh contents=%s text=%s select=%s textsel=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			has_select.to_string(),
			(has_select ? buffer.get_text(start, end, true) : "").escape());

		file.buffer.replace_text(ranged_text);
		view.parts.clear();
		view.parts.add_all(saved_parts);
		parts = first_parts;
		buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
			file.buffer.get_text().index_of("oldish")));
		end = start;
		end.forward_chars("oldish".length);
		buffer.select_range(start, end);
		buffer.create_mark("untouched", start, true);

		remove_tag = buffer.tag_table.lookup("diff-remove");
		buffer.get_start_iter(out cursor);
		while (!cursor.is_end()) {
			if (cursor.has_tag(remove_tag)) {
				var line_end = cursor;
				if (!line_end.ends_line()) {
					line_end.forward_to_line_end();
				}
				if (!line_end.is_end()) {
					line_end.forward_char();
				}
				buffer.delete(ref cursor, ref line_end);
				continue;
			}
			if (!cursor.forward_line()) {
				break;
			}
		}
		add_tag = buffer.tag_table.lookup("diff-add");
		buffer.get_start_iter(out tag_start);
		buffer.get_end_iter(out tag_end);
		buffer.remove_tag(add_tag, tag_start, tag_end);
		buffer.remove_tag(remove_tag, tag_start, tag_end);
		buffer.remove_source_marks(tag_start, tag_end, "diff-add");
		buffer.remove_source_marks(tag_start, tag_end, "diff-remove");
		next = view.proposal(file, parts);
		if (view.parts.size > 0) {
			var kept = view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
			var lines = kept.parts.get(0).hunk_add.split("\n");
			view.parts.clear();
			for (var i = 0; i < next.parts.size; i++) {
				var inc = next.parts.get(i);
				var add = "";
				if (inc.new_line_end >= inc.new_line_start &&
					inc.new_line_start >= 1 &&
					inc.new_line_end <= lines.length) {
					add = string.joinv("\n", lines[inc.new_line_start - 1:inc.new_line_end]);
				}
				var live = new OLLMfiles.FileDiffPart() {
					unchanged = true,
					old_line_start = inc.old_line_start,
					old_line_end = inc.old_line_end,
					new_line_start = inc.new_line_start,
					new_line_end = inc.new_line_end,
					hunk_add = add
				};
				live.update_sum();
				view.parts.add(live);
			}
		}
		command_line.print("A live parts=%d next parts=%d\n", view.parts.size, next.parts.size);
		view.apply(next);
		command_line.print("staged contents=%s text=%s parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(), view.parts.size);

		var expected = "π\nseparate\nparagraph\n    before\n    updated  \n\n        nested\n\n" +
			"\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child";
		var painted = file.buffer.get_text();
		var staged_ok = file.buffer.contents() == expected;
		var getter_ok = file.buffer.get_text() == painted;
		var review_ok = painted != expected;
		has_select = buffer.get_selection_bounds(out start, out end);
		var selected = has_select ? buffer.get_text(start, end, true) : "";
		command_line.print("staged select=%s text=%s\n", has_select.to_string(), selected.escape());
		buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
		command_line.print("staged mark=%d line=%d\n", start.get_offset(), start.get_line());
		var select_ok = has_select && selected == "oldish";

		file.pending_update = true;
		view.apply(view.proposal(file, parts));
		command_line.print("pending refresh contents=%s text=%s parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(), view.parts.size);
		var pending_ok = file.buffer.contents() == expected;

		var save_text = file.buffer.contents();
		file.pending_update = false;
		file.buffer.replace_text(save_text);
		view.parts.clear();
		view.empty = true;
		view.apply(view.proposal(file, parts));
		command_line.print("readback contents=%s text=%s parts=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(), view.parts.size);
		var readback_ok = file.buffer.contents() == expected;

		this.check(command_line, staged_ok, "offline-review: staged paint left the wrong source text");
		this.check(command_line, getter_ok, "offline-review: contents() changed the painted review buffer");
		this.check(command_line, review_ok, "offline-review: staged paint left no review lines");
		this.check(command_line, select_ok, "offline-review: staged paint cleared an unrelated selection");
		this.check(command_line, pending_ok, "offline-review: pending refresh left the wrong source text");
		this.check(command_line, readback_ok, "offline-review: readback paint left the wrong source text");

		var probe = new OLLMfiles.File(this.manager) {
			path = "/tmp/ollm-offline-whole.txt",
			is_text = true
		};
		this.manager.buffer_provider.create_buffer(probe);
		probe.buffer.replace_text("    new\n");
		var dummy = new OLLMfiles.DummyFileBuffer(probe);
		dummy.replace_text("    new\n");
		command_line.print("offline whole probe gtk contents=%s text=%s dummy contents=%s text=%s\n",
			probe.buffer.contents().escape(), probe.buffer.get_text().escape(),
			dummy.contents().escape(), dummy.get_text().escape());

		file.staged_before = file.buffer.contents();
		file.buffer.replace_text("    new\n");
		command_line.print("offline whole replace contents=%s text=%s before=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			file.staged_before.escape());
		var later_parts = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		var later_differ = new OLLMfiles.Diff.Differ(file.staged_before, file.buffer.contents());
		later_differ.diff();
		foreach (var patch in later_differ.patches) {
			var part = new OLLMfiles.FileDiffPart() {
				hunk_remove = string.joinv("\n", patch.old_lines()),
				hunk_add = string.joinv("\n", patch.new_lines()),
				old_line_start = patch.old_line_start,
				old_line_end = patch.old_line_end,
				new_line_start = patch.new_line_start,
				new_line_end = patch.new_line_end
			};
			part.update_sum();
			later_parts.add(part);
		}
		command_line.print("offline whole parts=%d\n", later_parts.size);
		for (var i = 0; i < later_parts.size; i++) {
			command_line.print("offline whole part %d old=%d-%d new=%d-%d add=%s remove=%s\n",
				i, later_parts.get(i).old_line_start, later_parts.get(i).old_line_end,
				later_parts.get(i).new_line_start, later_parts.get(i).new_line_end,
				later_parts.get(i).hunk_add.escape(), later_parts.get(i).hunk_remove.escape());
		}
		view.parts.clear();
		view.empty = true;
		view.apply(view.proposal(file, later_parts));
		command_line.print("offline whole paint contents=%s text=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape());
		var flush_save = file.buffer.contents();
		var staged_save = "    new\n";
		var restored_save = flush_save;
		if (!flush_save.has_suffix("\n") && staged_save.has_suffix("\n") &&
			flush_save == staged_save[0:staged_save.length - 1]) {
			restored_save = staged_save;
		}
		command_line.print("offline whole flush=%s staged=%s restored=%s\n",
			flush_save.escape(), staged_save.escape(), restored_save.escape());
		this.check(command_line, restored_save == staged_save,
			"offline-review: whole-file save dropped the staged trailing newline");

		file.buffer.replace_text("aaa\nWanderlust\nPages turn slowly");
		var eof_buffer = (GtkSource.Buffer) file.buffer;
		Gtk.TextIter eof_start;
		eof_buffer.get_iter_at_line(out eof_start, 2);
		var eof_end = eof_start;
		eof_end.forward_to_line_end();
		eof_buffer.apply_tag(eof_buffer.tag_table.lookup("diff-remove"), eof_start, eof_end);
		var eof_edits = new Gee.ArrayList<OLLMfiles.FileChange>();
		eof_edits.add(new OLLMfiles.FileChange(file) {
			start = 2,
			end = 3,
			replacement = "Wanderlust\nNEW LAST"
		});
		file.buffer.apply_ranges(eof_edits, "aaa\nWanderlust\nNEW LAST");
		command_line.print("offline eof contents=%s text=%s\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape());
		this.check(command_line,
			file.buffer.contents() == "aaa\nWanderlust\nNEW LAST" &&
			file.buffer.get_text().contains("NEW LAST\nPages turn slowly"),
			"offline-review: last-line write glued a red review line");

		file.buffer.replace_text("aaa\nWanderlust");
		var eof_append = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
		eof_append.add(new OLLMfiles.FileDiffPart() {
			old_line_start = 3,
			old_line_end = 2,
			new_line_start = 3,
			new_line_end = 4,
			hunk_add = "dew\ndoor"
		});
		eof_append.get(0).update_sum();
		file.buffer.replace_text("aaa\nWanderlust\ndew\ndoor");
		var eof_view = new OLLMcoder.ChangeView((GtkSource.Buffer) file.buffer);
		var eof_next = eof_view.proposal(file, eof_append);
		var eof_kept = eof_view.proposal(file, new Gee.ArrayList<OLLMfiles.FileDiffPart>());
		var eof_lines = eof_kept.parts.get(0).hunk_add.split("\n");
		eof_view.parts.clear();
		for (var i = 0; i < eof_next.parts.size; i++) {
			var inc = eof_next.parts.get(i);
			var add = "";
			if (inc.new_line_end >= inc.new_line_start &&
				inc.new_line_start >= 1 &&
				inc.new_line_end <= eof_lines.length) {
				add = string.joinv("\n", eof_lines[inc.new_line_start - 1:inc.new_line_end]);
			}
			var live = new OLLMfiles.FileDiffPart() {
				unchanged = true,
				old_line_start = inc.old_line_start,
				old_line_end = inc.old_line_end,
				new_line_start = inc.new_line_start,
				new_line_end = inc.new_line_end,
				hunk_add = add
			};
			live.update_sum();
			eof_view.parts.add(live);
		}
		eof_view.apply(eof_next);
		eof_next = eof_view.proposal(file, eof_append);
		eof_view.apply(eof_next);
		command_line.print("offline eof append contents=%s text=%s lines=%d\n",
			file.buffer.contents().escape(), file.buffer.get_text().escape(),
			((GtkSource.Buffer) file.buffer).get_line_count());
		this.check(command_line,
			file.buffer.contents() == "aaa\nWanderlust\ndew\ndoor" &&
			file.buffer.get_text() == "aaa\nWanderlust\ndew\ndoor" &&
			((GtkSource.Buffer) file.buffer).get_line_count() == 4,
			"offline-review: EOF append paint added extra blank lines");
	}

	/**
	 * Replay one write block without a live model or file daemon.
	 *
	 * @param command_line test output and exit status
	 * @param path_case fresh, deleted, existing, or a remote edit case
	 */
	private async void write_stream(
		GLib.ApplicationCommandLine command_line,
		string path_case
	) throws GLib.Error {
		this.stream_case = path_case;
		this.project_path = GLib.DirUtils.make_tmp("ollm-write-stream-XXXXXX");
		var path = GLib.Path.build_filename(this.project_path, "sample.txt");
		try {
			if (path_case == "existing") {
				GLib.FileUtils.set_contents(path, "old\n");
				this.bodies.set(path, "old\n");
			}
			// avoid async vala ctor bug
			var project = new OLLMfiles.Folder(this.manager);
			project.path = this.project_path;
			project.is_project = true;
			yield this.manager.activate_project(project, true);

			var tool = new OLLMtools.EditMode.Tool(this.manager);
			tool.capture = new OLLMtools.EditMode.Stream.with_tool(tool, new OLLMtools.EditMode.Request());
			if (path_case.has_prefix("remote")) {
				if (path_case == "remote-headless") {
					this.manager.buffer_provider = new OLLMfiles.BufferProviderBase();
				}
				this.bodies.set(path, "    before\n    old\n    after\n");
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n<<<<<<< SEARCH\nabsent\n" +
					"=======\n    new\n>>>>>>> REPLACE\n<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.wait_until(() => tool.capture.changes.size > 0 && tool.capture.applying == 0);
				this.check(command_line, this.calls.contains("File.read"), path_case + ": no daemon read");
				this.check(command_line, tool.capture.changes.size == 1 &&
					tool.capture.changes.get(0).result == "SEARCH matched 0 times." && this.writes == 0,
					path_case + ": expected a failed match, not a read error or a save");
				var file = tool.capture.changes.get(0).file;
				this.check(command_line, file.buffer.get_text() == "    before\n    old\n    after\n" &&
					file.buffer.locate("    old", true, true).has_key(1),
					path_case + ": daemon text was not loaded and searched verbatim");
				if (path_case == "remote-headless") {
					// avoid async vala ctor bug
					var change = new OLLMfiles.FileChange(file);
					change.start = 2;
					change.end = 3;
					change.replacement = "    new";
					yield file.buffer.apply_edit(change);
					this.check(command_line, file.buffer.get_text() == "    before\n    new\n    after\n",
						path_case + ": memory edit did not preserve the surrounding lines");
				}

				var prefix = "π\rseparate\u2029paragraph\n";
				var decoys = "\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n";
				var source = prefix + "    before\r\n    old\r\n        inside\r\n    after\r\n\r\n" +
					decoys + "\told\n\t\tinside";
				this.bodies.set(path, source);
				file.buffer.replace_text(source);
				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n" +
					"<<<<<<< SEARCH\nbefore\n=======\nstaged\n>>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\n    old\n        inside\n=======\nnew\n>>>>>>> REPLACE\n" +
					"<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.wait_until(() => tool.capture.changes.size == 2 && tool.capture.applying == 0);
				this.check(command_line, tool.capture.changes.size == 2 &&
					tool.capture.changes.get(1).result.contains("SEARCH matched 2 ranges in " + path) &&
					tool.capture.changes.get(1).result.contains("Add surrounding lines"),
					path_case + ": an exact-indentation match must not win");
				this.check(command_line, this.writes == 0 && file.buffer.get_text() == source &&
					this.bodies.get(path) == source, path_case + ": a failed later hunk published changes");

				if (path_case == "remote-review") {
					var review_source = source.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
					this.bodies.set(path, review_source);
					file.buffer.replace_text(review_source);
					var hunk = this.hunk(1, "    old", "    old");
					hunk.old_line_start = 5;
					hunk.old_line_end = 5;
					hunk.new_line_start = 5;
					hunk.new_line_end = 5;
					this.pending.add(new OLLMfiles.FileWithHistory() {
						id = 1,
						path = path,
						last_change_type = "modified",
						approve_id = 1,
						reject_id = 1
					});
					this.parts.add(hunk);
					yield this.editor.open_file(file);
					yield this.settle();
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					buffer.get_iter_at_offset(out start, file.buffer.get_text().char_count(
						file.buffer.get_text().index_of("oldish")));
					var end = start;
					end.forward_chars("oldish".length);
					buffer.select_range(start, end);
					buffer.create_mark("untouched", start, true);
					var before_select = buffer.get_selection_bounds(out start, out end);
					command_line.print("remote-review before write select=%s textsel=%s same_buffer=%s bar_parts=%d bar_id=%s bar_history=%s\n",
						before_select.to_string(),
						(before_select ? buffer.get_text(start, end, true) : "").escape(),
						(this.editor.source_view.buffer == (Gtk.TextBuffer) file.buffer).to_string(),
						this.bar.parts.size,
						this.bar.parts.size > 0 ? this.bar.parts.get(0).id.to_string() : "none",
						this.bar.parts.size > 0 ? this.bar.parts.get(0).file_history_id.to_string() : "none");
					buffer.end_user_action.connect(() => {
						var range_select = buffer.get_selection_bounds(out start, out end);
						buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
						command_line.print("remote-review after ranges select=%s mark=%d line=%d contents=%s text=%s contents_nl=%s text_nl=%s gtk_lines=%d\n",
							range_select.to_string(), start.get_offset(), start.get_line(),
							file.buffer.contents().escape(), file.buffer.get_text().escape(),
							file.buffer.contents().has_suffix("\n").to_string(),
							file.buffer.get_text().has_suffix("\n").to_string(),
							buffer.get_line_count());
					});
					this.manager.file_staged.connect((staged) => {
						if (staged != file) {
							return;
						}
						var staged_select = buffer.get_selection_bounds(out start, out end);
						var selected = staged_select ? buffer.get_text(start, end, true) : "";
						buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
						var mark_offset = start.get_offset();
						var mark_line = start.get_line();
						buffer.get_iter_at_mark(out start, buffer.get_insert());
					var last_line = Gtk.TextIter();
					buffer.get_end_iter(out last_line);
					last_line.set_line(buffer.get_line_count() - 1);
					var last_end = last_line;
					if (!last_end.ends_line()) {
						last_end.forward_to_line_end();
					}
					var remove_tag = buffer.tag_table.lookup("diff-remove");
					command_line.print("remote-review file_staged pending=%s contents=%s text=%s select=%s textsel=%s mark=%d mark_line=%d cursor=%d cursor_line=%d bar_parts=%d bar_id=%s bar_history=%s hunk0_new=%d contents_nl=%s text_nl=%s gtk_lines=%d last=%s last_remove=%s\n",
						file.pending_update.to_string(), file.buffer.contents().escape(),
						file.buffer.get_text().escape(), staged_select.to_string(), selected.escape(),
						mark_offset, mark_line, start.get_offset(), start.get_line(),
						this.bar.parts.size,
						this.bar.parts.size > 0 ? this.bar.parts.get(0).id.to_string() : "none",
						this.bar.parts.size > 0 ? this.bar.parts.get(0).file_history_id.to_string() : "none",
						this.bar.parts.size > 0 ? this.bar.parts.get(0).new_line_start : -1,
						file.buffer.contents().has_suffix("\n").to_string(),
						file.buffer.get_text().has_suffix("\n").to_string(),
						buffer.get_line_count(),
						buffer.get_text(last_line, last_end, true).escape(),
						(remove_tag != null && last_line.has_tag(remove_tag)).to_string());
					command_line.print("remote-review file_staged parts=%d", file.staged_parts.size);
					for (var i = 0; i < file.staged_parts.size; i++) {
						command_line.print(" [%d %s old=%d-%d new=%d-%d add=%s remove=%s]",
							i, file.staged_parts.get(i).unchanged.to_string(),
							file.staged_parts.get(i).old_line_start, file.staged_parts.get(i).old_line_end,
							file.staged_parts.get(i).new_line_start, file.staged_parts.get(i).new_line_end,
							file.staged_parts.get(i).hunk_add.escape(),
							file.staged_parts.get(i).hunk_remove.escape());
					}
					command_line.print("\n");
					if (tool.capture.changes.size > 0) {
						var last = tool.capture.changes.get(tool.capture.changes.size - 1);
						command_line.print("remote-review file_staged change edits=%d source=%s replace=%s result=%s active=%s staged_before=%s\n",
							last.edits.size, last.source_text.escape(), last.replacement.escape(),
							last.result, (this.manager.active_file == file).to_string(),
							file.staged_before.escape());
					}
					});
					tool.capture.turn_done = true;
				}

				if (path_case == "remote") {
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					buffer.get_iter_at_offset(out start, source.char_count(source.index_of("oldish")));
					var end = start;
					end.forward_chars("oldish".length);
					buffer.select_range(start, end);
					buffer.create_mark("untouched", start, true);
				}
				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n" +
					"<<<<<<< SEARCH\nbefore\nold\ninside\n=======\nbefore\nnew\n\n    nested\n" +
					">>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\nnew\n=======\nupdated  \n>>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\nafter\n=======\n>>>>>>> REPLACE\n" +
					"<<<<<<< SEARCH\nold\ninside\n=======\nlast\n  child\n>>>>>>> REPLACE\n" +
					"<</write>>\n", true);
				tool.capture.parser.flush();
				if (path_case == "remote-review") {
					var staged_expected = "π\nseparate\nparagraph\n    before\n    updated  \n\n        nested\n\n" +
						"\toldish\n\t\tinside\n\tOld\n\t\tinside\n\told \n\t\tinside\n\tlast\n\t  child";
					yield this.wait_until(() => file.buffer.contents() == staged_expected);
					var staged_buffer = (GtkSource.Buffer) file.buffer;
					var staged_start = Gtk.TextIter();
					var staged_end = Gtk.TextIter();
					var staged_select = staged_buffer.get_selection_bounds(out staged_start, out staged_end);
					command_line.print("remote-review staged pending=%s applying=%d contents=%s text=%s select=%s textsel=%s writes=%d\n",
						file.pending_update.to_string(), tool.capture.applying,
						file.buffer.contents().escape(), file.buffer.get_text().escape(),
						staged_select.to_string(),
						(staged_select ? staged_buffer.get_text(staged_start, staged_end, true) : "").escape(),
						this.writes);
				}
				yield this.wait_until(() => this.writes == 1 && tool.capture.applying == 0);
				var expected = prefix + "    before\r\n    updated  \r\n\r\n        nested\r\n\r\n" +
					decoys + "\tlast\n\t  child";
				var shown = file.buffer.get_text();
				if (path_case == "remote-review") {
					shown = file.buffer.contents();
					expected = expected.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
				}
				if (path_case == "remote-review") {
					var after_buffer = (GtkSource.Buffer) file.buffer;
					var after_start = Gtk.TextIter();
					var after_end = Gtk.TextIter();
					var after_select = after_buffer.get_selection_bounds(out after_start, out after_end);
					var after_textsel = after_select ? after_buffer.get_text(after_start, after_end, true) : "";
					after_buffer.get_iter_at_mark(out after_start, after_buffer.get_mark("untouched"));
					var after_mark = after_start.get_offset();
					var after_mark_line = after_start.get_line();
					after_buffer.get_iter_at_mark(out after_start, after_buffer.get_insert());
					command_line.print("remote-review writes=%d bodies=%s shown=%s expected=%s text=%s before=%s pending=%s select=%s textsel=%s mark=%d mark_line=%d cursor=%d cursor_line=%d bar_parts=%d hunk0_new=%d contents_nl=%s text_nl=%s gtk_lines=%d\n",
						this.writes, this.bodies.get(path).escape(), shown.escape(), expected.escape(),
						file.buffer.get_text().escape(), file.staged_before.escape(),
						file.pending_update.to_string(), after_select.to_string(), after_textsel.escape(),
						after_mark, after_mark_line, after_start.get_offset(), after_start.get_line(),
						this.bar.parts.size,
						this.bar.parts.size > 0 ? this.bar.parts.get(0).new_line_start : -1,
						file.buffer.contents().has_suffix("\n").to_string(),
						file.buffer.get_text().has_suffix("\n").to_string(),
						after_buffer.get_line_count());
				}
				this.check(command_line, this.writes == 1 && this.bodies.get(path) == expected &&
					shown == expected, path_case + ": wrong contextual replacement");
				if (path_case == "remote") {
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					var end = Gtk.TextIter();
					this.check(command_line, buffer.get_selection_bounds(out start, out end) &&
						buffer.get_text(start, end, true) == "oldish", "Hunks cleared an unrelated selection");
					buffer.get_iter_at_mark(out start, buffer.get_mark("untouched"));
					this.check(command_line, start.get_offset() == expected.char_count(expected.index_of("oldish")),
						"Hunks moved an unrelated mark off its text");
				}
				if (path_case == "remote-review") {
					var painted = file.buffer.get_text();
					this.check(command_line, file.buffer.contents() == expected,
						"Review write left the wrong source text");
					this.check(command_line, file.buffer.get_text() == painted,
						"contents() changed the painted review buffer");
					var buffer = (GtkSource.Buffer) file.buffer;
					var start = Gtk.TextIter();
					var end = Gtk.TextIter();
					this.check(command_line, buffer.get_selection_bounds(out start, out end) &&
						buffer.get_text(start, end, true) == "oldish",
						"Review write cleared an unrelated selection");
				}

				if (path_case == "remote-review") {
					tool.capture.turn_done = true;
					var watch = (GtkSource.Buffer) file.buffer;
					watch.changed.connect(() => {
						var last_line = Gtk.TextIter();
						watch.get_end_iter(out last_line);
						last_line.set_line(watch.get_line_count() - 1);
						var last_end = last_line;
						if (!last_end.ends_line()) {
							last_end.forward_to_line_end();
						}
						var remove_tag = watch.tag_table.lookup("diff-remove");
						command_line.print("remote-review second changed contents=%s text=%s contents_nl=%s text_nl=%s gtk_lines=%d last=%s last_remove=%s\n",
							file.buffer.contents().escape(), file.buffer.get_text().escape(),
							file.buffer.contents().has_suffix("\n").to_string(),
							file.buffer.get_text().has_suffix("\n").to_string(),
							watch.get_line_count(),
							watch.get_text(last_line, last_end, true).escape(),
							(remove_tag != null && last_line.has_tag(remove_tag)).to_string());
					});
				}
				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n    new\n<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.wait_until(() => this.writes == 2 && tool.capture.applying == 0);
				if (path_case == "remote-review") {
					command_line.print("remote-review second writes=%d bodies=%s contents=%s text=%s pending=%s contents_nl=%s text_nl=%s bodies_nl=%s gtk_lines=%d\n",
						this.writes, this.bodies.get(path).escape(),
						file.buffer.contents().escape(), file.buffer.get_text().escape(),
						file.pending_update.to_string(),
						file.buffer.contents().has_suffix("\n").to_string(),
						file.buffer.get_text().has_suffix("\n").to_string(),
						this.bodies.get(path).has_suffix("\n").to_string(),
						((GtkSource.Buffer) file.buffer).get_line_count());
				}
				this.check(command_line, this.writes == 2, path_case + ": edit did not save to daemon");
				this.check(command_line, this.bodies.get(path) == "    new\n",
					path_case + ": wrong saved text: " + this.bodies.get(path).escape());
				this.check(command_line, !GLib.FileUtils.test(path, GLib.FileTest.EXISTS),
					path_case + ": edit created a local file");
				return;
			}
			var notifications = 0;
			var opened = 0;
			var first_text = "";
			var writes_at_open = 0;
			var notified = this.manager.file_writing.connect((file) => {
				if (file.path == path) {
					notifications++;
				}
			});
			var changed = this.editor.file_changed.connect((file) => {
				if (file.path != path) {
					return;
				}
				opened++;
				first_text = this.editor.source_view.buffer.text;
				writes_at_open = this.writes;
			});

			try {
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n");
				yield this.wait_until(() => this.calls.contains("File.fetch") ||
					this.calls.contains("File.exists"));
				this.check(command_line, this.calls.contains("File.fetch") || this.calls.contains("File.exists"),
					path_case + ": opener did not check the path");
				this.check(command_line, this.writes == 0 && opened == 0, "opener wrote or opened the file");
				tool.capture.parser.add("first\n");
				if (path_case == "existing") {
					tool.capture.parser.add("<<<<<<< SEARCH\nold\n=======\n", true);
					tool.capture.parser.flush();
					yield this.settle();
					this.check(command_line, this.writes == 0, "existing file wrote before REPLACE");
					tool.capture.parser.add("ne");
					yield this.wait_until(() => opened > 0 || notifications > 0);
					this.check(command_line, this.writes == 0 && notifications == 1 && opened == 1,
						"existing file did not stream REPLACE into the editor");
					this.check(command_line, this.editor.source_view.buffer.text.contains("ne") &&
						!this.editor.source_view.buffer.text.contains("old"),
						"existing file editor did not append the first REPLACE chunk");
					tool.capture.parser.add("w\n");
					yield this.wait_until(() => this.editor.source_view.buffer.text.contains("new"));
					this.check(command_line, this.editor.source_view.buffer.text.contains("new"),
						"existing file editor did not append the second REPLACE chunk");
					var disk_now = "";
					GLib.FileUtils.get_contents(path, out disk_now);
					this.check(command_line, disk_now == "old\n", "existing file saved before response end");
					tool.capture.parser.add(">>>>>>> REPLACE\n<</write>>\n", true);
					tool.capture.parser.flush();
					yield this.wait_until(() => tool.capture.applying == 0 && tool.capture.changes.size > 0);
					this.check(command_line, this.writes == 0 && notifications == 1,
						"existing file wrote or reopened on close");
					tool.capture.turn_done = true;
					tool.capture.flush.begin();
					yield this.wait_until(() => this.writes > 0);
					this.check(command_line, this.writes == 1, "existing file did not write once at flush");
					var saved = "";
					GLib.FileUtils.get_contents(path, out saved);
					this.check(command_line, saved == "new\n", "existing file has wrong final bytes");
					return;
				}

				yield this.wait_until(() => this.first_write != null);
				this.check(command_line, this.first_write != null,
					path_case + ": no first write before the closer");
				var first = "";
				GLib.FileUtils.get_contents(path, out first);
				this.check(command_line, first == "first" || first == "first\n",
					path_case + ": first write has wrong bytes");
				tool.capture.parser.add("second\n");
				this.check(command_line, this.writes == 1 && notifications == 0 && opened == 0,
					path_case + ": editor opened or second write ran before the first reply");
				this.first_write.reply(new OLLMrpc.Response() { msg = "ok" });
				this.first_write = null;
				yield this.wait_until(() => this.writes >= 2 && opened > 0);
				this.check(command_line, opened == 1 && notifications == 1 &&
					writes_at_open == 1 && first_text == first,
					"%s: editor did not open on first write (writes=%d, writes at open=%d, opens=%d, signals=%d)"
						.printf(path_case, this.writes, writes_at_open, opened, notifications));
				var buffer = this.editor.source_view.buffer;
				var final_body = "";
				GLib.FileUtils.get_contents(path, out final_body);
				this.check(command_line, buffer.text == "first\nsecond\n" && final_body == buffer.text,
					path_case + ": editor and disk did not receive the second chunk before close");
				tool.capture.parser.add("<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.settle();
				this.check(command_line, this.writes == 2 && opened == 1 && notifications == 1 &&
					this.editor.source_view.buffer == buffer, path_case + ": close rewrote or reopened the file");
			} finally {
				this.manager.disconnect(notified);
				this.editor.disconnect(changed);
			}
			if (path_case != "fresh") {
				return;
			}

			// Publish the streamed addition for review after the close.
			this.bodies.set(path, "first\nsecond\n");
			this.pending.add(new OLLMfiles.FileWithHistory() {
				id = 1, path = path, last_change_type = "added", approve_id = 1
			});
			this.parts.add(this.hunk(1, "", this.bodies.get(path)));
			this.parts.get(0).new_line_end = this.parts.get(0).hunk_add.split("\n").length;
			yield this.manager.review_files.refresh();
			var window = new Gtk.Window() { child = this.editor, default_width = 640, default_height = 320 };
			window.present();
			try {
				var widgets = new Gee.ArrayList<Gtk.Widget>();
				var reject = null as Gtk.Button;
				var unapprove = null as Gtk.Button;
				var map = null as Gtk.DrawingArea;
				var banner = null as Gtk.Label;
				widgets.add(this.editor);
				for (var i = 0; i < widgets.size; i++) {
					var node = widgets.get(i);
					for (var child = node.get_first_child(); child != null; child = child.get_next_sibling()) {
						widgets.add(child);
					}
					if (node is Gtk.DrawingArea && node.has_css_class("oc-diff-hunk-map")) {
						map = (Gtk.DrawingArea) node;
					}
					if (node is Gtk.Label && ((Gtk.Label) node).label == "This file was deleted") {
						banner = (Gtk.Label) node;
					}
					if (!(node is Gtk.Button)) {
						continue;
					}
					switch (((Gtk.Button) node).label) {
						case "Reject":
							reject = (Gtk.Button) node;
							break;

						case "Unapprove":
							unapprove = (Gtk.Button) node;
							break;
					}
				}
				this.check(command_line, reject != null && unapprove != null && map != null && banner != null,
					"missing review controls");
				yield this.wait_until(() => reject.visible && map.get_width() > 0);
				this.check(command_line, reject.visible && map.get_width() > 0, "addition not displayed");
				for (var line = 0; line < this.editor.current_buffer.get_line_count(); line++) {
					this.check(command_line,
						this.editor.current_buffer.get_source_marks_at_line(line, "diff-add").length() > 0 &&
						this.editor.current_buffer.get_source_marks_at_line(line, "diff-remove").length() == 0,
						"new file did not start all green");
				}
				this.calls.clear();
				reject.clicked();
				yield this.wait_until(() => this.bar.queue.size == 0 && banner.visible);
				yield this.settle();
				this.check(command_line, banner.visible && !GLib.FileUtils.test(path, GLib.FileTest.EXISTS) &&
					this.editor.current_buffer.text == "" && this.bar.parts.size == 1 &&
					this.bar.parts.get(0).accepted == -1 && !this.calls.contains("File.read"),
					"Reject did not leave the deleted file with its decided band");
				var controllers = map.observe_controllers();
				for (var i = 0u; i < controllers.get_n_items(); i++) {
					var click = controllers.get_item(i) as Gtk.GestureClick;
					if (click != null) {
						// One map unit of padding precedes the first band.
						click.pressed(1, map.content_height * 1.5, map.get_height() / 2.0);
					}
				}
				this.check(command_line, unapprove.visible, "rejected band cannot be selected");
				unapprove.clicked();
				yield this.wait_until(() => this.bar.queue.size == 1 && reject.visible);
				var restored = "";
				GLib.FileUtils.get_contents(path, out restored);
				this.check(command_line, restored == "first\nsecond\n" &&
					this.editor.current_buffer.text == restored && !banner.visible && this.bar.queue.size == 1 &&
					this.bar.parts.size == 1 && this.bar.parts.get(0).accepted == 0,
					"Unapprove did not restore the pending addition");
				for (var line = 0; line < this.editor.current_buffer.get_line_count(); line++) {
					this.check(command_line,
						this.editor.current_buffer.get_source_marks_at_line(line, "diff-add").length() > 0 &&
						this.editor.current_buffer.get_source_marks_at_line(line, "diff-remove").length() == 0,
						"restored lines are not all green");
				}
			} finally {
				window.destroy();
			}
		} finally {
			GLib.FileUtils.unlink(path);
			GLib.DirUtils.remove(this.project_path);
		}
	}

	/**
	 * Wait for a test checkpoint or let the caller report its failure.
	 *
	 * @param ready condition checked while the RPC loop runs
	 */
	private async void wait_until(GLib.SourceFunc ready)
	{
		if (ready()) {
			return;
		}
		var deadline = GLib.get_monotonic_time() + 2 * GLib.TimeSpan.SECOND;
		GLib.Timeout.add(5, () => {
			if (!ready() && GLib.get_monotonic_time() < deadline) {
				return GLib.Source.CONTINUE;
			}
			this.wait_until.callback();
			return GLib.Source.REMOVE;
		});
		yield;
	}

	private async void settle()
	{
		var mark = this.replies;
		var quiet = 0;
		var deadline = GLib.get_monotonic_time() + 3 * 1000000;
		while (GLib.get_monotonic_time() < deadline && quiet < 8) {
			GLib.Idle.add(this.settle.callback);
			yield;
			if (this.replies != mark) {
				mark = this.replies;
				quiet = 0;
				continue;
			}
			quiet++;
		}
	}

	private string accept_state()
	{
		var walk = new Gee.ArrayList<Gtk.Widget>();
		walk.add(this.bar);
		walk.add(this.bar.review_overlay);
		while (walk.size > 0) {
			var node = walk.get(0);
			walk.remove_at(0);
			var button = node as Gtk.Button;
			if (button != null && button.label == "Accept") {
				return button.visible.to_string();
			}
			var child = node.get_first_child();
			while (child != null) {
				walk.add(child);
				child = child.get_next_sibling();
			}
		}
		return "missing";
	}

	private string snapshot()
	{
		var path = "null";
		if (this.editor.current_file != null) {
			path = this.editor.current_file.path;
		}
		var history = "0";
		if (this.bar.parts.size > 0) {
			history = this.bar.parts.get(0).file_history_id.to_string();
		}
		return "path=%s bar=%s parts=%d history=%s accept=%s queue=%d".printf(
			path, this.bar.visible.to_string(), this.bar.parts.size, history,
			this.accept_state(), this.bar.queue.size);
	}

	private OLLMfiles.FileDiffPart hunk(int64 history_id, string removed, string added)
	{
		return new OLLMfiles.FileDiffPart() {
			id = history_id,
			file_history_id = history_id,
			hunk_remove = removed,
			hunk_add = added,
			old_line_start = 1,
			old_line_end = removed == "" ? 0 : 1,
			new_line_start = 1,
			new_line_end = added == "" ? 0 : 1
		};
	}
}

int main(string[] args)
{
	var app = new ReviewFlowTest();
	var status = app.run(args);
	// A deferred command-line error does not set the local exit status.
	return app.stream_failed ? 1 : status;
}

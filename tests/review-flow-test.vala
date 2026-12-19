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
 * finishes that pending file, then delivers a change notification.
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
				var matched = new Gee.ArrayList<OLLMfiles.FileDiffPart>();
				foreach (var part in this.parts) {
					if (part.file_history_id != history_id) {
						continue;
					}
					matched.add(part);
				}
				if (matched.size < 1) {
					request.reply(new OLLMrpc.Response());
					break;
				}
				request.reply(new OLLMrpc.Response() {
					retval = OLLMrpc.val("o", matched)
				});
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
		this.check(command_line, connected, "connect failed " + rpc.connect_error);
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
		command_line.print("advance %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file != null &&
			this.editor.current_file.path == pending_b,
			"advance missed b " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.parts.size == 1 &&
			this.bar.parts.get(0).file_history_id == 2,
			"advance bar " + this.snapshot());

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
		command_line.print("close %s\n", this.snapshot());
		this.check(command_line, this.editor.current_file == null,
			"last file stayed open " + this.snapshot());
		this.check(command_line, !this.bar.visible,
			"bar stayed after the queue emptied " + this.snapshot());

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
			this.editor.current_file.path == pending_c,
			"notification did not open c " + this.snapshot());
		this.check(command_line, this.bar.visible && this.bar.parts.size == 1 &&
			this.bar.parts.get(0).file_history_id == 3,
			"notification bar " + this.snapshot());
		this.listen.stop();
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
				yield this.wait_until(() => this.writes == 1 && tool.capture.applying == 0);
				var expected = prefix + "    before\r\n    updated  \r\n\r\n        nested\r\n\r\n" +
					decoys + "\tlast\n\t  child";
				var shown = file.buffer.get_text();
				if (path_case == "remote-review") {
					shown = file.buffer.contents();
					expected = expected.replace("\r\n", "\n").replace("\r", "\n").replace("\u2029", "\n");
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

				tool.capture.parser.start();
				tool.capture.parser.add("<<write file=\"sample.txt\">>\n    new\n<</write>>\n", true);
				tool.capture.parser.flush();
				yield this.wait_until(() => this.writes == 2 && tool.capture.applying == 0);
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
					yield this.settle();
					this.check(command_line, this.writes == 0 && notifications == 0,
						"existing file wrote or signaled before close");
					tool.capture.parser.add("second\n<</write>>\n", true);
					tool.capture.parser.flush();
					yield this.wait_until(() => this.writes > 0 && tool.capture.applying == 0);
					this.check(command_line, this.writes == 1 && notifications == 0,
						"existing file did not write exactly once on close");
					var saved = "";
					GLib.FileUtils.get_contents(path, out saved);
					this.check(command_line, saved == "first\nsecond\n", "existing file has wrong final bytes");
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

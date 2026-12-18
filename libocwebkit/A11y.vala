/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 3 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with this library; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */

#if ANDROID
using AndroidAtspi;
#elif WINDOWS
using Win32Atspi;
#else
using Atspi;
#endif

/**
 * Accessibility dump for {@link Browser}.
 *
 * Platform tree via ''using'' ({@link Atspi} / {@link Win32Atspi} /
 * {@link AndroidAtspi}) — same shape as {@link A11yParse}. Dump stays
 * a11y. Linux offsloads AT-SPI dump to a GLib worker (main-thread AT-SPI
 * deadlocks; set ''GTK_A11Y=atspi'' before GTK init). On Linux
 * {@link wait_ready} runs ''Atspi.init'' on the GTK thread before the
 * worker; the worker binds libatspi D-Bus watches to a thread-local
 * {@link dump_context} via ''Atspi.set_main_context'' so GTK does not
 * dispatch AT-SPI concurrently (Snappr 2026-09-03 / 2026-09-21). Windows
 * dump stays on the UI thread (COM). Android yields
 * {@link AndroidAtspi.refresh_async} first so the host walk runs on the
 * Android UI thread without GTK sync-waiting (IME ''blockForMain'' ANR).
 * Fill and press go through {@link WebDriver} on every platform. No page
 * JavaScript.
 *
 * == Example ==
 *
 * {{{
 * var a11y = new OLLMwebkit.A11y();
 * var md = yield a11y.dump(uri, title);
 * }}}
 */
public class OLLMwebkit.A11y : GLib.Object
{
	/**
	 * Press-ref id → child-index route from the AT-SPI application root.
	 */
	public Gee.HashMap<int, Gee.ArrayList<int>> press_routes {
		get; private set; default = new Gee.HashMap<int, Gee.ArrayList<int>>();
	}

	/**
	 * Press-ref id → a11y label from the last dump (permission questions).
	 */
	public Gee.HashMap<int, string> press_labels {
		get; private set; default = new Gee.HashMap<int, string>();
	}

	/**
	 * HTML form ''name='' (or ''id='' when name is missing) → child-index path
	 * from the application root (from the last dump; same path shape as
	 * {@link press_routes} values).
	 */
	public Gee.HashMap<string, Gee.ArrayList<int>> html_names {
		get; private set; default = new Gee.HashMap<string, Gee.ArrayList<int>>();
	}

	/**
	 * Nodes from the last {@link dump} (fill_key / press_id + WINDOW coords).
	 */
	public Gee.ArrayList<A11yNode> nodes { get; private set; default = new Gee.ArrayList<A11yNode>(); }

	/**
	 * Host widget whose toplevel is presented before keyboard fill.
	 */
	public Gtk.Widget host { get; set; }

	/**
	 * True after session AT-SPI init succeeded ({@link wait_ready}).
	 */
	public bool ready {
		get {
			return A11y.process_atspi_ready;
		}
	}

	internal static bool process_atspi_ready = false;
	static GLib.Mutex dump_serial = GLib.Mutex();
#if LINUX
	static bool bus_restarted = false;
	GLib.MainContext? dump_context;
	GLib.Mutex scroll_wait_lock;
	GLib.Cond scroll_wait_cond;
	bool scroll_wait_done;
#endif

	public A11y()
	{
		base();
#if LINUX
		this.scroll_wait_lock = GLib.Mutex();
		this.scroll_wait_cond = GLib.Cond();
#endif
	}

#if LINUX
	private void bind_worker_atspi()
	{
		if (this.dump_context != null) {
			return;
		}
		this.dump_context = new GLib.MainContext();
		this.dump_context.push_thread_default();
		Atspi.set_main_context(this.dump_context);
	}

	private void unbind_worker_atspi()
	{
		if (this.dump_context == null) {
			return;
		}
		Atspi.set_main_context(GLib.MainContext.default());
		this.dump_context.pop_thread_default();
		this.dump_context = null;
	}

	/**
	 * Drain worker AT-SPI context then GTK main context so WebKit can answer
	 * without main-thread libatspi dispatch.
	 */
	internal void pump_dbus()
	{
		if (this.dump_context != null) {
			while (this.dump_context.pending()) {
				this.dump_context.iteration(false);
			}
		}
		var main = GLib.MainContext.default();
		while (main.pending()) {
			main.iteration(false);
		}
	}
#endif

	/**
	 * Block until AT-SPI init succeeds. No-op once it has.
	 *
	 * Linux: if the session a11y bus socket is dead, restart
	 * ''at-spi-dbus-bus'' once, then retry ''Atspi.init''.
	 * ''Atspi.exit'' after a miss so a late bus can still connect.
	 * GTK thread only.
	 */
	public async void wait_ready()
	{
		if (A11y.process_atspi_ready) {
			return;
		}
#if LINUX
		while (!A11y.process_atspi_ready) {
			var bus_up = false;
			try {
				var session = GLib.Bus.get_sync(GLib.BusType.SESSION);
				var reply = session.call_sync("org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus",
					"GetAddress", null, new GLib.VariantType("(s)"), GLib.DBusCallFlags.NONE, 3000);
				var addr = reply.get_child_value(0).get_string();
				var a11y = new GLib.DBusConnection.for_address_sync(addr,
					GLib.DBusConnectionFlags.AUTHENTICATION_CLIENT
						| GLib.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, null, null);
				a11y.close_sync();
				bus_up = true;
			} catch (GLib.Error e) {
				GLib.debug("a11y bus probe err=%s", e.message);
			}

			if (bus_up && Atspi.init() != 2) {
				var app_on_desktop = false;
				for (var reg_try = 0; reg_try < 10 && !app_on_desktop; reg_try++) {
					var desktop = get_desktop(0);
					for (var j = 0; j < desktop.get_child_count(); j++) {
						if (desktop.get_child_at_index(j).get_process_id() == (uint) Posix.getpid()) {
							app_on_desktop = true;
							break;
						}
					}
					if (!app_on_desktop) {
						GLib.Timeout.add(500, wait_ready.callback);
						yield;
					}
				}
				if (app_on_desktop) {
					A11y.process_atspi_ready = true;
					break;
				}
				Atspi.exit();
				GLib.debug("a11y wait app not on desktop");
				GLib.Timeout.add(500, wait_ready.callback);
				yield;
				continue;
			}
			if (bus_up) {
				Atspi.exit();
				GLib.debug("a11y wait init miss");
				GLib.Timeout.add(500, wait_ready.callback);
				yield;
				continue;
			}

			if (!A11y.bus_restarted) {
				A11y.bus_restarted = true;
				try {
					GLib.Process.spawn_command_line_sync(
						"systemctl --user restart at-spi-dbus-bus.service");
					GLib.debug("a11y restarted at-spi-dbus-bus");
				} catch (GLib.Error e) {
					GLib.debug("a11y restart bus err=%s", e.message);
				}
			}
			GLib.debug("a11y wait bus not ready");
			GLib.Timeout.add(500, wait_ready.callback);
			yield;
		}
#else
		Atspi.init();
		A11y.process_atspi_ready = true;
#endif
	}

	/**
	 * Project the page accessibility tree to a11y markdown.
	 *
	 * @param url current page URL
	 * @param title document title hint (may be empty)
	 * @return Content + References markdown
	 * @throws GLib.Error when the a11y tree cannot be read
	 */
	public async string dump(string url, string title) throws GLib.Error
	{
#if ANDROID
		yield refresh_async();
		return this.dump_sync(url, title);
#elif WINDOWS
		return this.dump_sync(url, title);
#else
		GLib.debug("a11y dump start url=%s title=%s", url, title);
		yield this.wait_ready();
		GLib.SourceFunc callback = dump.callback;
		GLib.Error? thread_error = null;
		var result = "";
		new GLib.Thread<bool>("ocwebkit-a11y-dump", () => {
			try {
				result = this.dump_sync(url, title);
			} catch (GLib.Error e) {
				thread_error = e;
			}
			Idle.add((owned) callback);
			return true;
		});
		yield;
		if (thread_error != null) {
			GLib.debug("a11y dump stop url=%s err=%s", url, thread_error.message);
			this.nodes = new Gee.ArrayList<A11yNode>();
			this.press_routes = new Gee.HashMap<int, Gee.ArrayList<int>>();
			this.press_labels = new Gee.HashMap<int, string>();
			this.html_names = new Gee.HashMap<string, Gee.ArrayList<int>>();
		}
		if (thread_error == null) {
			GLib.debug("a11y dump stop url=%s nodes=%d", url, this.nodes.size);
		}
		if (thread_error == null && this.nodes.size > 0) {
			return result;
		}
		GLib.debug("backup SPI start url=%s title=%s", url, title);
		var backup_nodes = new Gee.ArrayList<A11yNode>();
		GLib.Error? backup_error = null;
		try {
			var spi = new BackupSpi() {
				inspector_port = WebDriver.instance.inspector_port,
				browser_name = WebDriver.instance.browser_name
			};
			backup_nodes = yield spi.read();
		} catch (GLib.Error read_error) {
			backup_error = read_error;
		}
		if (backup_error != null) {
			GLib.debug("backup SPI stop url=%s title=%s err=%s", url, title, backup_error.message);
			if (thread_error != null) {
				throw thread_error;
			}
			return result;
		}
		GLib.debug("backup SPI stop url=%s title=%s nodes=%u", url, title, backup_nodes.size);
		if (backup_nodes.size == 0) {
			if (thread_error != null) {
				throw thread_error;
			}
			return result;
		}
		this.nodes = backup_nodes;
		this.press_routes = new Gee.HashMap<int, Gee.ArrayList<int>>();
		this.press_labels = new Gee.HashMap<int, string>();
		foreach (var node in backup_nodes) {
			if (!node.pressable) {
				continue;
			}
			this.press_labels.set(node.press_id, node.label);
		}
		var content_lines = new Gee.ArrayList<string>();
		var ref_lines = new Gee.ArrayList<string>();
		foreach (var node in backup_nodes) {
			content_lines.add(node.to_string());
			var ref_line = node.to_ref();
			if (ref_line == "") {
				continue;
			}
			ref_lines.add(ref_line);
		}
		var resolved_title = title;
		return "# Page\n- URL: " + url + "\n- Title: " + resolved_title
			+ "\n\n## Content\n" + string.joinv("\n", content_lines.to_array())
			+ "\n\n## References\n" + string.joinv("", ref_lines.to_array());
#endif
	}

	/**
	 * Worker / UI-thread body for {@link dump}.
	 *
	 * @param url current page URL
	 * @param title document title hint
	 * @return a11y markdown
	 * @throws GLib.Error when the tree cannot be read
	 */
	private string dump_sync(string url, string title) throws GLib.Error
	{
#if LINUX
		Accessible walk_root;
		Gee.ArrayList<int> walk_route;
		A11y.dump_serial.lock();
		this.bind_worker_atspi();
		var locate_err = this.locate_document(url, title, out walk_root, out walk_route);
		if (locate_err != null) {
			this.unbind_worker_atspi();
			A11y.dump_serial.unlock();
			throw locate_err;
		}

		this.unbind_worker_atspi();
		this.pump_dbus();

		this.scroll_wait_lock.lock();
		this.scroll_wait_done = false;
		this.scroll_wait_lock.unlock();
		Idle.add(() => {
			try {
				walk_root.scroll_to(ScrollType.BOTTOM_EDGE);
				walk_root.scroll_to(ScrollType.TOP_EDGE);
			} catch (GLib.Error e) {
				GLib.debug("a11y scroll skip err=%s", e.message);
			}
			this.scroll_wait_lock.lock();
			this.scroll_wait_done = true;
			this.scroll_wait_cond.signal();
			this.scroll_wait_lock.unlock();
			return false;
		});
		this.scroll_wait_lock.lock();
		while (!this.scroll_wait_done) {
			this.scroll_wait_lock.unlock();
			this.pump_dbus();
			this.scroll_wait_lock.lock();
		}
		this.scroll_wait_lock.unlock();

		this.pump_dbus();
		this.bind_worker_atspi();
		var parse = new A11yParse(walk_root, walk_route, this);
		parse.walk();
		this.press_routes = parse.press_routes;
		this.press_labels = parse.press_labels;
		this.html_names = parse.html_names;
		this.nodes = parse.nodes;
		var resolved_title = title;
		if (resolved_title == "") {
			resolved_title = walk_root.get_name() != null ? walk_root.get_name() : "";
		}
		this.unbind_worker_atspi();
		A11y.dump_serial.unlock();
		return "# Page\n- URL: " + url + "\n- Title: " + resolved_title
			+ "\n\n## Content\n" + parse.content
			+ "\n## References\n" + parse.refs;
#else
		if (!A11y.process_atspi_ready) {
			Atspi.init();
			A11y.process_atspi_ready = true;
		}

		Accessible walk_root;
		Gee.ArrayList<int> walk_route;
		var locate_err = this.locate_document(url, title, out walk_root, out walk_route);
		if (locate_err != null) {
			throw locate_err;
		}

		var parse = new A11yParse(walk_root, walk_route);
		parse.walk();
		this.press_routes = parse.press_routes;
		this.press_labels = parse.press_labels;
		this.html_names = parse.html_names;
		this.nodes = parse.nodes;

		if (title == "") {
			title = walk_root.get_name() != null ? walk_root.get_name() : "";
		}
		return "# Page\n- URL: " + url + "\n- Title: " + title
			+ "\n\n## Content\n" + parse.content
			+ "\n## References\n" + parse.refs;
#endif
	}

	/**
	 * Find the document root to walk. On Linux caller holds {@link dump_serial}
	 * and has bound the worker AT-SPI context.
	 *
	 * @return null on success, or the error to throw after unlock
	 */
	private GLib.Error? locate_document(string url, string title,
		out Accessible walk_root, out Gee.ArrayList<int> walk_route)
	{
		walk_route = new Gee.ArrayList<int>();
		Accessible? app = null;
#if LINUX
		for (var attempt = 0; attempt < 10 && app == null; attempt++) {
			this.pump_dbus();
			var desktop = get_desktop(0);
			for (var i = 0; i < desktop.get_child_count(); i++) {
				this.pump_dbus();
				var candidate = desktop.get_child_at_index(i);
				if (candidate.get_process_id() != (uint) Posix.getpid()) {
					continue;
				}
				app = candidate;
				break;
			}
			if (app == null && attempt + 1 < 10) {
				GLib.Thread.usleep(500000);
			}
		}
#else
		var desktop = get_desktop(0);
		for (var i = 0; i < desktop.get_child_count(); i++) {
			var candidate = desktop.get_child_at_index(i);
			if (candidate.get_process_id() != (uint) Posix.getpid()) {
				continue;
			}
			app = candidate;
			break;
		}
#endif
		if (app == null) {
			return new GLib.IOError.FAILED("a11y: no application for pid %u", (uint) Posix.getpid());
		}

		Accessible? by_title = null;
		Accessible? by_url = null;
		Accessible? first_doc = null;
		var by_title_route = new Gee.ArrayList<int>();
		var by_url_route = new Gee.ArrayList<int>();
		var first_route = new Gee.ArrayList<int>();
		var find_acc = new Gee.ArrayList<Accessible>();
		var find_route = new Gee.ArrayList<Gee.ArrayList<int>>();
		find_acc.add(app);
		find_route.add(new Gee.ArrayList<int>());
		while (find_acc.size > 0) {
#if LINUX
			this.pump_dbus();
#endif
			var cur = find_acc.remove_at(find_acc.size - 1);
			var cur_route = find_route.remove_at(find_route.size - 1);
			var role_name = cur.get_role_name();
			if (role_name != "document text" && role_name != "document frame") {
				var child_count = cur.get_child_count();
				if (child_count <= 0) {
					continue;
				}
				for (var j = 0; j < child_count; j++) {
					find_acc.add(cur.get_child_at_index(j));
					var next_route = new Gee.ArrayList<int>();
					foreach (var part in cur_route) {
						next_route.add(part);
					}
					next_route.add(j);
					find_route.add(next_route);
				}
				continue;
			}

			var doc_name = cur.get_name() != null ? cur.get_name() : "";
			var doc_uri = "";
			var hl = cur.get_hyperlink();
			if (hl != null && hl.get_n_anchors() > 0) {
				doc_uri = hl.get_uri(0);
			}
			if (first_doc == null) {
				first_doc = cur;
				first_route = cur_route;
			}
			var title_hit = title != "" && doc_name != ""
				&& (doc_name == title || doc_name.contains(title) || title.contains(doc_name));
			if (title_hit && by_title == null) {
				by_title = cur;
				by_title_route = cur_route;
			}
			var url_hit = url != "" && doc_uri != ""
				&& (doc_uri == url || doc_uri.has_prefix(url) || url.has_prefix(doc_uri));
			if (url_hit && by_url == null) {
				by_url = cur;
				by_url_route = cur_route;
			}
			if (by_title != null) {
				break;
			}
		}

		walk_root = app;
		walk_route = new Gee.ArrayList<int>();
		if (by_title != null) {
			walk_root = by_title;
			walk_route = by_title_route;
		}
		if (by_title == null && by_url != null) {
			walk_root = by_url;
			walk_route = by_url_route;
		}
		if (by_title == null && by_url == null && first_doc != null) {
			walk_root = first_doc;
			walk_route = first_route;
		}
		if (walk_root == app) {
			return new GLib.IOError.FAILED(
				"a11y: no document matching title=%s url=%s", title, url);
		}
		return null;
	}
}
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

// Normally no using. FilesdClient.State.* without this is
// OLLMchat.Settings.FilesdClient.State.* at every site.
using OLLMchat.Settings;

namespace OLLMapp
{
	/**
	 * Android main window — chat-first shell with overlay history and modal settings.
	 *
	 * Same class name as desktop {@link OllmchatWindow} ({@code Window.vala}); Android
	 * builds this file instead of the desktop window.
	 *
	 * @since 1.0
	 */
	public class OllmchatWindow : Adw.ApplicationWindow, ChatUserInterface, OLLMchat.ChatDesktopInterface
	{
		public OLLMchat.ApplicationInterface app { get; construct; }
		public SettingsDialog.MainDialog settings_dialog { get; private set; }
		public OLLMchat.History.Manager history_manager { get; set; default = null; }

		public OLLMchatGtk.ChatWidget chat_widget { get; set; default = null; }

		private Gtk.Stack view_stack;
		private Gtk.Box chat_container;
		private Gtk.Box startup_panel;
		private Adw.HeaderBar header_bar;
		private Gtk.ToggleButton history_toggle_button;
		private Gtk.Button new_chat_button;
		public Agent.Dropdown agent_dropdown { get; set; }
		private OLLMchatGtk.HistoryBrowser? history_browser = null;
		private Android.BootstrapConnectionAdd? bootstrap_dialog = null;
		public Gtk.Label startup_status_label;
		private Adw.ToastOverlay toast_overlay;
		private Adw.Banner tool_error_banner;
		private Adw.ViewStack pane_stack;
		private bool is_tablet = false;
		private Android.AgentManager agent_manager;
		private uint fog_source = 0;
		/**
		 * True while {@link reconnect} is probing or replacing the live RPC.
		 * Agent UI uses this to avoid a transient unavailable dialog.
		 */
		public bool reconnecting = false;

		private bool in_lost_connection = false;

		/**
		 * Last hello {@link OLLMrpc.RpcErrorCode}. Zero when the probe
		 * got no RPC error.
		 */
		private int probe_code = 0;
		private bool unavailable_notice = false;
		public OLLMfiles.ProjectManager? project_manager { 
			get; private set; default = null; }
		/**
		 * UUID key into {@link OLLMchat.Settings.Config2.windows}.
		 */
		public string uuid { get; private set; default = ""; }

		public OLLMchat.Settings.Window window_config()
		{
			if (this.uuid != "") {
				return this.app.config.windows.get(this.uuid);
			}
			if (this.app.config.windows.size == 0) {
				this.uuid = GLib.Uuid.string_random();
				this.app.config.windows.set(
					this.uuid,
					new OLLMchat.Settings.Window()
				);
				this.app.config.save();
				return this.app.config.windows.get(this.uuid);
			}
			foreach (var entry in this.app.config.windows.entries) {
				this.uuid = entry.key;
				return entry.value;
			}
			GLib.error("windows map non-empty but no entries");
		}

		public OLLMchat.Agent.Base? session_agent()
		{
			return this.history_manager.session.agent;
		}

		public GLib.Object above_input_widget()
		{
			return this.chat_widget.above_input;
		}

		public OLLMchat.MessageQueue chat_message_queue()
		{
			return this.chat_widget.queue_view.queue;
		}

		public GLib.Object tab_view()
		{
			return this.pane_stack;
		}

		public void scroll_to_message(int idx)
		{
			if (idx < 0) {
				return;
			}
			this.chat_widget.chat_view.scroll_to_idx(idx);
		}

		public OllmchatWindow(Android.Application app)
		{
			Object(application: app, app: app);
			Android.TouchDebug.try_enable_from_storage ();
			if (OLLMchat.debug_on) {
				GLib.Log.set_default_handler ((dom, lvl, msg) => {
					GLib.stderr.printf (
						"%s: %s\n", dom ?? "", msg);
				});
			}
			this.title = "OLLMchat";
			this.set_default_size(420, 720);

			this.settings_dialog = new SettingsDialog.MainDialog(this);
			this.settings_dialog.closed.connect(() => {
				if (this.chat_widget != null) {
					this.chat_widget.chat_bar.sync_models.begin();
				}
				if (this.history_manager == null) {
					return;
				}
				foreach (var entry in this.app.config.tools.entries) {
					if (!this.history_manager.tools.has_key(entry.key)) {
						continue;
					}
					this.history_manager.tools.get(entry.key).active = entry.value.enabled;
				}
			});
			this.tool_error_banner = new Adw.Banner("") {
				button_label = "Dismiss",
				revealed = false
			};
			this.tool_error_banner.button_clicked.connect(() => {
				this.tool_error_banner.revealed = false;
			});
			this.notification.connect((notif) => {
				switch (notif.method) {
					case "client.filesd.retry":
						this.view_stack.visible_child_name = "startup";
						this.startup_status_label.label = "Checking desktop environment…";
						this.app.config.filesd_client.state = FilesdClient.State.ENABLED;
						this.app.config.save();
						this.reconnect.begin(true, (obj, res) => {
							this.reconnect.end(res);
							this.view_stack.visible_child_name = "chat";
						});
						return;

					case "client.filesd.connect":
						this.view_stack.visible_child_name = "startup";
						this.startup_status_label.label = "Connecting to the desktop…";
						this.reconnecting = true;
						this.reconnect.begin(true, (obj, res) => {
							this.reconnect.end(res);
							this.view_stack.visible_child_name = "chat";
							if (this.app.config.filesd_client.state
								!= FilesdClient.State.LIVE) {
								return;
							}
							var empty = this.history_manager.create_new_session();
							empty.project_path =
								this.history_manager.session.project_path;
							empty.agent_name = "agent-pi";
							this.chat_widget.switch_to_session.begin(empty);
						});
						return;

					case "Banner.show":
						var text = notif.message;
						if (notif.object_type == "SearchFault" && notif.args.size >= 3) {
							var detail = notif.args.get(2).get_string();
							text = ((OLLMchat.Settings.SearchFault) notif.args.get(0).get_int()).text(
								(OLLMchat.Settings.SearchSlot) notif.args.get(1).get_int(),
								detail != null ? detail : "", this.app.config);
						}
						this.tool_error_banner.title = text;
						this.tool_error_banner.revealed = true;
						return;

					case "Toast.show":
						this.toast_overlay.add_toast(new Adw.Toast(notif.message));
						return;

					case "Alert.show":
						var alert = new Adw.AlertDialog("Alert", notif.message);
						alert.add_response("ok", "OK");
						alert.choose.begin(this, null);
						return;

					default:
						return;
				}
			});

			var toolbar_view = new Adw.ToolbarView();
			this.header_bar = new Adw.HeaderBar();

			this.history_toggle_button = new Gtk.ToggleButton() {
				icon_name = "sidebar-show-symbolic",
				tooltip_text = "History",
				visible = false
			};
			this.header_bar.pack_start(this.history_toggle_button);

			this.new_chat_button = new Gtk.Button() {
				icon_name = "list-add-symbolic",
				tooltip_text = "New Chat",
				sensitive = false,
				visible = false
			};
			this.new_chat_button.clicked.connect(() => {
				if (this.history_manager == null || this.chat_widget == null) {
					return;
				}
				this.history_toggle_button.active = false;
				var new_session = this.history_manager.create_new_session();
				this.chat_widget.switch_to_session.begin(new_session);
			});
			this.header_bar.pack_start(this.new_chat_button);

			this.agent_dropdown = new Android.AgentDropdown(this);
			this.header_bar.set_title_widget(this.agent_dropdown);

			var settings_button = new Gtk.Button() {
				icon_name = "applications-system-symbolic",
				tooltip_text = "Settings"
			};
			settings_button.clicked.connect(() => {
				this.settings_dialog.show_dialog.begin();
			});
			this.header_bar.pack_end(settings_button);

			this.header_bar.pack_end(new About());

			toolbar_view.add_top_bar(this.header_bar);
			toolbar_view.add_top_bar(this.tool_error_banner);

			this.chat_container = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
				hexpand = true,
				vexpand = true,
			};
			this.pane_stack = new Adw.ViewStack() {
				hexpand = true,
				vexpand = true,
			};
			this.startup_status_label = new Gtk.Label ("Connecting…") {
				margin_top = 8,
				halign = Gtk.Align.CENTER,
				wrap = true,
				wrap_mode = Pango.WrapMode.WORD,
				max_width_chars = 40,
			};
			var startup_spinner = new Adw.Spinner () {
				halign = Gtk.Align.CENTER,
				width_request = 48,
				height_request = 48,
			};
			this.startup_panel = new Gtk.Box (
				Gtk.Orientation.VERTICAL, 12) {
				margin_top = 24,
				margin_bottom = 24,
				margin_start = 24,
				margin_end = 24,
				halign = Gtk.Align.CENTER,
				valign = Gtk.Align.CENTER,
				vexpand = true,
			};
			this.startup_panel.append (startup_spinner);
			this.startup_panel.append (this.startup_status_label);

			this.view_stack = new Gtk.Stack () {
				hexpand = true,
				vexpand = true,
				transition_type = Gtk.StackTransitionType.NONE,
				visible_child_name = "startup",
			};
			this.view_stack.add_named (this.startup_panel, "startup");
			this.view_stack.add_named (this.chat_container, "chat");

			this.history_toggle_button.toggled.connect(() => {
				var showing = this.history_toggle_button.active;
				if (showing) {
					this.view_stack.visible_child_name = "history";
					this.history_toggle_button.icon_name =
						"sidebar-hide-symbolic";
					if (this.history_browser == null) {
						return;
					}
					GLib.Idle.add(() => {
						this.history_browser.scrolled_window.vadjustment.value = 0;
						this.history_browser.search_entry.grab_focus();
						return false;
					});
					return;
				}
				this.view_stack.visible_child_name = "chat";
				this.history_toggle_button.icon_name =
					"sidebar-show-symbolic";
			});

			if (Android.TouchDebug.enabled) {
				var touch_hud = new Gtk.Label ("") {
					halign = Gtk.Align.FILL,
					valign = Gtk.Align.END,
					margin_bottom = 8,
					margin_start = 8,
					margin_end = 8,
					wrap = true,
					selectable = true,
					css_classes = { "dim-label" },
				};
				var content_overlay = new Gtk.Overlay ();
				content_overlay.set_child (this.view_stack);
				content_overlay.add_overlay (touch_hud);
				toolbar_view.content = content_overlay;
				new Android.TouchDebug (this, touch_hud);
			} else {
				toolbar_view.content = this.view_stack;
			}
			this.toast_overlay = new Adw.ToastOverlay() {
				child = toolbar_view
			};
			this.content = this.toast_overlay;

			(this as Gtk.Widget).realize.connect(() => {
				this.load_config_and_initialize.begin();
			});
		}

		private async void load_config_and_initialize()
		{
			this.app.config = (this.app as Android.Application).load_config();
			var connection_tls = new Android.ConnectionConfigTls.for_config(this.app.config);
			connection_tls.apply();
			Android.ToolsRegistration.setup_config_defaults(this.app.config);

			if (this.app.config.connections.size == 0) {
				GLib.message (
					"OllmchatWindow: connections=0 showing bootstrap");
				yield this.show_bootstrap_dialog("");
				return;
			}

			var startup = new Android.Startup(this);
			startup.reinitialize.connect(() => {
				this.load_config_and_initialize.begin();
			});

			this.view_stack.visible_child_name = "startup";
			this.startup_status_label.label = "Connecting…";

			if (yield startup.run(this.app.config)) {
				this.startup_status_label.label = "Opening chat…";
				yield this.initialize_client(this.app.config);
				return;
			}

			this.chat_container.append (new Gtk.Label(
				"Could not start chat. Open Settings to verify your connection and model."
			) {
				margin_top = 24,
				margin_bottom = 24,
				margin_start = 24,
				margin_end = 24,
				wrap = true,
				vexpand = true,
			});
			this.view_stack.visible_child_name = "chat";
		}

		private async void show_bootstrap_dialog(string error_message)
		{
			if (this.bootstrap_dialog == null) {
				this.bootstrap_dialog = new Android.BootstrapConnectionAdd();
			}
			this.bootstrap_dialog.show_bootstrap();

			if (error_message != "") {
				var alert = new Adw.AlertDialog(
					"Connection Failed",
					error_message + " Please configure your connection settings."
				);
				alert.add_response("ok", "Configure");
				yield alert.choose(this, null);
			}

			this.bootstrap_dialog.error_occurred.connect((error_msg) => {
				var alert = new Adw.AlertDialog(
					"Configuration Error",
					error_msg
				);
				alert.add_response("ok", "OK");
				alert.choose.begin(this, null);
			});

			this.bootstrap_dialog.closed.connect(() => {
				if (this.bootstrap_dialog.verified_connection == null) {
					(this.app as Gtk.Application).quit();
					return;
				}

				this.bootstrap_dialog.verified_connection.is_default = true;
				this.bootstrap_dialog.verified_connection.name = "Default";

				var config = new OLLMchat.Settings.Config2();
				config.connections.set(
					this.bootstrap_dialog.verified_connection.url,
					this.bootstrap_dialog.verified_connection
				);
				config.usage.set("default_model", new OLLMchat.Settings.ModelUsage() {
					connection = this.bootstrap_dialog.verified_connection.url,
					model = "",
					options = new OLLMchat.Call.Options()
				});
				config.usage.set("title_model", new OLLMchat.Settings.ModelUsage() {
					connection = this.bootstrap_dialog.verified_connection.url,
					model = "",
					options = new OLLMchat.Call.Options()
				});

				this.app.config = config;
				Android.ToolsRegistration.setup_config_defaults(config);
				(this.app as Android.Application).persist_config (config);
				this.initialize_after_bootstrap.begin(config);
			});

			this.bootstrap_dialog.present(this);
		}

		private async void initialize_after_bootstrap(OLLMchat.Settings.Config2 config)
		{
			var startup = new Android.Startup(this);
			startup.reinitialize.connect(() => {
				this.load_config_and_initialize.begin();
			});

			this.view_stack.visible_child_name = "startup";
			this.startup_status_label.label = "Connecting…";

			if (yield startup.run(config)) {
				this.startup_status_label.label = "Opening chat…";
				yield this.initialize_client(config);
				return;
			}

			this.chat_container.append (new Gtk.Label(
				"Could not start chat. Open Settings to verify your connection and model."
			) {
				margin_top = 24,
				margin_bottom = 24,
				margin_start = 24,
				margin_end = 24,
				wrap = true,
				vexpand = true,
			});
			this.view_stack.visible_child_name = "chat";
		}

		private async void initialize_client(OLLMchat.Settings.Config2 config)
		{
			if (this.history_manager == null) {
				return;
			}

			this.startup_status_label.label = "Loading models…";
			yield this.history_manager.connection_models.refresh();

			this.is_tablet = android_is_tablet(this);
			if (this.is_tablet) {
				android_lock_landscape(this);
			}

			this.project_manager = new OLLMfiles.ProjectManager();
			this.project_manager.buffer_provider = new OLLMcoder.BufferProvider();
			if (config.filesd_client.state == FilesdClient.State.UNREACHABLE) {
				config.filesd_client.state = FilesdClient.State.DISABLED;
				this.app.config.save();
			}
			var is_desktop_connected = false;
			var is_desktop_available = false;
			var was_disabled = config.filesd_client.state == FilesdClient.State.DISABLED;
			if (config.filesd_client.addresses != ""
				&& config.filesd_client.state != FilesdClient.State.REQUESTED) {
				is_desktop_connected = true;
				this.startup_status_label.label = "Checking desktop environment…";
				is_desktop_available = yield this.probe_addresses(config);
				this.startup_status_label.label = "Opening chat…";
			}
			this.project_manager.notification.connect((notif) => {
				if (notif.method == "event.project.list_dirty") {
					this.project_manager.is_project_dirty = true;
				}
				GLib.Idle.add(() => {
					this.notification(notif);
					return false;
				});
			});
			this.project_manager.retrying.connect(() => {
				this.toast_overlay.add_toast(new Adw.Toast("Retrying…"));
			});
			this.project_manager.lost.connect(() => {
				this.on_lost_connection();
			});

			if (is_desktop_available) {
				/* Android stores credentials in one directory per paired server.
				 * Configure the long-lived RPC TLS stream before its handshake;
				 * the earlier address probe only authenticates a temporary stream. */
				var persistent_tls = new OLLMrpc.Transport.Cert() {
					dir = GLib.Path.build_filename(
						GLib.Environment.get_user_data_dir(), "ollmchat",
						config.filesd_client.server_id),
					cert_pem = "client.pem",
					key_pem = "client-key.pem",
					cn = "ollmchat-device",
				};
				persistent_tls.ensure();
				var rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url) {
					retries = 1
				};
				rpc.configure_tls.connect((connection) => {
					connection.certificate = persistent_tls.certificate;
					connection.database = persistent_tls.trust;
				});
				this.project_manager.replace_rpc(rpc);
				var hello = new OLLMrpc.Request() {
					method = "RPC-Daemon.hello",
					args = OLLMrpc.args("iss", 1, "ollmchat", OLLMchat.VERSION)
				};
				is_desktop_available = yield rpc.connect(hello);
				if (is_desktop_available) {
					rpc.notify["connected"].connect(() => {
						if (rpc.connected || this.reconnecting) {
							return;
						}
						this.reconnecting = true;
						this.reconnect.begin();
					});
				}
			}

			this.register_default_agents();

			var edit_tool = new OLLMtools.EditMode.Tool(this.project_manager);
			new OLLMtools.EditMode.Request.with_manager(this.history_manager, edit_tool);
			this.history_manager.register_tool(edit_tool);
			edit_tool.active = this.history_manager.get_active_agent().has_editor;
			if (!this.history_manager.tools.has_key("read")) {
				this.history_manager.register_tool(
					new OLLMtools.ReadFile.Read(this.project_manager));
			}
			if (!this.history_manager.tools.has_key("bash")) {
				this.history_manager.register_tool(
					new OLLMtools.Bash.Tool(this.project_manager));
			}
			if (!this.history_manager.agent_factories.has_key("agent-pi")) {
				var agent_pi = new OLLMcoder.AgentPi.Factory(this.project_manager,
					this.is_tablet ? OLLMcoder.Form.TABLET : OLLMcoder.Form.PHONE);
				this.history_manager.agent_factories.set(agent_pi.name, agent_pi);
				agent_pi.register_config(config, this.history_manager.tools);
			}

			this.agent_dropdown.wire();

			this.new_chat_button.sensitive = true;
			this.new_chat_button.visible = true;

			this.history_browser = new OLLMchatGtk.HistoryBrowser(this.history_manager) {
				hexpand = true,
				vexpand = true,
			};
			this.view_stack.add_named (this.history_browser, "history");
			this.history_toggle_button.visible = true;

			this.setup_chat_widget(
				this.app as Gtk.Application,
				GLib.Path.build_filename(this.app.data_dir, "config"));
			this.agent_manager = new Android.AgentManager(this, !this.is_tablet);

			this.history_browser.session_selected.connect((session) => {
				this.history_toggle_button.active = false;
				this.chat_widget.switch_to_session.begin(session);
			});

			this.startup_connect_signals();

			if (!this.is_tablet) {
				this.chat_widget.view_stack.add_named(this.pane_stack, "pane");
				this.chat_container.append(this.chat_widget);
			}

			if (is_desktop_connected && is_desktop_available) {
				var empty = this.history_manager.create_new_session();
				empty.project_path = this.history_manager.session.project_path;
				empty.agent_name = "agent-pi";
				yield this.chat_widget.switch_to_session(empty);
				config.filesd_client.state = FilesdClient.State.LIVE;
				this.app.config.save();
			}
			if (is_desktop_connected && !is_desktop_available) {
				config.filesd_client.state = FilesdClient.State.DISABLED;
				this.app.config.save();
				if (!was_disabled) {
					this.unavailable_notice = true;
					this.notification(new OLLMrpc.Notification() {
						method = "client.filesd.unreachable",
						id = this.probe_code
					});
				}
			}

			this.history_manager.agent_status_change.connect(() => {
				var running = this.history_manager.session.is_running;
				android_set_partial_wake_lock(this, running);
				android_set_streaming_foreground(this, running);
				if (this.fog_source != 0) {
					GLib.Source.remove(this.fog_source);
					this.fog_source = 0;
				}
				var image = (Gtk.Image) this.agent_manager.chat_picker.child;
				if (!running) {
					image.set_from_icon_name("chat-message-symbolic");
					return;
				}
				string[] frames = {
					"/icons/ollm-fog-1-symbolic.svg",
					"/icons/ollm-fog-2-symbolic.svg",
					"/icons/ollm-fog-3-symbolic.svg"
				};
				var frame = 0;
				image.set_from_resource(frames[frame]);
				this.fog_source = GLib.Timeout.add(400, () => {
					frame++;
					frame = frame > 2 ? 0 : frame;
					image.set_from_resource(frames[frame]);
					return true;
				});
			});
			android_set_partial_wake_lock(
				this, this.history_manager.session.is_running);
			android_set_streaming_foreground(
				this, this.history_manager.session.is_running);

			if (this.is_tablet) {
				/* One column for chat, two for the pane: a 1:2 split. */
				var columns = new Gtk.Grid() {
					hexpand = true,
					vexpand = true,
					column_homogeneous = true,
				};
				this.chat_widget.hexpand = true;
				this.chat_widget.vexpand = true;
				columns.attach(this.chat_widget, 0, 0, 1, 1);
				this.pane_stack.visible = false;
				columns.attach(this.pane_stack, 1, 0, 2, 1);
				this.chat_container.append(columns);
			}
			this.view_stack.visible_child_name = "chat";

			GLib.message (
				"OllmchatWindow: initialize_client agents=%u",
				this.history_manager.agent_factories.size);

			yield this.startup_activate_session();
		}

		/**
		 * Tries each stored host:port for 2 seconds.
		 *
		 * The url becomes the address whose hello succeeded.
		 *
		 * @return true when a hello succeeds
		 */
		private async bool probe_addresses(OLLMchat.Settings.Config2 config)
		{
			if (!GLib.Uuid.string_is_valid(config.filesd_client.server_id)) {
				return false;
			}
			var tls = new OLLMrpc.Transport.Cert() {
				dir = GLib.Path.build_filename(
					GLib.Environment.get_user_data_dir(), "ollmchat",
					config.filesd_client.server_id),
				cert_pem = "client.pem",
				key_pem = "client-key.pem",
				cn = "ollmchat-device",
			};
			tls.ensure();
			this.probe_code = 0;
			var hosts = new string[] {};
			var saved_url = config.filesd_client.url.strip();
			if (saved_url.has_prefix("tcp://")) {
				hosts += saved_url.substring(6);
			}
			foreach (var raw in config.filesd_client.addresses.split("\n")) {
				var text = raw.strip();
				if (text == "") {
					continue;
				}
				var seen = false;
				for (var k = 0; k < hosts.length; k++) {
					if (hosts[k] == text) {
						seen = true;
						break;
					}
				}
				if (!seen) {
					hosts += text;
				}
			}
			for (var i = 0; i < hosts.length; i++) {
				var line = hosts[i];
				var colon = line.last_index_of(":");
				if (colon <= 0) {
					continue;
				}
				var port = 0;
				if (!int.try_parse(line.substring(colon + 1), out port)) {
					continue;
				}
				var host = line.substring(0, colon);
				/* avoid async vala ctor bug */
				var link = new OLLMrpc.Transport.TlsClient(host, (uint16) port);
				link.timeout = 2;
				link.tls_certificate = tls.certificate;
				link.tls_database = tls.trust;
				OLLMrpc.Response hello;
				try {
					hello = link.call(new OLLMrpc.Request() {
						method = "RPC-Daemon.hello",
						args = OLLMrpc.args("iss", 1, "ollmchat", OLLMchat.VERSION)
					});
				} catch (GLib.Error e) {
					GLib.warning("%s", e.message);
					continue;
				}
				if (hello.error != null) {
					this.probe_code = hello.error.code;
					GLib.warning("%s", hello.error.message);
					continue;
				}
				config.filesd_client.url = "tcp://" + host + ":" + port.to_string();
				return true;
			}
			return false;
		}

		/**
		 * Connects Android's persistent desktop RPC after pairing or a drop.
		 *
		 * Pairing verifies certificates on a temporary TLS stream. This path
		 * probes stored addresses, replaces ''ProjectManager.rpc'', connects
		 * it, and sets filesd state ''LIVE'' before Agent Pi is exposed.
		 * A miss sets {@link FilesdClient.State.DISABLED} and points project
		 * RPC at the local socket. The Enabled switch asks for another hello.
		 *
		 * @param report_give_up true after a drop or a startup miss. False
		 *   when the Enabled switch is asking for a hello, so a miss leaves
		 *   the switch off and does not open Retry or Close.
		 * @since 1.0
		 */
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

		public async void reconnect(bool report_give_up = true)
		{
			this.unavailable_notice = false;
			var config = this.app.config;
			switch (config.filesd_client.state) {
				case FilesdClient.State.REQUESTED:
				case FilesdClient.State.DISABLED:
					this.reconnecting = false;
					return;
				default:
					break;
			}
			this.reconnecting = true;
			for (var pass = 0; pass < 3; pass++) {
				if (!yield this.probe_addresses(config)) {
					continue;
				}
				/* The probe's TLS stream closes after hello. This persistent
				 * client needs the paired server's Android credential directory
				 * before it can keep project and file RPC replies flowing. */
				var persistent_tls = new OLLMrpc.Transport.Cert() {
					dir = GLib.Path.build_filename(
						GLib.Environment.get_user_data_dir(), "ollmchat",
						config.filesd_client.server_id),
					cert_pem = "client.pem",
					key_pem = "client-key.pem",
					cn = "ollmchat-device",
				};
				persistent_tls.ensure();
				var rpc = new OLLMrpc.Client.TlsSession(config.filesd_client.url) {
					retries = 1
				};
				rpc.configure_tls.connect((connection) => {
					connection.certificate = persistent_tls.certificate;
					connection.database = persistent_tls.trust;
				});
				this.project_manager.replace_rpc(rpc);
				var hello = new OLLMrpc.Request() {
					method = "RPC-Daemon.hello",
					args = OLLMrpc.args("iss", 1, "ollmchat", OLLMchat.VERSION)
				};
				if (!yield rpc.connect(hello)) {
					continue;
				}
				this.notification(new OLLMrpc.Notification() {
					method = "client.project.load_start"
				});
				try {
					yield this.project_manager.db_projects();
				} catch (GLib.Error e) {
					if (e.code == (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED) {
						this.notification(new OLLMrpc.Notification() {
							method = "client.filesd.unreachable",
							id = e.code
						});
					}
					if (e.code != (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED) {
						this.notification(new OLLMrpc.Notification() {
							method = "Alert.show",
							message = "Could not load projects: " + e.message
						});
					}
				}
				this.notification(new OLLMrpc.Notification() {
					method = "client.project.load_end"
				});
				config.filesd_client.state = FilesdClient.State.LIVE;
				this.app.config.save();
				rpc.notify["connected"].connect(() => {
					if (rpc.connected || this.reconnecting) {
						return;
					}
					this.reconnecting = true;
					this.reconnect.begin();
				});
				this.reconnecting = false;
				return;
			}
			this.reconnecting = false;
			if (config.filesd_client.state == FilesdClient.State.REQUESTED
				|| config.filesd_client.state == FilesdClient.State.DISABLED) {
				return;
			}
			config.filesd_client.state = FilesdClient.State.DISABLED;
			this.app.config.save();
			this.project_manager.replace_rpc(new OLLMrpc.Client.SocketSession(
				GLib.Path.build_filename(
					GLib.Environment.get_user_data_dir(), "ollmchat"),
				"ollmfilesd.pid", "ollmfilesd.sock"));
			if (!report_give_up) {
				return;
			}
			if (this.unavailable_notice) {
				return;
			}
			this.unavailable_notice = true;
			this.notification(new OLLMrpc.Notification() {
				method = "client.filesd.unreachable",
				id = this.probe_code
			});
		}
	}

	[CCode (cname = "ollmapp_configure_android_gio_tls_modules", cheader_filename = "android-gio-tls.h")]
	private extern bool configure_android_gio_tls_modules();

	[CCode (cname = "ollmapp_android_set_partial_wake_lock", cheader_filename = "android-partial-wake-lock.h")]
	private extern void android_set_partial_wake_lock(Gtk.Window window, bool enable);

	[CCode (cname = "ollmapp_android_set_streaming_foreground", cheader_filename = "android-partial-wake-lock.h")]
	private extern void android_set_streaming_foreground(Gtk.Window window, bool enable);

	[CCode (cname = "ollmapp_android_is_tablet", cheader_filename = "android-partial-wake-lock.h")]
	private extern bool android_is_tablet(Gtk.Window window);

	[CCode (cname = "ollmapp_android_lock_landscape", cheader_filename = "android-partial-wake-lock.h")]
	private extern void android_lock_landscape(Gtk.Window window);

	int main(string[] args)
	{
		Android.TouchDebug.parse_args (args);
		if (OLLMchat.debug_on) {
			GLib.Log.set_default_handler ((dom, lvl, msg) => {
				GLib.stderr.printf (
					"%s: %s\n", dom ?? "", msg);
			});
		}

		configure_android_gio_tls_modules();
		OLLMwebkit.WebDriver.instance = new OLLMwebkit.WebDriver();
		try {
			OLLMwebkit.WebDriver.instance.prepare();
		} catch (GLib.Error e) {
			GLib.warning("%s", e.message);
		}
		var app = new Android.Application();
		return app.run(args);
	}
}

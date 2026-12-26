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

namespace OLLMapp.SettingsDialog
{
	/**
	 * Widget group for the single outbound file-server connection row.
	 */
	public class FileConnectionRow : Object
	{
		public signal void remove_requested();

		public Adw.ExpanderRow expander { get; private set; }
		public Gtk.Button check_button { get; private set; }
		/** Enabled switch; live {@link reconnect} when turning the connection on. */
		public Gtk.Switch enabled_switch { get; private set; }
		/** Status suffix on the Status action row. */
		public Gtk.Label status_label { get; private set; }
		/** Config row this expander edits. */
		public OLLMchat.Settings.FilesdClient client { get; private set; }
		/**
		 * Host window: config, {@link OLLMfiles.ProjectManager}, notifications.
		 */
		public OllmchatWindow win { get; private set; }

		/**
		 * File-connection expander for one
		 * {@link OLLMchat.Settings.FilesdClient}.
		 *
		 * @param client Config row (url, state)
		 * @param win Host window for config, ProjectManager, and notifications
		 */
		public FileConnectionRow(OLLMchat.Settings.FilesdClient client, OllmchatWindow win)
		{
			this.client = client;
			this.win = win;
			var subtitle = client.state.label();
			this.expander = new Adw.ExpanderRow() {
				title = "Remote Desktop: " + client.url,
				subtitle = subtitle,
				can_focus = false,
				focus_on_click = false
			};

			var url_row = new Adw.ActionRow() {
				title = "URL"
			};
			url_row.add_suffix(new Gtk.Label(client.url) {
				xalign = 1,
				selectable = true,
				ellipsize = Pango.EllipsizeMode.MIDDLE
			});
			this.expander.add_row(url_row);

			var status_row = new Adw.ActionRow() {
				title = "Status"
			};
			this.status_label = new Gtk.Label(subtitle) {
				xalign = 1
			};
			status_row.add_suffix(this.status_label);
			this.expander.add_row(status_row);

			this.enabled_switch = new Gtk.Switch() {
				active = client.state != FilesdClient.State.DISABLED,
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			var enabled_row = new Adw.ActionRow() {
				title = "Enabled"
			};
			enabled_row.add_suffix(this.enabled_switch);
			this.enabled_switch.notify["active"].connect(() => {
				if (this.enabled_switch.active
					== (this.client.state != FilesdClient.State.DISABLED)) {
					return;
				}
				var manager = this.win.project_manager;
				if (manager.active_file != null && manager.active_file.buffer.is_modified) {
					this.expander.subtitle = "Save or discard changes to "
						+ GLib.Path.get_basename(manager.active_file.path) + " first";
					this.enabled_switch.active = !this.enabled_switch.active;
					return;
				}
				if (this.enabled_switch.active) {
					if (this.client.state == FilesdClient.State.REQUESTED) {
						return;
					}
					this.client.state = FilesdClient.State.ENABLED;
				} else if (this.client.state != FilesdClient.State.REQUESTED) {
					this.client.state = FilesdClient.State.DISABLED;
				}
				this.win.app.config.save();
#if ANDROID
				if (this.client.state == FilesdClient.State.DISABLED) {
					/* Android has no local file daemon after remote disable.
					 * Clear remote project state and return to Just Ask. */
					manager.replace_rpc(new OLLMrpc.Client.SocketSession(
						GLib.Path.build_filename(
							GLib.Environment.get_user_data_dir(), "ollmchat"),
						"ollmfilesd.pid", "ollmfilesd.sock"));
					var empty = this.win.history_manager.create_new_session();
					empty.project_path = this.win.history_manager.session.project_path;
					empty.agent_name = "just-ask";
					this.win.chat_widget.switch_to_session.begin(empty);
					return;
				}
				this.win.reconnect.begin(false);
#else
				if (this.client.state != FilesdClient.State.ENABLED) {
					return;
				}
				this.reconnect.begin(true);
#endif
			});
			this.client.notify["state"].connect(() => {
				var label = this.client.state.label();
				this.expander.subtitle = label;
				this.status_label.label = label;
				this.enabled_switch.active =
					this.client.state != FilesdClient.State.DISABLED;
			});
			this.expander.add_row(enabled_row);

			this.check_button = new Gtk.Button.with_label("Check") {
				tooltip_text = "Ask the file server whether the desktop has approved this device"
			};
			this.check_button.clicked.connect(() => {
				this.check.begin();
			});
			var check_row = new Adw.ActionRow() {
				title = "Registration"
			};
			check_row.add_suffix(this.check_button);
			this.client.bind_property("state", check_row, "visible",
				GLib.BindingFlags.SYNC_CREATE,
				(binding, from_value, ref to_value) => {
					var state = (FilesdClient.State) from_value.get_enum();
					to_value.set_boolean(state == FilesdClient.State.REQUESTED);
					return true;
				});
			this.expander.add_row(check_row);

			var remove_button = new Gtk.Button.with_label("Remove") {
				css_classes = {"destructive-action"}
			};
			remove_button.clicked.connect(() => {
				this.remove_requested();
			});
			var button_row = new Adw.ActionRow();
			button_row.add_suffix(remove_button);
			this.expander.add_row(button_row);
		}

		/**
		 * Ask the remote file server whether this device is approved.
		 *
		 * Sends ''RPC-Daemon.hello'' with the device client certificate.
		 * On success, switch off is {@link FilesdClient.State.DISABLED}.
		 * Switch on is {@link FilesdClient.State.ENABLED}, then
		 * {@link reconnect} which sets {@link FilesdClient.State.LIVE}.
		 */
		public async void check()
		{
			OLLMrpc.Client.Session rpc;
#if ANDROID
			rpc = new OLLMrpc.Client.TlsSession(this.client.url);
#else
			if (this.client.url.has_prefix("http://") || this.client.url.has_prefix("https://")) {
				rpc = new OLLMrpc.Client.HttpJson(this.client.url);
			} else {
				rpc = new OLLMrpc.Client.SocketSession("", "", this.client.url);
			}
#endif
			this.check_button.sensitive = false;
			if (!yield rpc.connect(new OLLMrpc.Request() {
				method = "RPC-Daemon.hello",
				args = OLLMrpc.args("iss", 1, "ollmchat", OLLMchat.VERSION)
			})) {
				GLib.debug("file connection check: %s", rpc.connect_error.message);
				this.check_button.sensitive = true;
				this.expander.subtitle = "Requested: " + rpc.connect_error.message;
				return;
			}
			this.expander.subtitle = "Active";
			this.status_label.label = "Active";
			GLib.debug("check ok state=%s", this.client.state.to_string());
			if (!this.enabled_switch.active) {
				this.client.state = FilesdClient.State.DISABLED;
				this.win.app.config.save();
				this.check_button.sensitive = true;
				return;
			}
			this.client.state = FilesdClient.State.ENABLED;
			this.win.app.config.save();
			yield this.reconnect(true);
			this.check_button.sensitive = true;
		}

		/**
		 * Point the window's {@link OLLMfiles.ProjectManager} at the remote
		 * file server or back at the local Unix daemon, live.1
		 *
		 * Swaps RPC and runs ''RPC-Daemon.hello'' only; project reload is
		 * left to startup, the Projects tab, or session activation.
		 *
		 * A remote connect failure on Android sets the row to disabled.
		 * Desktop sets unreachable and falls back to the local daemon once.
		 *
		 * @param remote true for HTTPS to this row's URL, false for
		 *   the local Unix socket
		 */
		public async void reconnect(bool remote)
		{
#if ANDROID
			if (!remote) {
				return;
			}
#endif
			var data_dir = GLib.Path.build_filename(
				GLib.Environment.get_user_data_dir(), "ollmchat");
			OLLMrpc.Client.Session rpc = new OLLMrpc.Client.SocketSession(
				data_dir, "ollmfilesd.pid", "ollmfilesd.sock");
			if (remote) {
#if ANDROID
				rpc = new OLLMrpc.Client.TlsSession(this.client.url);
#else
				if (this.client.url.has_prefix("http://") || this.client.url.has_prefix("https://")) {
					rpc = new OLLMrpc.Client.HttpJson(this.client.url);
				} else {
					rpc = new OLLMrpc.Client.SocketSession("", "", this.client.url);
				}
#endif
			}
			this.win.notification(new OLLMrpc.Notification() {
				method = "client.project.load_start"
			});
			this.win.project_manager.replace_rpc(rpc);
			var hello = new OLLMrpc.Request() {
				method = "RPC-Daemon.hello",
				args = OLLMrpc.args("iss", 1, "ollmchat", OLLMchat.VERSION)
			};
			var connected = false;
			if (remote) {
				connected = yield rpc.connect(hello);
			} else {
				connected = yield rpc.connect(hello, new OLLMrpc.ClientBoot());
			}
			if (!connected) {
				this.win.notification(new OLLMrpc.Notification() {
					method = "client.project.load_end"
				});
				this.win.notification(new OLLMrpc.Notification() {
					method = "Alert.show",
					message = (remote ? "File server: " : "Filesystem daemon: ")
						+ rpc.connect_error.message
				});
				if (!remote) {
					return;
				}
#if ANDROID
				this.client.state = FilesdClient.State.DISABLED;
				this.win.app.config.save();
				return;
#endif
				this.client.state = FilesdClient.State.UNREACHABLE;
				this.win.app.config.save();
				this.expander.subtitle = "Unreachable: " + rpc.connect_error.message;
				yield this.reconnect(false);
				return;
			}
			this.win.notification(new OLLMrpc.Notification() {
				method = "client.project.load_end"
			});
			if (remote) {
				this.client.state = FilesdClient.State.LIVE;
				GLib.debug("reconnect live url=%s", this.client.url);
				this.win.app.config.save();
				return;
			}
			this.client.state = FilesdClient.State.SOCKET;
			if (this.client.url != "") {
				return;
			}
			this.win.app.config.save();
		}
	}
}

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

namespace OLLMapp.SettingsDialog
{
	/**
	 * Dialog for adding connections.
	 * 
	 * Can be used for both initial bootstrap setup and adding new connections.
	 * Uses AdwPreferencesDialog with a single header for setup.
	 * 
	 * @since 1.0
	 */
	public class ConnectionAdd : Adw.PreferencesDialog
	{
		private Gtk.Entry host_entry;
		private Gtk.Entry api_key_entry;
		private Gtk.Button next_button;
		private Adw.ActionRow host_row;
		private Adw.ActionRow api_key_row;
		private Gtk.Spinner spinner;
		private Gtk.Box button_box;
		private Adw.PreferencesGroup group;

		/**
		 * The verified connection object (set after successful verification).
		 * 
		 * This will be null if verification failed or dialog was cancelled.
		 */
		public OLLMchat.Settings.Connection? verified_connection { get; private set; }

		/**
		 * Emitted when an error occurs during connection test.
		 * 
		 * @param error_message The error message to display
		 */
		public signal void error_occurred(string error_message);
		
		/**
		 * Emitted when the dialog is closed.
		 * 
		 * This signal is emitted when the dialog is closed, allowing the caller
		 * to check verified_connection and handle cleanup.
		 */
		public signal void dialog_closed();

		/**
		 * Creates a new ConnectionAdd dialog.
		 */
		public ConnectionAdd()
		{
			this.set_content_height(480);
			this.set_content_width(800);

			// Create preferences page
			var page = new Adw.PreferencesPage();
			
			// Create preferences group
			this.group = new Adw.PreferencesGroup();

			// Host entry row
			this.host_entry = new Gtk.Entry() {
				placeholder_text = "http://127.0.0.1:11434/api",
				text = "http://127.0.0.1:11434/api",
				width_request = 250,
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			var host_suffix = new Gtk.Box(Gtk.Orientation.VERTICAL, 4) {
				halign = Gtk.Align.END
			};
			host_suffix.append(this.host_entry);
			host_suffix.append(new Gtk.Label(
				"Host, IP:port, or URL of the Ollama or OpenAI API server"
			) {
				wrap = true,
				wrap_mode = Pango.WrapMode.WORD,
				xalign = 1.0f,
				justify = Gtk.Justification.RIGHT,
				css_classes = {"dim-label"},
				max_width_chars = 45
			});
			this.host_row = new Adw.ActionRow() {
				title = "Host"
			};
			this.host_row.add_suffix(host_suffix);
			this.group.add(this.host_row);

			// API Key entry row
			this.api_key_entry = new Gtk.Entry() {
				placeholder_text = "(optional)",
				width_request = 250,
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			var api_key_suffix = new Gtk.Box(Gtk.Orientation.VERTICAL, 4) {
				halign = Gtk.Align.END
			};
			api_key_suffix.append(this.api_key_entry);
			api_key_suffix.append(new Gtk.Label(
				"(optional) only need for online services or "
				+ "if you serve via nginx proxy"
			) {
				wrap = true,
				wrap_mode = Pango.WrapMode.WORD,
				xalign = 1.0f,
				justify = Gtk.Justification.RIGHT,
				css_classes = {"dim-label"},
				max_width_chars = 45
			});
			this.api_key_row = new Adw.ActionRow() {
				title = "API Key"
			};
			this.api_key_row.add_suffix(api_key_suffix);
			this.group.add(this.api_key_row);

			// Add group to page
			page.add(this.group);

			// Create Add Connection button with spinner
			this.button_box = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6);
			this.spinner = new Gtk.Spinner() {
				spinning = false,
				visible = false
			};
			var button_label = new Gtk.Label("Add Connection");
			this.button_box.append(this.spinner);
			this.button_box.append(button_label);
			
			this.next_button = new Gtk.Button() {
				child = this.button_box,
				css_classes = {"suggested-action"}
			};

			// Add Add Connection button to page footer
			var footer = new Adw.PreferencesGroup();
			footer.add(this.next_button);
			page.add(footer);

			// Add page to dialog
			this.add(page);

			// Update button state when entries change
			this.host_entry.changed.connect(() => {
				this.update_button_state();
			});
			
			// Connect Add Connection button click handler
			this.next_button.clicked.connect(() => {
				this.test_and_save.begin();
			});
			
			// Connect closed signal to emit dialog_closed signal
			this.closed.connect(() => {
				this.dialog_closed();
			});
		}

		/**
		 * Configures the dialog for bootstrap mode (initial setup).
		 */
		public void show_bootstrap()
		{
			this.verified_connection = null;
			this.title = "Set up initial connect";
			this.group.title = "Set up initial connect";
			this.group.description = "First step is to connect to a ollama or openai server (this is really designed for locally hosted LLMs, however you should be able to use online LLMs if you have an account)";
			this.next_button.sensitive = this.host_entry.text.strip() != "";
		}

		/**
		 * Configures the dialog for adding a new connection.
		 */
		public void show_add()
		{
			this.verified_connection = null;
			this.title = "Add LLM connection";
			this.group.title = "Add LLM connection";
			this.group.description = "Add a new server connection. Enter the URL and optional API key for your Ollama or OpenAI server.";
			this.host_entry.text = "";
			this.api_key_entry.text = "";
			this.next_button.sensitive = false;
		}

		private void update_button_state()
		{
			var host = this.host_entry.text.strip();
			this.next_button.sensitive = host != "";
		}

		private async void test_and_save()
		{
			var host = this.host_entry.text.strip();
			var api_key = this.api_key_entry.text.strip();

			if (host == "") {
				this.add_toast(new Adw.Toast("Host is required") {
					timeout = 5,
					use_markup = false
				});
				this.error_occurred("Host is required");
				return;
			}

			if (!host.has_prefix("http://") && !host.has_prefix("https://")) {
				host = "https://" + host;
			}
			if (host.has_suffix("/")) {
				host = host.substring(0, host.length - 1);
			}
			if (host.has_suffix("/v1")) {
				host = host.substring(0, host.length - 3);
			}
			this.host_entry.text = host;

			this.next_button.sensitive = false;
			this.spinner.spinning = true;
			this.spinner.visible = true;

			var connection = new OLLMchat.Settings.Connection() {
				name = host,
				url = host,
				api_key = api_key
			};

#if ANDROID
			var connection_tls = new Android.ConnectionConfigTls(connection);
			connection_tls.apply();
#endif

			var original_timeout = connection.timeout;
			connection.timeout = 5;
			var connect_error = "";
			try {
				var models_call = new OLLMchat.Call.Models(connection);
				var models = yield models_call.exec_models();
				GLib.debug("Connection verified, found %d models", models.size);
			} catch (Error e) {
				connect_error = e.message;
			}

			if (connect_error != "") {
				if (!(yield connection.try_api())) {
					connection.timeout = original_timeout;
					this.next_button.sensitive = true;
					this.spinner.spinning = false;
					this.spinner.visible = false;
					this.add_toast(new Adw.Toast("Failed to connect: " + connect_error) {
						timeout = 5,
						use_markup = false
					});
					this.error_occurred("Failed to connect: " + connect_error);
					return;
				}
				connection.name = connection.url;
			}

			yield connection.detect_ollama();

			if (connection.ollama_native != 1) {
				var prev_url = connection.url;
				if (yield connection.try_api()) {
					yield connection.detect_ollama();
					if (connection.ollama_native == 1) {
						connection.name = connection.url;
					}
				}
				if (connection.ollama_native != 1) {
					connection.url = prev_url;
					connection.ollama_native = 0;
				}
			}

			connection.timeout = original_timeout;

			this.verified_connection = connection;
			this.force_close();
		}
	}
}


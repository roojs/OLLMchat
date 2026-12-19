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
	 * Widget group for a single connection row in the connections page.
	 * 
	 * Responsible for creating and managing all widgets for a connection row.
	 * 
	 * @since 1.0
	 */
	public class ConnectionRow : Object
	{
		/**
		 * Emitted when the remove button is clicked.
		 */
		public signal void remove_requested();

		/**
		 * Emitted when the verify button is clicked.
		 */
		public signal void verify_requested();

		/**
		 * The connection URL (used to identify this row)
		 */
		public string url { get; construct set; }

		/**
		 * The expander row containing all connection fields
		 */
		public Adw.ExpanderRow expander { get; private set; }

		/**
		 * Name entry field
		 */
		public Gtk.Entry nameEntry { get; set; }

		/**
		 * URL entry field
		 */
		public Gtk.Entry urlEntry { get; set; }

		/**
		 * API key entry field
		 */
		public Gtk.PasswordEntry apiKeyEntry { get; set; }

		/**
		 * Default switch
		 */
		public Gtk.Switch defaultSwitch { get; set; }

		/**
		 * Remove button
		 */
		public Gtk.Button removeButton { get; set; }

		/**
		 * Verify button
		 */
		public Gtk.Button verifyButton { get; set; }

		/**
		 * Creates a new ConnectionRow with all widgets.
		 * 
		 * @param connection Connection object to initialize widgets from
		 * @param url Connection URL
		 * @param canRemove Whether Remove button should be visible
		 */
		public ConnectionRow(
			OLLMchat.Settings.Connection connection,
			string url,
			bool canRemove
		)
		{
			Object(url: url);

			this.expander = new Adw.ExpanderRow() {
				title = "LLM: " + connection.name
			};

			// Helper to show verify button when values change
			void on_field_changed()
			{
				if (this.verifyButton != null) {
					this.verifyButton.visible = true;
				}
			}
			
			// Check if connection is verified (no unverified classes on any field)
			bool is_verified()
			{
				return !this.urlEntry.has_css_class("oc-settings-unverified") &&
				       !this.apiKeyEntry.has_css_class("oc-settings-unverified");
			}

			// Create form fields
			this.nameEntry = new Gtk.Entry() {
				text = connection.name,
				width_chars = 30,
				valign = Gtk.Align.CENTER
			};
			this.nameEntry.changed.connect(() => {
				this.expander.title = "LLM: " + this.nameEntry.text.strip();
			});

			this.urlEntry = new Gtk.Entry() {
				text = connection.url,
				width_chars = 30,
				valign = Gtk.Align.CENTER
			};
			this.urlEntry.changed.connect(() => {
				this.urlEntry.add_css_class("oc-settings-unverified");
				on_field_changed();
			});

			this.apiKeyEntry = new Gtk.PasswordEntry() {
				text = connection.api_key,
				width_chars = 30,
				valign = Gtk.Align.CENTER
			};
			this.apiKeyEntry.changed.connect(() => {
				this.apiKeyEntry.add_css_class("oc-settings-unverified");
				on_field_changed();
			});

			this.defaultSwitch = new Gtk.Switch() {
				active = connection.is_default,
				vexpand = false,
				valign = Gtk.Align.CENTER
			};

			// Add form fields to expander row
			var nameRow = new Adw.ActionRow() {
				title = "Name"
			};
			nameRow.add_suffix(this.nameEntry);
			nameRow.set_activatable_widget(this.nameEntry);
			this.expander.add_row(nameRow);

			var urlRow = new Adw.ActionRow() {
				title = "URL"
			};
			urlRow.add_suffix(this.urlEntry);
			urlRow.set_activatable_widget(this.urlEntry);
			this.expander.add_row(urlRow);

			var apiKeyRow = new Adw.ActionRow() {
				title = "API Key"
			};
			apiKeyRow.add_suffix(this.apiKeyEntry);
			apiKeyRow.set_activatable_widget(this.apiKeyEntry);
			this.expander.add_row(apiKeyRow);

			var defaultRow = new Adw.ActionRow() {
				title = "Default"
			};
			defaultRow.add_suffix(this.defaultSwitch);
			this.expander.add_row(defaultRow);

			// Create action buttons at bottom
			var buttonBox = new Gtk.Box(Gtk.Orientation.HORIZONTAL, 6) {
				margin_start = 12,
				margin_end = 12,
				margin_top = 6,
				margin_bottom = 6,
				vexpand = false,
				valign = Gtk.Align.CENTER
			};

			// Remove button (red, left)
			this.removeButton = new Gtk.Button.with_label("Remove") {
				css_classes = {"destructive-action"},
				visible = canRemove,
				vexpand = false,
				valign = Gtk.Align.CENTER
			};
			this.removeButton.clicked.connect(() => {
				this.remove_requested();
			});
			buttonBox.append(this.removeButton);

			// Verify button (green/blue, right)
			// Hide if connection is already verified (no unverified classes)
			this.verifyButton = new Gtk.Button.with_label("Verify") {
				css_classes = {"suggested-action"},
				vexpand = false,
				valign = Gtk.Align.CENTER,
				visible = false  // Initially hidden, shown when fields change
			};
			this.verifyButton.clicked.connect(() => {
				this.verify_requested();
			});
			buttonBox.append(this.verifyButton);

			// Add button box as last row
			var buttonRow = new Adw.ActionRow();
			buttonRow.add_suffix(buttonBox);
			this.expander.add_row(buttonRow);
		}

		/**
		 * Removes the unverified CSS class from all fields.
		 */
		public void clearUnverified()
		{
			this.urlEntry.remove_css_class("oc-settings-unverified");
			this.apiKeyEntry.remove_css_class("oc-settings-unverified");
			// Hide verify button after successful verification
			this.verifyButton.visible = false;
		}

		/**
		 * Applies current UI values to the connection object.
		 * 
		 * @param connection Connection object to update
		 */
		public void apply_config(OLLMchat.Settings.Connection connection)
		{
			connection.name = this.nameEntry.text.strip();
			var url = this.urlEntry.text.strip();
			if (!url.has_prefix("http://") && !url.has_prefix("https://")) {
				url = "https://" + url;
			}
			if (url.has_suffix("/")) {
				url = url.substring(0, url.length - 1);
			}
			if (url.has_suffix("/v1")) {
				url = url.substring(0, url.length - 3);
			}
			this.urlEntry.text = url;
			var prefix = url;
			if (connection.url == prefix + "/api" || connection.url == prefix + "/api/") {
				url = connection.url;
			}
			connection.url = url;
			connection.api_key = this.apiKeyEntry.text.strip();
			connection.is_default = this.defaultSwitch.active;
		}

	}
}


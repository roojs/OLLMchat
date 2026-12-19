/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * Android-only helpers to attach bundled TLS trust to OLLMchat connections.
 *
 * SPDX-License-Identifier: LGPL-3.0-or-later
 */

namespace OLLMapp.Android
{
	/**
	 * Applies bundled CA trust to libollmchat connection objects on Android.
	 *
	 * Construct with one {@link OLLMchat.Settings.Connection}, or with
	 * {@link ConnectionConfigTls.for_config} for every connection in a loaded
	 * {@link OLLMchat.Settings.Config2}. {@link ConnectionConfigTls.apply} then
	 * attaches the bundled store through {@link ConnectionTls}.
	 *
	 * == Example ==
	 *
	 * {{{
	 * var tls = new ConnectionConfigTls(connection);
	 * tls.apply();
	 *
	 * var config_tls = new ConnectionConfigTls.for_config(config);
	 * config_tls.apply();
	 * }}}
	 *
	 * @since 1.0
	 */
	public class ConnectionConfigTls : Object
	{
		private Gee.ArrayList<OLLMchat.Settings.Connection> connections { get; set; default = new Gee.ArrayList<OLLMchat.Settings.Connection>(); }

		/**
		 * @param connection connection whose Soup session should trust the bundled CA
		 */
		public ConnectionConfigTls(OLLMchat.Settings.Connection connection)
		{
			this.connections.add(connection);
		}

		/**
		 * Collect every connection currently stored on ''config''.
		 *
		 * @param config loaded application configuration
		 */
		public ConnectionConfigTls.for_config(OLLMchat.Settings.Config2 config)
		{
			foreach (var connection in config.connections.items) {
				this.connections.add(connection);
			}
		}

		/**
		 * Attach bundled CA trust to each collected connection session.
		 */
		public void apply()
		{
			foreach (var connection in this.connections) {
				var tls = new ConnectionTls(connection.soup);
				tls.apply();
			}
		}
	}
}

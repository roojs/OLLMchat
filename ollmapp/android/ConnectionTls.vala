/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * Android-only Soup TLS trust store wiring (bundled CA PEM via GTlsFileDatabase).
 *
 * SPDX-License-Identifier: LGPL-3.0-or-later
 */

[CCode (cheader_filename = "android-gio-tls.h")]
extern void ollmapp_apply_bundled_tls_database_to_session(GLib.Object session);

namespace OLLMapp.Android
{
	/**
	 * Applies the bundled CA trust store to a libsoup session on Android.
	 *
	 * {@link ConnectionConfigTls} uses this after a connection has a session.
	 * Tool registration and model search attach the same store to their own
	 * sessions.
	 *
	 * == Example ==
	 *
	 * {{{
	 * var tls = new ConnectionTls(connection.soup);
	 * tls.apply();
	 * }}}
	 *
	 * @since 1.0
	 */
	public class ConnectionTls : Object
	{
		private Soup.Session session;

		/**
		 * @param session Soup session that should trust the bundled CA
		 */
		public ConnectionTls(Soup.Session session)
		{
			this.session = session;
		}

		/**
		 * Attach the bundled CA database to this session.
		 */
		public void apply()
		{
			ollmapp_apply_bundled_tls_database_to_session(this.session);
		}
	}
}

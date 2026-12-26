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

/**
 * Outbound RPC sessions — one transport per type.
 *
 * Directory ''Client/'' replaces the former monolithic ''Client.vala''
 * at the {@link OLLMrpc} namespace root.
 *
 * Each concrete session extends {@link Session} and owns one wire path:
 * {@link SocketSessionBase} (shared dial, fd watch, queue); Meson picks
 * ''SocketSession.vala'' (Windows/Linux) or ''SocketSession.android.vala'' so the
 * public type is always {@link SocketSession}. {@link TlsSession} extends
 * {@link SocketSession} (reply-stream TLS reader on Android),
 * {@link Transport.ReplyInputStream} read discipline),
 * {@link HttpBin} (HTTPS bin gate via {@link Transport.HttpClient}),
 * {@link HttpJson} (libsoup GET + JSON→bin for Hub-style APIs).
 *
 * == Example ==
 *
 * {{{
 * var rpc = new OLLMrpc.Client.TlsSession("tcp://host:817");
 * rpc.configure_tls.connect((link) => { ... });
 * if (!yield rpc.connect(hello)) {
 *     GLib.error("%s", rpc.connect_error.message);
 * }
 * var resp = yield rpc.call(request);
 * }}}
 */
namespace OLLMrpc.Client
{
	/** Namespace documentation marker (valadoc). */
	internal class NamespaceDoc {}
}
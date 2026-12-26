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

namespace OLLMrpc.Client
{
	/**
	 * HTTPS bin POST to a remote {@link Transport.HttpServer} gate.
	 */
	public class HttpBin : Session
	{
		/** Base URL (e.g. [[https://host:8443]]). */
		public string base_url { get; construct; }

		/**
		 * Bin transport. Set {@link Transport.HttpClient.tls_certificate}
		 * and {@link Transport.HttpClient.tls_database} before
		 * {@link connect}.
		 */
		public Transport.HttpClient http { get; construct; }

		public HttpBin(string base_url, Transport.HttpClient http)
		{
			Object(base_url: base_url, http: http);
		}

		public override async bool connect(
			Request hello_request,
			ClientBoot? boot = null
		)
		{
			if (this.connected) {
				this.connect_error = null;
				return true;
			}
			Response hello;
			try {
				hello = yield this.http.call(hello_request);
			} catch (GLib.Error e) {
				this.connect_error = new Error.from_glib(e);
				GLib.critical("connect %s: %s", this.base_url, this.connect_error.message);
				return false;
			}
			var daemon = new OLLMrpc.Daemon();
			if (hello.retval.holds(typeof(OLLMrpc.Daemon))) {
				daemon = (OLLMrpc.Daemon) hello.retval.get_object();
			}
			this.hello = daemon;
			this.connected = true;
			this.connect_error = null;
			return true;
		}

		public override async Response call(Request request) throws GLib.Error
		{
			request.id = this.next_id++;
			if (!this.connected) {
				this.failed(request, new OLLMrpc.Error.NOT_CONNECTED(""));
				throw new RpcErrorCode.NOT_CONNECTED("");
			}
			var response = yield this.http.call(request);
			if (response.error == null) {
				return response;
			}
			GLib.warning("%s id=%d: %s",
				request.method, request.id, response.error.message);
			this.failed(request, response.error);
			var quark = GLib.Quark.from_string(response.error.domain);
			var code = response.error.gerror_code;
			if (response.error.domain == "") {
				quark = new RpcErrorCode.INTERNAL_ERROR("").domain;
				code = response.error.code;
			}
			throw new GLib.Error.literal(quark, code, response.error.message);
		}

		public override void disconnect()
		{
			if (this.closing) {
				return;
			}
			this.closing = true;
			this.connected = false;
			this.abort_pending_on_disconnect(this.base_url);
			this.closing = false;
		}
	}
}
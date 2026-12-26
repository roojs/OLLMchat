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
	 * HTTPS GET + JSON→bin for REST catalog APIs (e.g. Hugging Face Hub).
	 */
	public class HttpJson : Session
	{
		/** API origin (e.g. [[https://huggingface.co]]). */
		public string base_url { get; construct; }

		private Soup.Session? http_session;
		private Bin.Json http_json {
			get; set; default = new Bin.Json(
				Bin.Mode.AUTO | Bin.Mode.AUTO_STR | Bin.Mode.IGNORE_UNKNOWN
			);
		}

		public HttpJson(string base_url)
		{
			Object(base_url: base_url);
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
			this.http_session = new Soup.Session();
			this.connected = true;
			this.connect_error = null;
			return true;
		}

		public override void disconnect()
		{
			if (this.closing) {
				return;
			}
			this.closing = true;
			this.connected = false;
			this.http_session = null;
			this.abort_pending_on_disconnect(this.base_url);
			this.closing = false;
		}

		protected override async void send_head()
		{
			if (this.sending) {
				return;
			}
			if (this.pending.size == 0) {
				return;
			}
			var head = this.pending.get(0);
			if (head.sent) {
				return;
			}
			if (!this.connected) {
				return;
			}
			this.sending = true;
			try {
				var query_obj = head.request.args.get(0).get_object();
				GLib.debug(
					"id=%d send path=%s param=%s result_type=%s",
					head.request.id,
					head.request.method,
					query_obj.get_type().name(),
					head.request.result_type.name()
				);
				var qs = "";
				foreach (var pspec in query_obj.get_class().list_properties()) {
					var val = Value(pspec.value_type);
					query_obj.get_property(pspec.name, ref val);
					switch (val.type()) {
						case GLib.Type.STRING:
							var s = val.get_string();
							if (s == "") {
								continue;
							}
							qs += (qs == "" ? "?" : "&")
								+ GLib.Uri.escape_string(pspec.name, null)
								+ "=" + GLib.Uri.escape_string(s, null);
							break;
						case GLib.Type.INT:
							qs += (qs == "" ? "?" : "&")
								+ GLib.Uri.escape_string(pspec.name, null)
								+ "=" + val.get_int().to_string();
							break;
						case GLib.Type.BOOLEAN:
							if (!val.get_boolean()) {
								continue;
							}
							qs += (qs == "" ? "?" : "&")
								+ GLib.Uri.escape_string(pspec.name, null)
								+ "=true";
							break;
					}
				}
				var url = this.base_url + head.request.method + qs;
				GLib.debug("id=%d send url=%s", head.request.id, url);
				var message = new Soup.Message("GET", url);
				var bytes = yield this.http_session.send_and_read_async(
					message, GLib.Priority.DEFAULT, null);
				var body = (string) bytes.get_data();
				GLib.debug(
					"id=%d recv status=%u bytes=%zu",
					head.request.id,
					message.status_code,
					bytes.get_size()
				);
				GLib.debug("id=%d recv body=%s", head.request.id, body);
				if (message.status_code < 200 || message.status_code >= 300) {
					throw new GLib.IOError.FAILED("HTTP %u for %s: %s",
						message.status_code, url, body.strip());
				}
				if (head.request.result_type == GLib.Type.INVALID) {
					throw new Bin.StreamError.PROTOCOL("HTTP call missing result_type");
				}
				var parser = new Json.Parser();
				parser.load_from_data((string) bytes.get_data());
				var root = parser.get_root();
				if (root.get_node_type() == Json.NodeType.ARRAY) {
					var wrap = new Json.Object();
					wrap.set_array_member("items", root.get_array());
					root = new Json.Node(Json.NodeType.OBJECT);
					root.set_object(wrap);
				}
				if (root.get_node_type() != Json.NodeType.OBJECT) {
					throw new Bin.StreamError.PROTOCOL("HTTP JSON root must be object or array");
				}
				var mem = new GLib.MemoryOutputStream.resizable();
				var encode_ctx = new Bin.Stream(null, new GLib.DataOutputStream(mem));
				this.http_json.json_to_bin(root.get_object(), encode_ctx, head.request.result_type);
				encode_ctx.out_stream.close();
				var read_ctx = new Bin.Stream(new GLib.DataInputStream(
					new GLib.MemoryInputStream.from_bytes(mem.steal_as_bytes())), null);
				read_ctx.mode = this.http_json.mode;
				var obj = read_ctx.parse();
				var response = new Response() {
					id = head.request.id,
					retval = OLLMrpc.val("o", obj)
				};
				head.sent = true;
				this.complete_pending(head.request.id, response, null);
			} catch (GLib.Error e) {
				this.complete_pending(head.request.id, null, e);
			}
			this.sending = false;
			if (this.pending.size > 0 && !this.pending.get(0).sent) {
				this.send_head.begin();
			}
		}
	}
}
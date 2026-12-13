/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 3 of the License, or (at your option) any later version.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with this library; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */

namespace OLLMfilesd
{
	/** Server {@code Daemon.*} — {@code hello} and {@code shutdown}. */
	public class Daemon : OLLMrpc.Daemon, OLLMrpc.Bin.Serializable
	{
		public static new void rpc_register()
		{
			OLLMrpc.Bin.register("Daemon", typeof(Daemon));
			OLLMrpc.Request.add_class(
				"RPC-Daemon", typeof(Daemon),
				"hello", "iss",
				"resume", "isss",
				"shutdown", ""
			);
		}

		public OllmfilesdApplication app { get; construct; }

		public Daemon(OllmfilesdApplication app)
		{
			GLib.Object(app: app);
			this.server = "ollmfilesd";
			this.ready = true;
		}

		public void hello(OLLMrpc.Request request, int protocol, string client, string? version = null)
		{
			if (protocol > 0) {
				this.protocol = protocol;
			}
			var theirs = (version == null || version == "") ? "0.0.0" : version;
			GLib.debug("hello %s %d %s", client, protocol, theirs);
			this.version = OLLMchat.VERSION;
			if (this.compare(theirs, 2) < 0) {
				request.reply(new OLLMrpc.Response() {
					error = new OLLMrpc.Error.INVALID_PARAMS("The server is " + this.version +
						". This client is " + theirs + ".")
				});
				return;
			}
			var notice = "ok";
			if (this.compare(theirs, 2) > 0) {
				notice = "This client is " + theirs + ". The server is " + this.version + ".";
				GLib.warning("%s", notice);
			}
			request.reply(new OLLMrpc.Response() {
				msg = notice,
				retval = OLLMrpc.val("o", this)
			});
		}

		/**
		 * Alternative to {@link hello} when the client set
		 * {@link OLLMrpc.Transport.Connection.allow_resume}.
		 *
		 * An empty session_uuid allocates a new UUID. A UUID
		 * this server still has reuses that name table after
		 * this reply is written.
		 *
		 * @param request the inbound call
		 * @param protocol client protocol number
		 * @param client client name
		 * @param version client version
		 * @param session_uuid UUID from the previous resume,
		 *   or empty
		 */
		public void resume(OLLMrpc.Request request, int protocol, string client, string version, string session_uuid)
		{
			if (protocol > 0) {
				this.protocol = protocol;
			}
			var theirs = version == "" ? "0.0.0" : version;
			GLib.debug("resume %s %d %s", client, protocol, theirs);
			this.version = OLLMchat.VERSION;
			if (this.compare(theirs, 2) < 0) {
				request.reply(new OLLMrpc.Response() {
					error = new OLLMrpc.Error.INVALID_PARAMS("The server is " + this.version +
						". This client is " + theirs + ".")
				});
				return;
			}
			var notice = "ok";
			if (this.compare(theirs, 2) > 0) {
				notice = "This client is " + theirs + ". The server is " + this.version + ".";
				GLib.warning("%s", notice);
			}
			var parked = (OLLMrpc.Bin.Stream) null;
			if (request.connection.allow_resume && session_uuid != "" &&
				OLLMrpc.Transport.Connection.resume_bins != null &&
				OLLMrpc.Transport.Connection.resume_bins.has_key(session_uuid)) {
				int now = (int) (GLib.get_monotonic_time() / 1000000);
				var seen = OLLMrpc.Transport.Connection.resume_seen.get(session_uuid);
				if (now - seen <= 1800) {
					parked = OLLMrpc.Transport.Connection.resume_bins.get(session_uuid);
				}
				OLLMrpc.Transport.Connection.resume_bins.unset(session_uuid);
				OLLMrpc.Transport.Connection.resume_seen.unset(session_uuid);
			}
			var uuid = GLib.Uuid.string_random();
			if (parked != null) {
				uuid = session_uuid;
			}
			if (request.connection.allow_resume) {
				request.connection.session_uuid = uuid;
			}
			this.session_uuid = uuid;
			request.reply(new OLLMrpc.Response() {
				msg = notice,
				retval = OLLMrpc.val("o", this)
			});
			this.session_uuid = "";
			if (parked == null) {
				return;
			}
			parked.in_stream = request.connection.bin.in_stream;
			parked.out_stream = request.connection.bin.out_stream;
			parked.connection = request.connection;
			parked.live_handles = request.connection.live_handles;
			request.connection.bin = parked;
		}

		public void shutdown(OLLMrpc.Request request)
		{
			this.ready = false;
			request.reply(new OLLMrpc.Response() {
				msg = "ok"
			});
			this.app.quit();
		}

		public override void bin_write_prop(
			OLLMrpc.Bin.Stream ctx,
			GLib.ParamSpec prop
		) throws GLib.Error
		{
			if (prop.name == "app") {
				return;
			}
			if (prop.name == "session-uuid" && this.session_uuid == "") {
				return;
			}
			bin_default_write_prop(ctx, prop);
		}

		public override void bin_read_prop(
			OLLMrpc.Bin.Stream ctx,
			GLib.ParamSpec prop,
			uint8 type_byte
		) throws GLib.Error
		{
			if (prop.name == "app") {
				return;
			}
			bin_default_read_prop(ctx, prop, type_byte);
		}
	}
}

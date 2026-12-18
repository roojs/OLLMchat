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
	public enum LostReply {
		UNSET,
		RETRY,
		CLOSE
	}

	/**
	 * Shared outbound session API for {@link SocketSession},
	 * {@link TlsSession}, {@link HttpBin}, and {@link HttpJson}.
	 */
	public abstract class Session : GLib.Object
	{
		/** Seconds to wait for a matching {@link Response} id. */
		public uint call_timeout_seconds { get; set; default = 120; }

		public bool connected { get; protected set; default = false; }

		/**
		 * Last {@link connect} failure (boot, socket, handshake, or hello).
		 * Empty when {@link connected} is true.
		 */
		public string connect_error { get; protected set; default = ""; }

		/**
		 * True when {@link SocketSession} decodes live GObject handles.
		 */
		public bool live_handles { get; set; default = false; }

		/**
		 * When true, this session keeps its wire-name tables
		 * across a reconnect and sends the session UUID back.
		 * The caller sets this when constructing the session.
		 */
		public bool allow_resume { get; set; default = false; }

		/**
		 * When true, a dropped socket redials before the
		 * session is flagged disconnected. The caller sets
		 * this when constructing the session. Default is off.
		 */
		public bool allow_reconnect { get; set; default = false; }

		public uint retries { get; construct set; }

		/**
		 * Session UUID from the last RPC-Daemon.resume reply,
		 * or empty before the first flagged connect.
		 * Callers set {@link allow_resume}; the library
		 * fills this.
		 */
		protected string session_uuid = "";

		/**
		 * Calls parked while {@link socket_lost} redials.
		 * Not failed until the redial limit is used up.
		 */
		protected Gee.ArrayList<PendingWrite> held {
			get; set; default = new Gee.ArrayList<PendingWrite>();
		}

		/**
		 * Hello from the last {@link connect}. The redial
		 * sends this again.
		 */
		protected Request redial_hello;

		protected int redial_tries = 0;
		protected bool redialing = false;

		/**
		 * Name tables from the previous socket, kept while
		 * connect exchanges RPC-Daemon.resume on a fresh
		 * stream.
		 */
		protected Bin.Stream? resume_bin = null;

		/**
		 * Handle id → local proxy when {@link live_handles} is on.
		 */
		public Gee.HashMap<int, GLib.Object> proxies {
			get; set; default = new Gee.HashMap<int, GLib.Object>();
		}

		public signal void notification(Notification notif);

		/**
		 * Server → client GI callback invoke (socket sessions only).
		 *
		 * @param call packed callback id, reply id, and arguments
		 */
		public signal void invoke(Live.Invoke call);

		/**
		 * Lets the owner supply credentials before a TCP TLS handshake
		 * ({@link SocketSessionBase} / {@link TlsSession} only; unused on
		 * HTTP sessions).
		 *
		 * @param connection TLS connection about to handshake
		 */
		public signal void configure_tls(GLib.TlsClientConnection connection);

		/**
		 * Emitted when {@link call} completes with a daemon
		 * {@link Response.error}.
		 */
		public signal void failed(Request request, Error error);

		public signal void retrying();

		public signal void lost();

		protected Bin.Stream? bin { get; set; }
		protected int next_id { get; set; default = 1; }
		protected Gee.ArrayList<PendingWrite> pending {
			get; private set; default = new Gee.ArrayList<PendingWrite>();
		}
		protected bool closing { get; set; default = false; }
		protected bool sending { get; set; default = false; }

		public LostReply lost_reply { get; set; }

		private bool lost_open = false;

		static construct
		{
			Error.rpc_register();
			Notification.rpc_register();
			OLLMrpc.Live.Invoke.rpc_register();
			Request.rpc_register();
			Response.rpc_register();
		}

		public abstract async bool connect(
			Request hello_request,
			ClientBoot? boot = null
		);

		public virtual async Response call(Request request) throws GLib.Error
		{
			if (this.retries < 1) {
				return yield this.issue_call(request);
			}
			GLib.Error? lost_error = null;
			var attempt = 0;
			while (true) {
				try {
					var response = yield this.issue_call(request);
					this.lost_reply = LostReply.UNSET;
					this.lost_open = false;
					return response;
				} catch (GLib.Error e) {
					if (e.code != (int) OLLMrpc.RpcErrorCode.NOT_CONNECTED &&
						!e.message.contains("disconnected")) {
						throw e;
					}
					lost_error = e;
				}
				attempt++;
				if (attempt <= this.retries) {
					this.retrying();
					continue;
				}
				if (this.lost_reply == LostReply.RETRY) {
					this.lost_reply = LostReply.UNSET;
					this.lost_open = false;
				}
				if (!this.lost_open) {
					this.lost_open = true;
					this.lost();
				}
				/* Wait every second for lost_reply to change; up to one minute. */
				for (var second = 0; second < 60; second++) {
					if (this.lost_reply != LostReply.UNSET) {
						break;
					}
					var tick = new Gee.Promise<bool>();
					GLib.Timeout.add_seconds(1, () => {
						tick.set_value(true);
						return false;
					});
					yield tick.future.wait_async();
				}
				switch (this.lost_reply) {
					case LostReply.RETRY:
						attempt = 0;
						lost_error = null;
						continue;

					default:
						break;
				}
				break;
			}
			this.lost_reply = LostReply.UNSET;
			this.lost_open = false;
			if (lost_error != null) {
				throw lost_error;
			}
			throw new RpcErrorCode.NOT_CONNECTED("Connection lost");
		}

		public abstract void disconnect();

		public virtual Response call_sync(Request request) throws GLib.Error
		{
			throw new GLib.IOError.FAILED("call_sync is not available on this session");
		}

		public virtual Response call_poll(Request request) throws GLib.Error
		{
			throw new GLib.IOError.FAILED("call_poll is not available on this session");
		}

		protected void wire_bin(
			GLib.DataInputStream input,
			GLib.DataOutputStream output
		)
		{
			this.bin = new Bin.Stream(input, output) {
				live_handles = this.live_handles,
				client = this
			};
		}

		protected async bool finish_hello(
			Request hello_request,
			PendingWrite entry
		)
		{
			Response hello;
			try {
				hello = yield this.wait_response(entry, hello_request.method);
			} catch (GLib.Error e) {
				this.connect_error = e.message != ""
					? e.message
					: "could not start or reach the filesystem daemon (ollmfilesd)";
				GLib.critical(
					"connect hello %s id=%d: %s",
					hello_request.method,
					hello_request.id,
					this.connect_error
				);
				if (this.redialing) {
					return false;
				}
				this.disconnect();
				return false;
			}
			if (hello.error != null) {
				this.connect_error = hello.error.message != ""
					? hello.error.message
					: "could not start or reach the filesystem daemon (ollmfilesd)";
				GLib.critical(
					"hello failed id=%d: %s",
					hello_request.id,
					this.connect_error
				);
				if (this.redialing) {
					return false;
				}
				this.disconnect();
				return false;
			}
			var client_version = "0.0.0";
			if (hello_request.args.size >= 3 &&
				hello_request.args.get(2).holds(typeof(string)) &&
				hello_request.args.get(2).get_string() != "") {
				client_version = hello_request.args.get(2).get_string();
			}
			var daemon = new OLLMrpc.Daemon();
			if (hello.retval.holds(typeof(OLLMrpc.Daemon))) {
				daemon = (OLLMrpc.Daemon) hello.retval.get_object();
			}
			if (hello.retval.holds(typeof(string)) && hello.retval.get_string() != "") {
				daemon.version = hello.retval.get_string();
			}
			if (this.allow_resume) {
				var offered = this.session_uuid;
				this.session_uuid = daemon.session_uuid;
				if (offered != "" && offered == daemon.session_uuid && this.resume_bin != null) {
					this.resume_bin.in_stream = this.bin.in_stream;
					this.resume_bin.out_stream = this.bin.out_stream;
					this.resume_bin.live_handles = this.live_handles;
					this.resume_bin.client = this;
					this.bin = this.resume_bin;
				}
				this.resume_bin = null;
			}
			if (daemon.compare(client_version, 2) < 0) {
				this.connect_error = "The server is " + daemon.version + ". This client is " + client_version + ".";
				GLib.critical("hello version id=%d: %s", hello_request.id, this.connect_error);
				if (this.redialing) {
					return false;
				}
				this.disconnect();
				return false;
			}
			if (daemon.compare(client_version, 2) > 0) {
				GLib.warning("This client is %s. The server is %s.", client_version, daemon.version);
			}
			GLib.debug("connect ok hello id=%d", hello_request.id);
			this.connect_error = "";
			return true;
		}

		protected void abort_pending_on_disconnect(string socket_path)
		{
			var aborted = new Gee.ArrayList<PendingWrite>();
			aborted.add_all(this.pending);
			this.pending.clear();
			this.proxies.clear();
			foreach (var entry in aborted) {
				GLib.warning("disconnect abort %s id=%d socket_path=%s",
					entry.request.method, entry.request.id, socket_path);
				entry.done_response = new Response() {
					id = entry.request.id,
					error = new Error.INTERNAL_ERROR("Client: disconnected")
				};
				entry.promise.set_value(entry.done_response);
			}
		}

		protected void complete_pending(
			int id,
			Response? response,
			GLib.Error? error
		)
		{
			Session hold = this;
			for (var i = 0; i < hold.pending.size; i++) {
				if (hold.pending.get(i).request.id != id) {
					continue;
				}
				var entry = hold.pending.get(i);
				hold.pending.remove_at(i);
				if (error != null) {
					GLib.critical("RPC failed %s id=%d: %s",
						entry.request.method, id, error.message);
					entry.done_response = new Response() {
						id = entry.request.id,
						error = new Error.INTERNAL_ERROR(error.message)
					};
					entry.promise.set_value(entry.done_response);
				} else {
					entry.done_response = response;
					entry.promise.set_value(response);
				}
				hold.after_complete_pending();
				return;
			}
		}

		protected virtual void after_complete_pending()
		{
			if (this.connected) {
				this.send_head.begin();
			}
		}

		protected virtual async void send_head() {}

		protected async Response wait_response(
			PendingWrite entry,
			string method
		) throws GLib.Error
		{
			var timeout_id = 0U;
			if (this.call_timeout_seconds > 0) {
				timeout_id = GLib.Timeout.add_seconds(
					this.call_timeout_seconds,
					() => {
						GLib.warning(
							"call timed out %s id=%d after %u s",
							entry.request.method,
							entry.request.id,
							this.call_timeout_seconds
						);
						this.complete_pending(
							entry.request.id,
							null,
							new GLib.IOError.TIMED_OUT("call timed out")
						);
						return false;
					}
				);
			}
			try {
				return yield entry.promise.future.wait_async();
			} finally {
				if (timeout_id != 0) {
					GLib.Source.remove(timeout_id);
				}
			}
		}

		protected void dispatch_message(
			Bin.Serializable msg,
			Live.BufferStream? buffer_stream,
			int poll_depth
		)
		{
			while (poll_depth > 0 && buffer_stream != null
				&& buffer_stream.socket != null) {
				var buffer_poll = GLib.PollFD();
				buffer_poll.fd = buffer_stream.socket.get_fd();
				buffer_poll.events = GLib.IOCondition.IN;
				var buffer_fds = new GLib.PollFD[] { buffer_poll };
				if (GLib.poll(buffer_fds, 0) <= 0
					|| (buffer_fds[0].revents & GLib.IOCondition.IN) == 0) {
					break;
				}
				try {
					buffer_stream.receive_one();
				} catch (GLib.IOError e) {
					if (e.code == GLib.IOError.WOULD_BLOCK) {
						break;
					}
					GLib.warning("buffer stream receive: %s", e.message);
					break;
				} catch (GLib.Error e) {
					GLib.warning("buffer stream receive: %s", e.message);
					break;
				}
			}
			var response = msg as Response;
			if (response != null) {
				var found = false;
				foreach (var entry in this.pending) {
					if (entry.request.id != response.id) {
						continue;
					}
					found = true;
					break;
				}
				if (!found) {
					GLib.error("unexpected response id %d", response.id);
				}
				if (buffer_stream != null) {
					response.buffer = buffer_stream.take_pending();
				}
				if (response.error != null) {
					GLib.debug(
						"replied id=%d error=%s",
						response.id,
						response.error.message
					);
				}
				if (response.error == null) {
					GLib.debug("replied id=%d", response.id);
				}
				this.complete_pending(response.id, response, null);
				return;
			}
			var call = msg as Live.Invoke;
			if (call != null) {
				this.invoke(call);
				return;
			}
			var notif = msg as Notification;
			if (notif != null) {
				GLib.debug(
					"notification method=%s object_type=%s",
					notif.method,
					notif.object_type
				);
				if (buffer_stream != null) {
					buffer_stream.attach(notif);
				}
				if (this.live_handles && notif.method.has_prefix("notify::")
					&& this.proxies.has_key(notif.id)
					&& notif.args.size > 0)
				{
					var prop_name = notif.method.substring(8);
					var helper = OLLMrpc.Bin.TypeOverride.lookup(
						this.proxies.get(notif.id).get_class().find_property(prop_name).value_type);
					if (helper != null) {
						var consumed = 0;
						this.proxies.get(notif.id).set_property(
							prop_name,
							helper.unpack(notif.args, 0, out consumed)
						);
					}
					if (helper == null) {
						this.proxies.get(notif.id).set_property(
							prop_name,
							notif.args.get(0)
						);
					}
				}
				this.notification(notif);
				return;
			}
			GLib.error("unexpected wire message type");
		}

		protected async Response issue_call(Request request) throws GLib.Error
		{
			request.id = this.next_id++;
			if (!this.connected) {
				this.failed(request, new OLLMrpc.Error.NOT_CONNECTED(""));
				throw new RpcErrorCode.NOT_CONNECTED("");
			}
			var entry = new PendingWrite(request);
			if (this.redialing) {
				this.held.add(entry);
			}
			if (!this.redialing) {
				this.pending.add(entry);
				this.send_head.begin();
			}
			Response response;
			try {
				response = yield this.wait_response(entry, request.method);
			} catch (GLib.Error e) {
				var transport_error = new Error.INTERNAL_ERROR(e.message);
				transport_error.domain = e.domain.to_string();
				transport_error.gerror_code = e.code;
				this.failed(request, transport_error);
				throw e;
			}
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
	}
}
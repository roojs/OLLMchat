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
	 * Shared socket dial, queue, and fd read watch. Each build compiles
	 * ''SocketSession.vala'' (Windows/Linux) or ''SocketSession.android.vala''
	 * as {@link SocketSession} ( {@link call_sync} / {@link call_poll} ).
	 * {@link TlsSession} extends {@link SocketSession} on Android builds.
	 */
	public abstract class SocketSessionBase : Session
	{
		public string data_dir { get; construct; }
		public string pid { get; construct; }
		public string socket_path { get; construct; }
		public bool debug { get; set; default = true; }
		public bool pass_data_dir { get; set; default = false; }
		public bool force_localhost_tls { get; set; default = false; }

		public Live.BufferStream? buffer_stream { get; private set; default = null; }

		protected GLib.SocketConnection? socket;
		protected GLib.DataInputStream? input;
		protected GLib.DataOutputStream? output;
		protected GLib.IOChannel? read_channel;
		protected uint read_watch_id = 0;
		protected GLib.MainLoop? sync_loop;
		protected int poll_depth = 0;

		protected SocketSessionBase(
			string data_dir,
			string pid,
			string socket_name
		)
		{
			var full_pid = pid;
			var full_socket = socket_name;
			if (data_dir != "") {
				full_pid = GLib.Path.build_filename(data_dir, pid);
				full_socket = GLib.Path.build_filename(data_dir, socket_name);
			}
			Object(
				data_dir: data_dir,
				pid: full_pid,
				socket_path: full_socket
			);
		}

		public override async bool connect(
			Request hello_request,
			ClientBoot? boot = null
		)
		{
			if (this.connected && !this.redialing) {
				this.connect_error = null;
				return true;
			}
			this.redial_hello = hello_request;
			hello_request.id = this.next_id++;
			if (boot != null) {
				var blank = boot.data_dir == "" && boot.pid == "" && boot.socket_path == "";
				if (boot.data_dir == "") {
					boot.data_dir = this.data_dir;
				}
				if (boot.pid == "") {
					boot.pid = this.pid;
				}
				if (boot.socket_path == "") {
					boot.socket_path = this.socket_path;
				}
				if (blank) {
					boot.debug = this.debug;
					boot.pass_data_dir = this.pass_data_dir;
				}
				try {
					yield boot.ensure_daemon();
					this.socket = yield boot.connect();
				} catch (GLib.Error e) {
					this.connect_error = new Error.from_glib(e) {
						message = e.message != ""
							? e.message
							: "could not start or reach the filesystem daemon (ollmfilesd)"
					};
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
					return false;
				}
			} else if (this.socket_path.has_prefix("tcp://")) {
				var client = new GLib.SocketClient();
				var tail = this.socket_path.substring(6);
				var host = tail;
				var port = 4141U;
				var colon = tail.last_index_of(":");
				if (colon > 0) {
					host = tail[0:colon];
					int parsed = 4141;
					int.try_parse(tail.substring(colon + 1), out parsed);
					port = (uint16) parsed;
				}
				try {
					this.socket = yield client.connect_to_host_async(
						host, (uint16) port, null);
				} catch (GLib.Error e) {
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
					return false;
				}
			} else {
#if G_OS_WIN32 || ANDROID
				this.connect_error = new Error.INTERNAL_ERROR("unix sockets are not available");
				GLib.critical("connect %s: %s",
					this.socket_path, this.connect_error.message);
				return false;
#else
				try {
					var client = new GLib.SocketClient();
					this.socket = yield client.connect_async(
						new GLib.UnixSocketAddress(this.socket_path),
						null
					);
				} catch (GLib.Error e) {
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s",
						this.socket_path, this.connect_error.message);
					return false;
				}
#endif
			}
			var bin_in = this.socket.get_input_stream();
			var bin_out = this.socket.get_output_stream();
			if (this.socket_path.has_prefix("tcp://")
				&& !(this.socket_path.has_prefix("tcp://127.0.0.1")
					&& !this.force_localhost_tls)) {
				try {
					var tls_link = GLib.TlsClientConnection.@new(this.socket, null);
					this.configure_tls(tls_link);
					tls_link.accept_certificate.connect((peer_cert, errors) => {
						return peer_cert != null
							&& (errors & ~GLib.TlsCertificateFlags.BAD_IDENTITY) == 0;
					});
					yield tls_link.handshake_async();
					bin_in = tls_link.get_input_stream();
					bin_out = tls_link.get_output_stream();
				} catch (GLib.Error e) {
					this.connect_error = new Error.from_glib(e);
					GLib.critical("connect %s: %s", this.socket_path, this.connect_error.message);
					return false;
				}
			}
			this.input = new GLib.DataInputStream(bin_in);
			this.output = new GLib.DataOutputStream(bin_out);
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
			this.wire_bin(this.input, this.output);
			if (this.live_handles && !this.socket_path.has_prefix("tcp://")) {
				this.buffer_stream = new Live.BufferStream();
				yield this.buffer_stream.connect_client(this.socket_path);
			}
			this.connected = true;
			var fd = this.socket.get_socket().get_fd();
#if G_OS_WIN32
			this.read_channel = new GLib.IOChannel.win32_socket(fd);
#else
			this.read_channel = new GLib.IOChannel.unix_new(fd);
#endif
			this.read_channel.set_encoding(null);
			this.read_channel.set_buffered(false);
			this.read_watch_id = this.read_channel.add_watch(
				GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR,
				this.on_read
			);
			GLib.debug("read watch started");
			if (this.allow_resume) {
				hello_request.method = "RPC-Daemon.resume";
				if (hello_request.args.size >= 4) {
					hello_request.args.set(3, OLLMrpc.val("s", this.session_uuid));
				}
				if (hello_request.args.size < 4) {
					hello_request.args.add(OLLMrpc.val("s", this.session_uuid));
				}
			}
			var entry = new PendingWrite(hello_request);
			this.pending.add(entry);
			this.send_head.begin();
			return yield this.finish_hello(hello_request, entry);
		}

		public override void disconnect()
		{
			if (this.closing) {
				return;
			}
			if (!this.connected &&
				this.socket == null &&
				this.read_watch_id == 0 &&
				this.bin == null) {
				return;
			}
			this.closing = true;
			GLib.debug("disconnect socket_path=%s pending=%u",
				this.socket_path, this.pending.size);
			this.sending = false;
			this.connected = false;
			if (this.read_watch_id != 0) {
				GLib.Source.remove(this.read_watch_id);
				this.read_watch_id = 0;
			}
			this.read_channel = null;
			if (this.allow_resume && this.resume_bin == null) {
				this.resume_bin = this.bin;
			}
			this.bin = null;
			this.input = null;
			this.output = null;
			if (this.buffer_stream != null) {
				this.buffer_stream.close();
				this.buffer_stream = null;
			}
			if (this.socket != null) {
				try {
					this.socket.close();
				} catch (GLib.Error e) {
				}
				this.socket = null;
			}
			this.abort_pending_on_disconnect(this.socket_path);
			if (this.sync_loop != null) {
				this.sync_loop.quit();
			}
			this.closing = false;
		}

		/**
		 * Socket dropped. When {@link allow_reconnect} is
		 * set, redial up to three times off the IO callback.
		 * Otherwise disconnect.
		 */
		protected virtual async void socket_lost()
		{
			if (this.closing || this.redialing) {
				return;
			}
			if (!this.allow_reconnect) {
				this.disconnect();
				return;
			}
			this.redialing = true;
			GLib.Idle.add(this.socket_lost.callback);
			yield;
			if (this.closing) {
				return;
			}
			this.held.add_all(this.pending);
			this.pending.clear();
			while (this.redial_tries < 3) {
				this.redial_tries++;
				if (this.read_watch_id != 0) {
					GLib.Source.remove(this.read_watch_id);
					this.read_watch_id = 0;
				}
				this.read_channel = null;
				this.input = null;
				this.output = null;
				if (this.socket != null) {
					try {
						this.socket.close();
					} catch (GLib.Error e) {
					}
					this.socket = null;
				}
				this.sending = false;
				var ok = yield this.connect(this.redial_hello);
				if (this.closing) {
					return;
				}
				if (ok) {
					this.redial_tries = 0;
					this.redialing = false;
					foreach (var entry in this.held) {
						entry.sent = false;
					}
					this.pending.add_all(this.held);
					this.held.clear();
					this.send_head.begin();
					return;
				}
				this.pending.clear();
			}
			this.pending.add_all(this.held);
			this.held.clear();
			this.redialing = false;
			this.disconnect();
		}

		protected override void after_complete_pending()
		{
			if (this.sync_loop != null) {
				this.sync_loop.quit();
			} else if (this.poll_depth == 0 && this.connected) {
				this.send_head.begin();
			}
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
				GLib.debug("id=%d method=%s", head.request.id, head.request.method);
				if (this.buffer_stream != null) {
					this.buffer_stream.write_with(head.request.buffer,
						head.request, this.bin);
				} else {
					this.bin.write(head.request);
					yield this.output.flush_async(GLib.Priority.DEFAULT, null);
				}
				head.sent = true;
			} catch (GLib.Error e) {
				this.complete_pending(head.request.id, null, e);
			}
			this.sending = false;
			if (this.pending.size > 0 && !this.pending.get(0).sent) {
				this.send_head.begin();
			}
		}

		protected bool poll_drain_readable(GLib.IOChannel source)
		{
			if (!this.connected || this.bin == null) {
				return true;
			}
			try {
				var msg = this.bin.parse();
				this.dispatch_message(msg, this.buffer_stream, this.poll_depth);
			} catch (GLib.IOError e) {
				if (e.code == GLib.IOError.WOULD_BLOCK) {
					return true;
				}
				GLib.warning("%s", e.message);
				this.socket_lost.begin();
				return true;
			} catch (GLib.Error e) {
				GLib.warning("%s", e.message);
				this.socket_lost.begin();
				return true;
			}
			if (this.bin != null && this.bin.in_stream.get_available() > 0) {
				return this.poll_drain_readable(source);
			}
			return true;
		}

		protected bool on_read(GLib.IOChannel source, GLib.IOCondition condition)
		{
			if ((condition & GLib.IOCondition.HUP) != 0 || (condition & GLib.IOCondition.ERR) != 0) {
				GLib.warning("socket closed socket_path=%s pending=%u hup=%s err=%s",
					this.socket_path, this.pending.size,
					((condition & GLib.IOCondition.HUP) != 0).to_string(),
					((condition & GLib.IOCondition.ERR) != 0).to_string());
				this.socket_lost.begin();
				return false;
			}
			if ((condition & GLib.IOCondition.IN) == 0) {
				return this.connected;
			}
			if (!this.connected || this.bin == null) {
				return this.connected;
			}
			this.poll_drain_readable(source);
			return this.connected;
		}
	}
}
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
	 * TCP TLS using {@link Transport.ReplyInputStream} and a post-send
	 * parse loop. Cleartext loopback uses the fd read watch from
	 * {@link SocketSessionBase}. Android steady-state TLS; extends
	 * {@link SocketSession} (async {@link call} on Android builds).
	 */
	public class TlsSession : SocketSession
	{
		private GLib.TlsClientConnection? tls_connection;
		private Transport.ReplyInputStream? tls_reply_in = null;
		private uint tls_idle_id = 0;

		public TlsSession(string endpoint)
		{
			base("", "", endpoint);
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
				if (boot.socket_path == "") {
					boot.socket_path = this.socket_path;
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
			} else {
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
			}
			var bin_in = this.socket.get_input_stream();
			var bin_out = this.socket.get_output_stream();
			if (!(this.socket_path.has_prefix("tcp://127.0.0.1")
				&& !this.force_localhost_tls)) {
				try {
					var tls_link = GLib.TlsClientConnection.@new(this.socket, null);
					this.configure_tls(tls_link);
					tls_link.accept_certificate.connect((peer_cert, errors) => {
						return peer_cert != null
							&& (errors & ~GLib.TlsCertificateFlags.BAD_IDENTITY) == 0;
					});
					yield tls_link.handshake_async();
					this.tls_connection = tls_link;
					this.socket.socket.blocking = true;
					this.tls_reply_in = new Transport.ReplyInputStream(
						tls_link.get_input_stream(),
						this.socket.socket.fd);
					bin_in = this.tls_reply_in;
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
			this.connected = true;
			if (this.tls_reply_in != null) {
				this.socket.socket.blocking = false;
				this.tls_idle_id = GLib.Timeout.add(50, () => {
					if (this.tls_idle_id == 0 || !this.connected
						|| this.tls_reply_in == null || this.bin == null) {
						return false;
					}
					if (this.sending) {
						return true;
					}
					if (this.bin.in_stream.get_available() < 1) {
						var pollable = this.tls_connection.get_input_stream()
							as GLib.PollableInputStream;
						if (pollable == null || !pollable.is_readable()) {
							return true;
						}
					}
					try {
						var msg = this.bin.parse();
						this.dispatch_message(msg, null, 0);
					} catch (GLib.Error e) {
						if (e.code == GLib.IOError.WOULD_BLOCK
							|| e.code == GLib.IOError.TIMED_OUT) {
							return true;
						}
						GLib.warning("%s", e.message);
						this.tls_idle_id = 0;
						this.socket_lost.begin();
						return false;
					}
					return true;
				});
			} else {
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
			}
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
			if (this.tls_idle_id != 0) {
				GLib.Source.remove(this.tls_idle_id);
				this.tls_idle_id = 0;
			}
			if (this.tls_reply_in != null) {
				this.tls_reply_in.wait_until = 0;
				this.tls_reply_in = null;
			}
			this.tls_connection = null;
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
			if (this.socket != null) {
				try {
					this.socket.close();
				} catch (GLib.Error e) {
				}
				this.socket = null;
			}
			this.abort_pending_on_disconnect(this.socket_path);
			this.closing = false;
		}

		protected override async void socket_lost()
		{
			if (this.tls_idle_id != 0) {
				GLib.Source.remove(this.tls_idle_id);
				this.tls_idle_id = 0;
			}
			if (this.tls_reply_in != null) {
				this.tls_reply_in.wait_until = 0;
				this.tls_reply_in = null;
			}
			this.tls_connection = null;
			yield base.socket_lost();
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
			if (!this.connected || this.bin == null || this.output == null) {
				return;
			}
			this.sending = true;
			try {
				GLib.debug("id=%d method=%s", head.request.id, head.request.method);
				this.bin.write(head.request);
				yield this.output.flush_async(GLib.Priority.DEFAULT, null);
				head.sent = true;
			} catch (GLib.Error e) {
				this.complete_pending(head.request.id, null, e);
			}
			this.sending = false;
			var reply_in = this.tls_reply_in;
			if (head.sent && reply_in != null) {
				if (this.tls_idle_id != 0) {
					GLib.Source.remove(this.tls_idle_id);
					this.tls_idle_id = 0;
				}
				this.socket.socket.blocking = true;
				var wait_until = GLib.get_monotonic_time();
				if (this.call_timeout_seconds > 0) {
					wait_until += (int64) this.call_timeout_seconds * 1000000;
				} else {
					wait_until += 10 * 1000000;
				}
				reply_in.wait_until = wait_until;
				while (head.done_response == null && this.connected
					&& this.tls_reply_in == reply_in) {
					try {
						var msg = this.bin.parse();
						this.dispatch_message(msg, null, 0);
					} catch (GLib.IOError e) {
						if (this.tls_reply_in == reply_in) {
							reply_in.wait_until = 0;
						}
						GLib.warning("%s", e.message);
						GLib.Idle.add(() => {
							this.socket_lost.begin();
							return false;
						});
						break;
					} catch (GLib.Error e) {
						if (this.tls_reply_in == reply_in) {
							reply_in.wait_until = 0;
						}
						GLib.warning("%s", e.message);
						GLib.Idle.add(() => {
							this.socket_lost.begin();
							return false;
						});
						break;
					}
				}
				if (this.tls_reply_in == reply_in) {
					reply_in.wait_until = 0;
				}
				if (this.connected && head.done_response == null) {
					this.complete_pending(
						head.request.id,
						null,
						new GLib.IOError.TIMED_OUT("call timed out"));
				}
				if (this.connected && this.tls_reply_in != null) {
					this.socket.socket.blocking = false;
					this.tls_idle_id = GLib.Timeout.add(50, () => {
						if (this.tls_idle_id == 0 || !this.connected
							|| this.tls_reply_in == null || this.bin == null) {
							return false;
						}
						if (this.sending) {
							return true;
						}
						if (this.bin.in_stream.get_available() < 1) {
							var pollable = this.tls_connection.get_input_stream()
								as GLib.PollableInputStream;
							if (pollable == null || !pollable.is_readable()) {
								return true;
							}
						}
						try {
							var msg = this.bin.parse();
							this.dispatch_message(msg, null, 0);
						} catch (GLib.Error e) {
							if (e.code == GLib.IOError.WOULD_BLOCK
								|| e.code == GLib.IOError.TIMED_OUT) {
								return true;
							}
							GLib.warning("%s", e.message);
							this.tls_idle_id = 0;
							this.socket_lost.begin();
							return false;
						}
						return true;
					});
				}
			}
			if (this.pending.size > 0 && !this.pending.get(0).sent) {
				this.send_head.begin();
			}
		}
	}
}
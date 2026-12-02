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
	 * Windows and Linux builds: {@link call_sync} via a private
	 * {@link GLib.MainContext} and socket fd watch;
	 * {@link call_poll} via {@link GLib.poll}. Android builds compile
	 * ''SocketSession.android.vala'' instead of this file.
	 */
	public class SocketSession : SocketSessionBase
	{
		private GLib.MainContext? sync_context;
		private int sync_depth = 0;

		public SocketSession(
			string data_dir,
			string pid,
			string socket_name
		)
		{
			base(data_dir, pid, socket_name);
		}

		public override Response call_sync(Request request) throws GLib.Error
		{
			request.id = this.next_id++;
			if (!this.connected) {
				this.failed(request, new OLLMrpc.Error.NOT_CONNECTED(""));
				throw new RpcErrorCode.NOT_CONNECTED("");
			}
			var entry = new PendingWrite(request);
			this.pending.add(entry);
			var outer = (this.sync_context == null);
			if (outer) {
				if (this.read_watch_id != 0) {
					GLib.Source.remove(this.read_watch_id);
					this.read_watch_id = 0;
				}
				this.sync_context = new GLib.MainContext();
			}
			var saved_loop = this.sync_loop;
			var my_loop = new GLib.MainLoop(this.sync_context, false);
			this.sync_loop = my_loop;
			var sync_watch = this.read_channel.create_watch(
				GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR
			);
			sync_watch.set_callback(this.on_read);
			sync_watch.attach(this.sync_context);
			GLib.Source? timeout_source = null;
			if (this.call_timeout_seconds > 0) {
				timeout_source = new GLib.TimeoutSource.seconds(this.call_timeout_seconds);
				timeout_source.set_callback(() => {
					GLib.warning("call timed out %s id=%d after %u s",
						entry.request.method, entry.request.id, this.call_timeout_seconds);
					this.complete_pending(
						entry.request.id, null, new GLib.IOError.TIMED_OUT("call timed out"));
					return false;
				});
				timeout_source.attach(this.sync_context);
			}
			this.sync_depth++;
			try {
				while (entry.done_response == null) {
					if (!this.sending && this.pending.size > 0) {
						var sent_one = false;
						for (var i = 0; i < this.pending.size; i++) {
							var p = this.pending.get(i);
							if (p.sent) {
								continue;
							}
							this.sending = true;
							GLib.debug("id=%d method=%s", p.request.id, p.request.method);
							if (this.buffer_stream != null) {
								this.buffer_stream.write_with(p.request.buffer,
									p.request, this.bin);
							} else {
								this.bin.write(p.request);
								this.output.flush(null);
							}
							p.sent = true;
							this.sending = false;
							sent_one = true;
							break;
						}
						if (sent_one) {
							continue;
						}
					}
					if (entry.done_response != null) {
						break;
					}
					my_loop.run();
				}
			} catch (GLib.Error e) {
				this.sending = false;
				this.complete_pending(
					this.pending.size > 0 ? this.pending.get(0).request.id : entry.request.id,
					null, e);
			} finally {
				this.sync_depth--;
				if (timeout_source != null) {
					timeout_source.destroy();
				}
				sync_watch.destroy();
				this.sync_loop = saved_loop;
				if (outer) {
					this.sync_context = null;
					if (this.connected && this.read_channel != null) {
						this.read_watch_id = this.read_channel.add_watch(
							GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR,
							this.on_read
						);
						if (this.pending.size > 0 && !this.pending.get(0).sent) {
							this.send_head.begin();
						}
					}
				}
			}
			if (entry.done_response == null) {
				throw new GLib.IOError.FAILED("call ended without response");
			}
			if (entry.done_response.error == null) {
				return entry.done_response;
			}
			GLib.warning("%s id=%d: %s",
				request.method, request.id, entry.done_response.error.message);
			this.failed(request, entry.done_response.error);
			var quark = GLib.Quark.from_string(entry.done_response.error.domain);
			var code = entry.done_response.error.gerror_code;
			if (entry.done_response.error.domain == "") {
				quark = new RpcErrorCode.INTERNAL_ERROR("").domain;
				code = entry.done_response.error.code;
			}
			throw new GLib.Error.literal(quark, code, entry.done_response.error.message);
		}

		public override Response call_poll(Request request) throws GLib.Error
		{
			request.id = this.next_id++;
			if (!this.connected) {
				this.failed(request, new OLLMrpc.Error.NOT_CONNECTED(""));
				throw new RpcErrorCode.NOT_CONNECTED("");
			}
			var entry = new PendingWrite(request);
			this.pending.add(entry);
			if (this.poll_depth == 0 && this.read_watch_id != 0) {
				GLib.Source.remove(this.read_watch_id);
				this.read_watch_id = 0;
			}
			this.poll_depth++;
			try {
				this.sending = true;
				GLib.debug("id=%d method=%s", entry.request.id, entry.request.method);
				if (this.buffer_stream != null) {
					this.buffer_stream.write_with(entry.request.buffer,
						entry.request, this.bin);
				} else {
					this.bin.write(entry.request);
					this.output.flush(null);
				}
				entry.sent = true;
				this.sending = false;
			} catch (GLib.Error e) {
				this.sending = false;
				this.complete_pending(entry.request.id, null, e);
			}
			var poll_fd = -1;
			var poll_source = GLib.PollFD();
			if (this.read_channel != null) {
#if G_OS_WIN32
				poll_fd = this.read_channel.win32_get_fd();
#else
				poll_fd = this.read_channel.unix_get_fd();
#endif
				poll_source.fd = poll_fd;
				poll_source.events = GLib.IOCondition.IN | GLib.IOCondition.ERR | GLib.IOCondition.HUP;
			}
			var deadline_us = (int64) 0;
			if (this.call_timeout_seconds > 0) {
				deadline_us = GLib.get_monotonic_time()
					+ (int64) this.call_timeout_seconds * 1000000;
			}
			while (entry.done_response == null) {
				if (deadline_us > 0 && GLib.get_monotonic_time() >= deadline_us) {
					GLib.warning("call timed out %s id=%d after %u s",
						entry.request.method, entry.request.id, this.call_timeout_seconds);
					this.complete_pending(
						entry.request.id, null, new GLib.IOError.TIMED_OUT("call timed out"));
					break;
				}
				if (this.bin.in_stream.get_available() > 0) {
					this.poll_drain_readable(this.read_channel);
				}
				if (entry.done_response != null) {
					break;
				}
				if (poll_fd < 0) {
					GLib.error("%s id=%d: poll socket fd missing", entry.request.method, entry.request.id);
				}
				var timeout_ms = -1;
				if (deadline_us > 0) {
					var remain_us = deadline_us - GLib.get_monotonic_time();
					if (remain_us <= 0) {
						continue;
					}
					timeout_ms = (int) (remain_us / 1000);
					if (timeout_ms == 0) {
						timeout_ms = 1;
					}
				}
				var poll_fds = new GLib.PollFD[] { poll_source };
				if (GLib.poll(poll_fds, timeout_ms) <= 0) {
					continue;
				}
				if ((poll_fds[0].revents & GLib.IOCondition.ERR) != 0
					|| (poll_fds[0].revents & GLib.IOCondition.HUP) != 0) {
					GLib.warning("socket closed socket_path=%s pending=%u",
						this.socket_path, this.pending.size);
					this.disconnect();
					break;
				}
				if ((poll_fds[0].revents & GLib.IOCondition.IN) == 0) {
					continue;
				}
				this.poll_drain_readable(this.read_channel);
				if (entry.done_response != null) {
					break;
				}
			}
			this.poll_depth--;
			if (this.poll_depth == 0 && this.connected && this.read_channel != null) {
				this.read_watch_id = this.read_channel.add_watch(
					GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR,
					this.on_read
				);
				if (this.pending.size > 0 && !this.pending.get(0).sent) {
					this.send_head.begin();
				}
			}
			if (entry.done_response == null) {
				throw new GLib.IOError.FAILED("call ended without response");
			}
			if (entry.done_response.error == null) {
				return entry.done_response;
			}
			GLib.warning("%s id=%d: %s",
				request.method, request.id, entry.done_response.error.message);
			this.failed(request, entry.done_response.error);
			var quark = GLib.Quark.from_string(entry.done_response.error.domain);
			var code = entry.done_response.error.gerror_code;
			if (entry.done_response.error.domain == "") {
				quark = new RpcErrorCode.INTERNAL_ERROR("").domain;
				code = entry.done_response.error.code;
			}
			throw new GLib.Error.literal(quark, code, entry.done_response.error.message);
		}
	}
}
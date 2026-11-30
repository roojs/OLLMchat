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

namespace OLLMrpc.Transport
{
	/**
	 * TLS input stream that polls the socket on {@link GLib.IOError.WOULD_BLOCK}
	 * while {@link wait_until} is armed.
	 *
	 * {@link TlsClient.call} sets the deadline so a mid-message stall retries
	 * the same read without starting a second {@link Bin.Stream.parse}. When
	 * {@link wait_until} is zero, reads pass through so {@link TlsClient.watch}
	 * keeps non-blocking behavior.
	 */
	internal class ReplyInputStream : GLib.FilterInputStream
	{
		public int fd { get; set; }
		public int64 wait_until { get; set; }

		public ReplyInputStream(GLib.InputStream base_stream, int fd)
		{
			Object(base_stream: base_stream, close_base_stream: false);
			this.fd = fd;
			this.wait_until = 0;
		}

		public override ssize_t read(
			uint8[] buffer,
			GLib.Cancellable? cancellable = null
		) throws GLib.IOError
		{
			while (true) {
				try {
					return this.base_stream.read(buffer, cancellable);
				} catch (GLib.IOError e) {
					if (e.code != GLib.IOError.WOULD_BLOCK ||
						this.wait_until == 0 ||
						GLib.get_monotonic_time() >= this.wait_until) {
						throw e;
					}
					var reply_poll = GLib.PollFD();
					reply_poll.fd = this.fd;
					reply_poll.events = GLib.IOCondition.IN;
					GLib.poll(new GLib.PollFD[] { reply_poll }, 200);
				}
			}
		}

		public override bool close(GLib.Cancellable? cancellable = null) throws GLib.IOError
		{
			if (!this.close_base_stream) {
				return true;
			}
			return this.base_stream.close(cancellable);
		}
	}
}
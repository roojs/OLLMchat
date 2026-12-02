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
	 * Android build: async {@link call} only (no {@link call_sync} fd
	 * MainContext loop). Compiled instead of ''SocketSession.vala''.
	 */
	public class SocketSession : SocketSessionBase
	{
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
			throw new GLib.IOError.FAILED("call_sync is not available");
		}

		public override Response call_poll(Request request) throws GLib.Error
		{
			throw new GLib.IOError.FAILED("call_poll is not available");
		}
	}
}
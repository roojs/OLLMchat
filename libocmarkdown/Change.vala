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

namespace Markdown {
	/**
	 * Captured segment after a marker end inside an open {@link ActionBlock}.
	 *
	 * @param kind Marker segment (search, divider, or replace)
	 * @param body Text accumulated since the previous marker end
	 */
	public class Change : Object {
		public ActionKind kind { get; construct set; }
		public string body { get; construct set; }

		public Change(ActionKind kind, string body) {
			Object(kind: kind, body: body);
		}
	}
}
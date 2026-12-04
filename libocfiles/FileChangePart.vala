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

namespace OLLMfiles
{
	/**
	 * One hunk row on a {@link FileChange}.
	 *
	 * Mirror of a markdown action-block row. {@link kind} is
	 * 0 old text, 1 divider, 2 replacement, in that order.
	 * {@link body} is the text since the previous marker.
	 * {@link FileChange.apply_changes} walks a list of these.
	 */
	public class FileChangePart : Object
	{
		/**
		 * 0 old text, 1 divider, 2 replacement.
		 */
		public int kind { get; construct set; }

		/**
		 * Text since the previous marker.
		 */
		public string body { get; construct set; }

		/**
		 * One copied hunk row.
		 *
		 * @param kind 0 old text, 1 divider, 2 replacement
		 * @param body Text since the previous marker
		 */
		public FileChangePart(int kind, string body)
		{
			Object(kind: kind, body: body);
		}
	}
}

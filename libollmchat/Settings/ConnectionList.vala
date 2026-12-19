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

namespace OLLMchat.Settings
{
	/**
	 * ListModel of configured {@link Connection} objects.
	 *
	 * {@link Config2.connections} is this store. Dropdowns bind to it.
	 * URL lookup uses {@link get}, {@link set}, {@link has_key}, and {@link unset}.
	 * The default connection is {@link default}; dropdowns use {@link default_index}.
	 * Load and {@link Connection.is_default} notify keep {@link default} current.
	 *
	 * == Example ==
	 *
	 * {{{
	 * config.connections.set(connection.url, connection);
	 * dropdown.model = config.connections;
	 * dropdown.selected = config.connections.default_index;
	 * var found = config.connections.get(connection.url);
	 * }}}
	 *
	 * @since 1.0
	 */
	public class ConnectionList : Object, GLib.ListModel
	{
		/**
		 * Backing store: ArrayList containing Connection objects.
		 */
		public Gee.ArrayList<Connection> items { get; private set; default = new Gee.ArrayList<Connection>((a, b) => {
				return a.url == b.url;
			});
		}

		/**
		 * URL → Connection lookup for the same objects as {@link items}.
		 */
		public Gee.HashMap<string, Connection> connection_map { get; private set; default = new Gee.HashMap<string, Connection>(); }

		/**
		 * Number of configured connections.
		 */
		public int size {
			get {
				return this.items.size;
			}
		}

		/**
		 * Connection marked {@link Connection.is_default}.
		 *
		 * Set when a connection is added or {@link Connection.is_default} changes.
		 * Null when no connection is marked default.
		 */
		public Connection? @default { get; private set; }

		/**
		 * List index of {@link default}.
		 *
		 * 0 when no connection is marked default.
		 */
		public int default_index { get; private set; default = 0; }

		/**
		 * Whether a connection with this URL is in the list.
		 *
		 * @param url Connection URL
		 * @return true if the URL is present
		 */
		public bool has_key(string url)
		{
			return this.connection_map.has_key(url);
		}

		/**
		 * Connection for this URL.
		 *
		 * @param url Connection URL
		 * @return The connection, or null if the URL is not present
		 */
		public Connection? get(string url)
		{
			return this.connection_map.get(url);
		}

		/**
		 * List index of the connection stored under this URL.
		 *
		 * @param url Connection URL
		 * @return The index, or -1 if the URL is not present
		 */
		public int index(string url)
		{
			if (!this.has_key(url)) {
				return -1;
			}
			return this.items.index_of(this.get(url));
		}

		/**
		 * Marks one connection as the default.
		 *
		 * Setting default clears {@link Connection.is_default} on the others.
		 * Unsetting default on the only connection leaves it default.
		 * Unsetting default otherwise marks the first other connection as default.
		 *
		 * @param url Connection URL
		 * @param is_default Whether this connection should be default
		 */
		public void choose_default(string url, bool is_default)
		{
			if (!is_default && this.size == 1) {
				this.get(url).is_default = true;
				return;
			}
			this.get(url).is_default = is_default;
		}

		/**
		 * Adds or replaces the connection stored under this URL.
		 *
		 * @param url Connection URL
		 * @param connection Connection object
		 */
		public void set(string url, Connection connection)
		{
			if (this.connection_map.has_key(url)) {
				var existing = this.connection_map.get(url);
				this.connection_map.set(url, connection);
				if (existing == connection) {
					return;
				}
				var was_default = existing == this.default;
				var position = this.items.index_of(existing);
				this.items.set(position, connection);
				this.items_changed((uint)position, 1, 1);
				connection.notify["is-default"].connect(() => {
					if (connection.is_default) {
						var previous = this.default;
						this.default = connection;
						this.default_index = this.items.index_of(connection);
						if (previous != null && previous != connection) {
							previous.is_default = false;
						}
						return;
					}
					if (this.default != connection) {
						return;
					}
					if (this.size == 1) {
						connection.is_default = true;
						return;
					}
					var next = this.items.get(0);
					if (next == connection) {
						next = this.items.get(1);
					}
					next.is_default = true;
				});
				if (connection.is_default) {
					var previous = this.default;
					this.default = connection;
					this.default_index = position;
					if (previous != null && previous != connection) {
						previous.is_default = false;
					}
					return;
				}
				if (!was_default) {
					return;
				}
				this.default = null;
				this.default_index = 0;
				if (this.items.size == 0) {
					return;
				}
				this.items.get(0).is_default = true;
				return;
			}
			this.connection_map.set(url, connection);
			this.append(connection);
		}

		/**
		 * Removes the connection stored under this URL.
		 *
		 * @param url Connection URL
		 */
		public void unset(string url)
		{
			if (!this.connection_map.has_key(url)) {
				return;
			}
			var connection = this.connection_map.get(url);
			this.connection_map.unset(url);
			this.remove(connection);
		}

		/**
		 * ListModel interface implementation: Get the item type.
		 */
		public Type get_item_type()
		{
			return typeof(Connection);
		}

		/**
		 * ListModel interface implementation: Get the number of items.
		 */
		public uint get_n_items()
		{
			return this.items.size;
		}

		/**
		 * ListModel interface implementation: Get item at position.
		 */
		public Object? get_item(uint position)
		{
			if (position >= this.items.size) {
				return null;
			}
			return this.items.get((int)position);
		}

		/**
		 * Append an item to the list (ListStore-compatible).
		 *
		 * @param item The Connection item to append
		 */
		public void append(Connection item)
		{
			if (!this.connection_map.has_key(item.url)) {
				this.connection_map.set(item.url, item);
			}
			var position = this.items.size;
			this.items.add(item);
			this.items_changed(position, 0, 1);
			item.notify["is-default"].connect(() => {
				if (item.is_default) {
					var previous = this.default;
					this.default = item;
					this.default_index = this.items.index_of(item);
					if (previous != null && previous != item) {
						previous.is_default = false;
					}
					return;
				}
				if (this.default != item) {
					return;
				}
				if (this.size == 1) {
					item.is_default = true;
					return;
				}
				var next = this.items.get(0);
				if (next == item) {
					next = this.items.get(1);
				}
				next.is_default = true;
			});
			if (!item.is_default) {
				return;
			}
			var previous = this.default;
			this.default = item;
			this.default_index = position;
			if (previous != null && previous != item) {
				previous.is_default = false;
			}
		}

		/**
		 * Remove an item from the list by item reference.
		 *
		 * @param item The Connection item to remove
		 */
		public void remove(Connection item)
		{
			var position = this.items.index_of(item);
			if (position < 0) {
				return;
			}

			this.connection_map.unset(item.url);
			this.items.remove_at(position);
			this.items_changed((uint)position, 1, 0);
			if (item != this.default) {
				if (position < this.default_index) {
					this.default_index--;
				}
				return;
			}
			this.default = null;
			this.default_index = 0;
			if (this.items.size == 0) {
				return;
			}
			this.items.get(0).is_default = true;
		}
	}
}

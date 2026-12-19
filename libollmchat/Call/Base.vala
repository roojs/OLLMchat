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

namespace OLLMchat.Call
{
	/**
	 * Abstract base class for all Ollama API calls.
	 *
	 * Provides common functionality for making HTTP requests to the Ollama API,
	 * including URL building, request execution, and response handling. Handles
	 * streaming responses and error management. Subclasses must set url_endpoint
	 * and implement request-specific logic.
	 */
	public abstract class Base : Object, Json.Serializable
	{
		public Settings.Connection? connection { get; set; }
		public string chat_content { get; set; default = ""; }
		protected string url_endpoint;
		protected string http_method = "POST";
		/** If true, base URL has /api stripped so the request goes to host/v1/... (OpenAI-compatible). */
		protected bool is_openai = false;
		public GLib.Cancellable? cancellable { get; set; default = null; }
		/** Set by subclasses before streaming; never null when handle_streaming_response runs. */
		public Response.Base streaming_response { get; set; }

		protected Base(Settings.Connection? connection = null)
		{
			this.connection = connection;
		}

		public unowned ParamSpec? find_property(string name)
		{
			return this.get_class().find_property(name);
		}

		public new void Json.Serializable.set_property(ParamSpec pspec, Value value)
		{
			base.set_property(pspec.get_name(), value);
		}

		public new Value Json.Serializable.get_property(ParamSpec pspec)
		{
			Value val = Value(pspec.value_type);
			base.get_property(pspec.get_name(), ref val);
			return val;
		}

		protected string build_url()
		{
			if (this.connection == null) {
				return "";
			}
			var base_url = this.connection.url;
			if (!base_url.has_suffix("/")) {
				base_url += "/";
			}
			if (this.is_openai && this.connection.ollama_native == 1 &&
				base_url.has_suffix("api/")) {
				base_url = base_url.substring(0, base_url.length - 4);
			}
			return base_url + this.url_endpoint;
		}

		protected async Bytes send_request(bool needs_body) throws Error
		{
			if (this.connection == null) {
				throw new OllmError.INVALID_ARGUMENT("Connection is null");
			}

			if (this.is_openai) {
				yield this.connection.detect_ollama();
			}
			var url = this.build_url();
			
			// Soup is initialized when Connection is created, never null
			// Timeout is already set on soup (via connection.timeout property)
			
			var message = this.connection.soup_message(this.http_method, url);

			switch (this.http_method) {
				case "POST":
				case "DELETE":
					if (!needs_body) {
						break;
					}
					this.set_request_body(message);
					break;
				default:
					break;
			}

			GLib.debug("Request URL: %s", url);

			var bytes = yield this.connection.soup.send_and_read_async(message, GLib.Priority.DEFAULT, null);

			if (message.status_code != 200) {
				if (bytes != null && bytes.get_size() > 0) {
					this.parse_error_from_json((string)bytes.get_data(),
						message.status_code == 400 ? "Bad request: " : "");
				}
				this.handle_message_error(message);
			}

			return bytes;
		}

		protected virtual string get_request_body()
		{
			var json_node = Json.gobject_serialize(this);
			var generator = new Json.Generator();
			generator.set_root(json_node);
			return generator.to_data(null);
		}

		public virtual Json.Node serialize_property(string property_name, Value value, ParamSpec pspec)
		{
			switch (property_name) {
				case "chat-content":
				case "connection":
				case "cancellable":
				case "streaming-response":
					// Exclude these properties from serialization
					return null;
				default:
					return default_serialize_property(property_name, value, pspec);
			}
		}

		public virtual bool deserialize_property(string property_name, out Value value, ParamSpec pspec, Json.Node property_node)
		{
			return default_deserialize_property(property_name, out value, pspec, property_node);
		}

		private void set_request_body(Soup.Message message)
		{
			var request_body = this.get_request_body();
			message.set_request_body_from_bytes("application/json", new Bytes(request_body.data));
		}

		/**
		 * One parsed NDJSON line as {@link Response.Chunk} (chat, create, and pull streams share this DTO).
		 * Default no-op; {@link Chat}, {@link Create}, and {@link Pull} override.
		 * @return false to abort NDJSON streaming (fatal chunk handling); true to continue.
		 */
		protected virtual bool process_streaming_chunk(Response.Chunk chunk)
		{
			// Intentionally empty: only Chat / Create / Pull override; Base only parses and dispatches here.
			return true;
		}

		/** Throws OllmError.FAILED for non-200 status; call after attempting to parse JSON error body if desired. */
		protected void handle_message_error(Soup.Message message) throws OllmError
		{
			switch (message.status_code) {
				case 400:
					throw new OllmError.FAILED("fetch returned 400: Bad request. Please check your request parameters.");
				case 401:
					throw new OllmError.FAILED("fetch returned 401: Unauthorized. Please check your API key.");
				case 404:
					throw new OllmError.FAILED("fetch returned 404: Not found.");
				default:
					if (message.status_code >= 500) {
						throw new OllmError.FAILED("fetch returned " + message.status_code.to_string() + ": Server error. The server may be experiencing issues.");
					}
					throw new OllmError.FAILED("fetch returned " + message.status_code.to_string());
			}
		}

		protected void parse_error_from_json(string json_data, string prefix) throws OllmError
		{
			var parser = new Json.Parser();
			try {
				parser.load_from_data(json_data, -1);
			} catch (Error e) {
				// If JSON parsing fails, throw an error about it
				throw new OllmError.FAILED(@"Failed to parse error response: $(e.message)");
			}
				
			var root = parser.get_root();
			if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
				throw new OllmError.FAILED("Failed to parse error response: invalid JSON structure");
			}
			
			var root_obj = root.get_object();
			if (!root_obj.has_member("error")) {
				throw new OllmError.FAILED("Failed to parse error response: no error field found");
			}

			var error_node = root_obj.get_member("error");
			if (error_node.get_node_type() == Json.NodeType.OBJECT) {
				var error_obj = error_node.get_object();
				if (!error_obj.has_member("message") || error_obj.get_member("message").get_node_type() != Json.NodeType.VALUE) {
					throw new OllmError.FAILED("Failed to parse error response: empty or missing error message");
				}
				var error_message = error_obj.get_string_member("message");
				if (error_message == null || error_message == "") {
					throw new OllmError.FAILED("Failed to parse error response: empty or missing error message");
				}
				throw new OllmError.FAILED(prefix + error_message);
			}
			if (error_node.get_node_type() == Json.NodeType.VALUE) {
				var error_message = error_node.get_string();
				if (error_message == null || error_message == "") {
					throw new OllmError.FAILED("Failed to parse error response: empty or missing error message");
				}
				throw new OllmError.FAILED(prefix + error_message);
			}
			throw new OllmError.FAILED("Failed to parse error response: empty or missing error message");
		}

		private void parse_streaming_error(InputStream? input_stream, string prefix) throws OllmError
		{
			if (input_stream == null) {
				return;
			}
			
			// Read error response from stream (synchronous - should be fast for a single line)
			var data_stream = new DataInputStream(input_stream);
			string? line = null;
			size_t length = 0;
			try {
				line = data_stream.read_line(out length, this.cancellable);
			} catch (Error e) {
				// If reading fails, just return (fall through to default error)
				GLib.debug("Failed to read error response from stream: %s", e.message);
				return;
			}
			
			if (line == null || line.strip() == "") {
				return;
			}
			
			this.parse_error_from_json(line.strip(), prefix);
		}

		protected async void handle_streaming_response(Soup.Message message) throws Error
		{
			// Use send_async() to get InputStream for true streaming
			// In Vala's libsoup-3.0 bindings, send_async() is already async and returns InputStream directly
			// Soup is initialized when Connection is created, never null
			// Timeout is already set on soup (via connection.timeout property)
			
			InputStream? input_stream = null;
			try {
				input_stream = yield this.connection.soup.send_async(
						message, GLib.Priority.DEFAULT, this.cancellable);
			} catch (GLib.IOError e) {
				if (this.cancellable == null || !this.cancellable.is_cancelled())
					throw e;
				// User cancelled - mark done
				this.streaming_response.done = true;
				return;
			}
			
			if (message.status_code != 200) {
				this.parse_streaming_error(input_stream,
					message.status_code == 400 ? "Bad request: " : "");
				this.handle_message_error(message);
			}
			
			if (input_stream == null) {
				throw new OllmError.FAILED("Failed to get response input stream");
			}
			
			// Process the stream line by line as data arrives
			try {
				yield this.process_json_streaming(input_stream);
			} catch (GLib.IOError e) {
				if (this.cancellable == null || !this.cancellable.is_cancelled())
					throw e;
				// User cancelled - mark done
				this.streaming_response.done = true;
				return;
			}
		}

		private async void process_json_streaming(InputStream input_stream) throws Error
		{
			var line_buffer = new StringBuilder();
			var data_input = new DataInputStream(input_stream);

			while (true) {
				string? line = null;
				try {
					line = yield data_input.read_line_async(GLib.Priority.DEFAULT, this.cancellable);
				} catch (GLib.IOError e) {
					if (e.code == GLib.IOError.CANCELLED) {
						// User cancelled - break gracefully
						break;
					}
					// Re-throw other IO errors
					throw e;
				}

				if (line == null) {
					break;
				}

				var trimmed = line.strip();
				if (trimmed != "") {
					this.process_json_chunk(trimmed);
				}
			}

			if (line_buffer.len > 0) {
				var final_line = line_buffer.str.strip();
				if (final_line != "") {
					this.process_json_chunk(final_line);
				}
			}
		}

		private async void process_streaming(InputStream input_stream) throws Error
		{
			while (true) {
				var chunk_str = yield this.read_chunk(input_stream);
				if (chunk_str == null) {
					break;
				}

				if (!this.process_json_chunk(chunk_str)) {
					throw new OllmError.FAILED(
						"Streaming stopped: output repeated; possible infinite generation loop.");
				}
			}
		}

		private async string? read_chunk(InputStream input_stream) throws Error
		{
			uint8[] chunk = new uint8[4096];
			ssize_t bytes_read = yield input_stream.read_async(chunk, GLib.Priority.DEFAULT, null);

			if (bytes_read <= 0) {
				return null;
			}

			return (string)chunk[0:bytes_read];
		}

		private bool process_json_chunk(string chunk_str)
		{
			var trimmed = chunk_str.strip();
			//GLib.debug("GOT: %s", trimmed);
			if (trimmed == "" || !trimmed.has_suffix("}")) {
				return true;
			}
			var parser = new Json.Parser();
			try {
				parser.load_from_data(trimmed, -1);
				var chunk_node = parser.get_root();
				if (chunk_node == null || chunk_node.get_node_type() != Json.NodeType.OBJECT) {
					GLib.debug("Skipping non-object JSON chunk: %s", trimmed.substring(0, trimmed.length > 100 ? 100 : trimmed.length));
					return true;
				}
				// Only log first chunk when message not yet set
				// if (this.streaming_response.message == null) {
				// 	GLib.debug("First streaming response: %s", trimmed);
				// }
				var chunk_obj = chunk_node.get_object();
				if (chunk_obj.has_member("done") && chunk_obj.get_boolean_member("done") == true) {
					GLib.debug("Last streaming response: %s", trimmed);
				}
				var payload_node = new Json.Node(Json.NodeType.OBJECT);
				payload_node.set_object(chunk_obj);

				Response.Chunk? stream_chunk = null;
				try {
					stream_chunk = Json.gobject_deserialize(typeof(Response.Chunk), payload_node) as Response.Chunk;
				} catch (Error e) {
					GLib.warning("Failed to deserialize streaming chunk: %s", e.message);
					return true;
				}
				if (stream_chunk == null) {
					return true;
				}
				return this.process_streaming_chunk(stream_chunk);
			} catch (Error e) {
				// Log JSON parsing errors
				GLib.debug("Failed to parse JSON chunk: %s. Error: %s", trimmed.substring(0, trimmed.length > 100 ? 100 : trimmed.length), e.message);
				// Skip invalid JSON chunks - they might be partial or malformed
				return true;
			}
		}

		protected Json.Node parse_response(Bytes bytes) throws Error
		{
			var parser = new Json.Parser();
			parser.load_from_data((string)bytes.get_data(), -1);

			var root = parser.get_root();
			if (root == null) {
				throw new OllmError.FAILED("Invalid JSON response");
			}

			return root;
		}

		protected Gee.ArrayList<Response.Model> parse_models_array(Json.Array array)
		{
			var items = new Gee.ArrayList<Response.Model>((a, b) => {
				return a.name == b.name;
			});

			for (int i = 0; i < array.get_length(); i++) {
				var item_obj = Json.gobject_deserialize(
					typeof(Response.Model), array.get_element(i)) as Response.Model;
				if (item_obj == null) {
					continue;
				}
				items.add(item_obj);
			}

			return items;
		}

		protected async Gee.ArrayList<Response.Model> get_models(string field_name) throws Error
		{
			var bytes = yield this.send_request(false);
			var root = this.parse_response(bytes);

			if (root.get_node_type() != Json.NodeType.OBJECT) {
				throw new OllmError.FAILED("Invalid JSON response");
			}

			var root_obj = root.get_object();
			if (!root_obj.has_member(field_name)) {
				throw new OllmError.FAILED(@"Response missing '$(field_name)' field");
			}

			return this.parse_models_array(root_obj.get_array_member(field_name));
		}
	}
}

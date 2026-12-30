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

namespace OLLMchat.Response
{
	/**
	 * Represents model information from the Ollama server.
	 *
	 * Contains model metadata including name, size, capabilities, context length,
	 * and other details. Used in model listing and model information responses.
	 */
	public class Model : Base
	{
		/**
		 * Model name/identifier. This is the primary identifier for the model.
		 *
		 * When setting Client.model, always use this property (model.name), not model.model.
		 * This ensures consistency across all model sources (models(), ps(), show_model()).
		 *
		 * This property comes from the list API (models() endpoint). When updating from show API,
		 * use update_from_list_model() to preserve the name from the list API.
		 */
		/**
		 * Model name/identifier. This is the primary identifier for the model.
		 *
		 * When setting Client.model, always use this property (model.name), not model.model.
		 * This ensures consistency across all model sources (models(), ps(), show_model()).
		 *
		 * This property comes from the list API (models() endpoint). When updating from show API,
		 * use update_from_list_model() to preserve the name from the list API.
		 */
		public string name { get; set; default = ""; }

		/**
		 * Model identifier from v1/model list API (JSON "id").
		 * Callers sync to name when needed (e.g. Call.Models post-process).
		 */
		public string id { get; set; default = ""; }

		/**
		 * Object type from v1/model API (e.g. "model").
		 */
		public string object { get; set; default = ""; }

		/**
		 * Creation timestamp (Unix epoch) from v1/model API.
		 */
		public int64 created { get; set; default = 0; }

		/**
		 * Owner from v1/model API (e.g. "library", "roojs").
		 */
		public string owned_by { get; set; default = ""; }
		
		/**
		 * Last modified timestamp in ISO 8601 format.
		 *
		 * Available from both list API and show API. Show API takes precedence when updating.
		 */
		public string modified_at { get; set; default = ""; }
		
		/**
		 * Model size in bytes.
		 *
		 * Available from the list API (models() endpoint). When updating from show API,
		 * use update_from_list_model() to preserve the size from the list API.
		 */
		public int64 size { get; set; default = 0; }
		
		/**
		 * Model digest/hash identifier.
		 *
		 * Available from the list API (models() endpoint). When updating from show API,
		 * use update_from_list_model() to preserve the digest from the list API.
		 */
		public string digest { get; set; default = ""; }
		
		/**
		 * List of supported features/capabilities.
		 *
		 * Available from the show API (show_model() endpoint). Common values include:
		 * "completion", "vision", "tools", "thinking", etc.
		 */
		public Gee.ArrayList<string> capabilities { get;  set; default = new Gee.ArrayList<string>(); }

		/**
		 * Chat parameters this model accepts, from the list API.
		 *
		 * OpenRouter fills this on ''/v1/models''. Empty when the list omitted the array.
		 */
		public Gee.ArrayList<string> supported_parameters { get; set; default = new Gee.ArrayList<string>(); }

		/**
		 * Model size in VRAM (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int64 size_vram { get; set; default = 0; }
		
		/**
		 * Total duration in nanoseconds (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int64 total_duration { get; set; default = 0; }
		
		/**
		 * Load duration in nanoseconds (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int64 load_duration { get; set; default = 0; }
		
		/**
		 * Prompt evaluation count (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int prompt_eval_count { get; set; default = 0; }
		
		/**
		 * Prompt evaluation duration in nanoseconds (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int64 prompt_eval_duration { get; set; default = 0; }
		
		/**
		 * Evaluation count (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int eval_count { get; set; default = 0; }
		
		/**
		 * Evaluation duration in nanoseconds (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Not available from list API or show API.
		 */
		public int64 eval_duration { get; set; default = 0; }
		/**
		 * Model identifier from show API response.
		 *
		 * Note: For setting Client.model, always use model.name instead of this property
		 * to ensure consistency. This property may be empty or differ from name in some contexts.
		 *
		 * This property comes from the show API (show_model() endpoint). The name property
		 * comes from the list API (models() endpoint) and is the primary identifier.
		 */
		public string model { get; set; default = ""; }
		
		/**
		 * Expiration timestamp (runtime, from ps() API).
		 *
		 * Available from the ps() API when a model is currently loaded/running.
		 * Indicates when the model will expire/be unloaded if keep_alive is set.
		 * Not available from list API or show API.
		 */
		public string expires_at { get; set; default = ""; }
		
		/**
		 * Context length (maximum tokens the model can process).
		 *
		 * Available from the show API (show_model() endpoint). This is typically found
		 * in the model_info object as "{model_name}.context_length" in the API response.
		 */
		public int context_length { get; set; default = 0; }
		/**
		 * Model parameter settings serialized as text.
		 *
		 * Available from the show API (show_model() endpoint). Contains default parameter
		 * values in format like "temperature 0.7\nnum_ctx 2048". When set, automatically
		 * fills this.options with parsed values.
		 */
		private string backing_parameters = "";
		public string parameters {
			get { return this.backing_parameters; }
			set {
				this.backing_parameters = value;
//				//GLib.debug("Model.parameters set for '%s': '%s'", this.name, value);
				// Automatically fill options from parameters when set
				if (value != "") {
					this.options.fill_from_model(this);
				}
			}
		}
		
		/**
		 * Default options parsed from model parameters.
		 *
		 * Automatically populated when parameters property is set.
		 */
		public OLLMchat.Call.Options options { get; set; default = new OLLMchat.Call.Options(); }

		/**
		 * Returns whether the model supports thinking output.
		 *
		 * True when show-API ''capabilities'' contains ''thinking'', or when
		 * list-API ''supported_parameters'' contains ''reasoning''.
		 */
		public bool is_thinking {
			get {
				////GLib.debug("is_thinking: %s %s", this.name, 
				//	this.capabilities.contains("thinking") ? "1" : "0");
				return this.capabilities.contains("thinking") || 
					this.supported_parameters.contains("reasoning");
			}
			private set { }
		}

		/**
		 * Returns whether the model supports tool/function calling.
		 *
		 * True when show-API ''capabilities'' contains ''tools'', or when
		 * list-API ''supported_parameters'' contains ''tools''.
		 */
		public bool can_call {
			get {
				////GLib.debug("can_call: %s %s", this.name, 
				//	this.capabilities.contains("tools") ? "1" : "0");
				return this.capabilities.contains("tools") || 
					this.supported_parameters.contains("tools");
			}
			private set { }
		}

		/**
		 * Returns a pretty string for model size in GB (e.g. "4.1 GB", "<1GB"), or "" if size is 0.
		 */
		public string size_gb()
		{
			if (this.size == 0) {
				return "";
			}
			var size_gb_val = (double)this.size / (1024.0 * 1024.0 * 1024.0);
			return size_gb_val >= 1.0 ? "%.1f GB".printf(size_gb_val) : "<1GB";
		}

		/**
		 * Returns model name with size in parentheses (e.g., "llama3.1:70b (4.1 GB)")
		 */
		public string name_with_size {
			owned get {
				return this.size == 0 ? this.name : this.name + " (" + this.size_gb() + ")";
			}
		}

		/**
		 * Display name for lists: base name (with size) then variant in brackets.
		 * split by "/"; base = length > 1 ? split[length-1] : name;
		 * prefix = length > 1 ? joinv(split[0:length-1]) : "".
		 * E.g. "roojs/glm-345" → "glm-345 (4.1 GB) [roojs]",
		 * "org/roojs/glm-345" → "glm-345 (4.1 GB) [org/roojs]".
		 * Context is part of ModelUsage, not Model.
		 * Used for sorting and display in list models and CLI.
		 */
		public string display_name {
			owned get {
				var split = this.name.split("/");
				var base_name = split.length > 1 ? split[split.length - 1] : this.name;
				var prefix = split.length > 1 ? string.joinv("/", split[0:split.length - 1]) : "";
				return base_name +
					(this.size == 0 ? "" : " (" + this.size_gb() + ")") +
					(prefix != "" ? " [" + prefix + "]" : "");
			}
		}

		/**
		 * Whether this model should be hidden from model lists.
		 * True for derived temp models (ollmchat-temp/ prefix) and stray
		 * Ollama entries whose names embed a .trycloudflare.com host.
		 */
		public bool is_hidden {
			get {
				return this.name.has_prefix("ollmchat-temp/")
					|| this.name.contains(".trycloudflare.com");
			}
		}

		/**
		 * Whether this model is embedding-only (capability from show API).
		 * Single place for embedding check; Ollama may use "embed" or "embedding" in capabilities.
		 */
		public bool is_embedding {
			get {
				return this.capabilities.contains("embedding");
			}
		}

		/**
		 * Pango markup for subtitle: model name + capability badges (tools, embedding, vision, thinking, cloud).
		 * Each badge has an icon prefix, distinct background colour and bold label.
		 */
		public string subtitle_markup {
			owned get {
				var badge_fmt = "<span background=\"%s\" foreground=\"#000000\"><span font=\"Noto Color Emoji\" weight=\"normal\">%s</span> <span weight=\"bold\">%s</span></span>";
				var s = GLib.Markup.escape_text(this.name, -1);
				if (this.can_call) {
					s += " " + badge_fmt.printf("#ffdd99", "🔧", "tools");
				}
				if (this.is_embedding) {
					s += " " + badge_fmt.printf("#e1bee7", "🏭", "embedding");
				}
				if (this.capabilities.contains("vision")) {
					s += " " + badge_fmt.printf("#c8e6c9", "👁️", "vision");
				}
				if (this.is_thinking) {
					s += " " + badge_fmt.printf("#fff9c4", "🧠", "thinking");
				}
				if (this.capabilities.contains("cloud")) {
					s += " " + badge_fmt.printf("#e3f2fd", "☁️", "cloud");
				}
				return s;
			}
		}

		public Model(Settings.Connection? connection = null)
		{
			base(connection);
		}

		public override Json.Node serialize_property(string property_name, Value value, ParamSpec pspec)
		{
			// Exclude computed properties and client from serialization
			switch (property_name) {
				case "size-gb":
				case "is-thinking":
				case "can-call":
				case "name-with-size":
				case "display-name":
				case "is-hidden":
				case "subtitle-markup":
				case "client":
					// These are computed properties or internal references, skip serialization
					return null;
				case "capabilities":
				case "supported-parameters":
					var names = value.get_object() as Gee.ArrayList<string>;
					if (names == null) {
						return null;
					}
					var array_node = new Json.Node(Json.NodeType.ARRAY);
					array_node.init_array(new Json.Array());
					var json_array = array_node.get_array();
					foreach (var name in names) {
						json_array.add_string_element(name);
					}
					return array_node;
				default:
					// Let default handler process other properties
					return default_serialize_property(property_name, value, pspec);
			}
		}

		public override bool deserialize_property(string property_name, out Value value, ParamSpec pspec, Json.Node property_node)
		{
			// Exclude computed properties from deserialization
			switch (property_name) {
				case "size-gb":
				case "is-thinking":
				case "can-call":
				case "name-with-size":
				case "display-name":
					// These are computed properties, skip deserialization
					value = Value(pspec.value_type);
					return true;
				case "capabilities":
				case "supported-parameters":
					var names = new Gee.ArrayList<string>();
					var array = property_node.get_array();
					for (int i = 0; i < array.get_length(); i++) {
						var element = array.get_element(i);
						names.add(element.get_string());
					}
					value = Value(typeof(Gee.ArrayList));
					value.set_object(names);
					return true;
				default:
					// Let default handler process other properties
					return default_deserialize_property(property_name, out value, pspec, property_node);
			}
		}
		
		/**
		 * Updates this model's properties from another model.
		 * 
		 * Updates fields based on what's available in the source:
		 * - From show API: modified_at, capabilities, context_length, parameters, model
		 * - From list API: size, digest, modified_at (if not already set from show API), name
		 *
		 * This method handles both show API responses (with capabilities/parameters/model) and
		 * list API responses (with size/digest/name). It intelligently merges data, preserving
		 * show API data when present and falling back to list API data when needed.
		 *
		 * @param source The model to copy properties from (can be from show API or list API)
		 */
		public void update_from_list_model(Model source)
		{
			this.freeze_notify();
			
			// Update name (from list API, preserve if already set)
			// Note: name comes from list API, model property comes from show API
			this.name = source.name;
			
			
			// Update modified_at (show API takes precedence, but use list API if not set)
			if (source.modified_at != "") {
				this.modified_at = source.modified_at;
			}
			
			// Update capabilities (only from show API - list API doesn't have this)
			if (source.capabilities.size > 0) {
				this.capabilities.clear();
				foreach (var cap in source.capabilities) {
					this.capabilities.add(cap);
				}
			}

			if (source.supported_parameters.size > 0) {
				this.supported_parameters.clear();
				foreach (var param in source.supported_parameters) {
					this.supported_parameters.add(param);
				}
			}
			
			// Update context_length (only from show API)
			if (source.context_length > 0) {
				this.context_length = source.context_length;
			}
			
			// Update parameters (only from show API)
			if (source.parameters != "") {
				this.parameters = source.parameters;
			}
			
			// Note: model property comes from show API, so we don't copy it from list API
			// The detailed model (this) already has model property from show API response
			
			// Update size (from list API, preserve if already set)
			if (this.size == 0 && source.size != 0) {
				this.size = source.size;
			}
			
			// Update digest (from list API, preserve if already set)
			if (this.digest == "" && source.digest != "") {
				this.digest = source.digest;
			}
			
			this.thaw_notify();
			// Thaw notifications - all property change signals will be emitted now
 		}
		
		
		/**
		* Gets the cache file path for this model.
		*
		* @return Path to the cache file in ~/.local/share/ollmchat/models/
		*/
		public string get_cache_path()
		{
			// Sanitize model name for filesystem (replace / and : with _)
			var safe_name = this.name.replace("/", "_").replace(":", "_");
			var cache_dir = Path.build_filename(
				GLib.Environment.get_user_data_dir(),
				"ollmchat",
				"models"
			);
			// Ensure cache directory exists
			var dir = GLib.File.new_for_path (cache_dir);
			if (dir.query_file_type (GLib.FileQueryInfoFlags.NONE)
			    != GLib.FileType.DIRECTORY) {
				try {
					dir.make_directory_with_parents (null);
				} catch (GLib.IOError e) {
					if (e.code != GLib.IOError.EXISTS) {
						GLib.warning (
							"Failed to create cache directory: %s",
							e.message);
					}
				} catch (GLib.Error e) {
					GLib.warning (
						"Failed to create cache directory: %s",
						e.message);
				}
			}
			return Path.build_filename(cache_dir, safe_name + ".json");
		}

		/**
		* Loads model details from cache if available.
		*
		* @return Model object if cache was loaded successfully, null otherwise
		*/
		public Model? load_from_cache()
		{
			if (this.name == "") {
				return null;
			}
			
			var cache_path = this.get_cache_path();

			if (!GLib.FileUtils.test (
				cache_path, GLib.FileTest.EXISTS)) {
				return null;
			}

			try {
				string contents;
				if (!GLib.FileUtils.get_contents (cache_path, out contents)) {
					return null;
				}

				var cached_model = Json.gobject_from_data (
					typeof (Model), contents, -1) as Model;
				if (cached_model == null) {
					GLib.warning (
						"Failed to load model from cache: %s",
						cache_path);
					return null;
				}

				// Set connection on cached model
				cached_model.connection = this.connection;

				return cached_model;
			} catch (GLib.Error e) {
				GLib.warning (
					"Failed to load model from cache: %s",
					e.message);
				return null;
			}
		}

		/**
		* Saves model details to cache.
		*/
		public void save_to_cache()
		{
			var cache_path = this.get_cache_path();
			
			try {
				var json_node = Json.gobject_serialize(this);
				var generator = new Json.Generator();
				generator.pretty = true;
				generator.indent = 2;
				generator.set_root(json_node);
				var json_str = generator.to_data(null);
				
				var file = File.new_for_path(cache_path);
				file.replace_contents(
					json_str.data,
					null,
					false,
					FileCreateFlags.NONE,
					null
				);
			} catch (Error e) {
				GLib.warning("Failed to save model to cache: %s", e.message);
			}
		}
		
		/**
		 * Customizes the model name based on options, creating a temporary model if needed.
		 *
		 * When Ollama-only options must be baked into the model (num_ctx, top_k, min_p,
		 * typical_p, repeat_last_n, repeat_penalty), returns a temp name under
		 * ollmchat-temp/ and creates it via Call.Create if missing. Per-request v1 options
		 * (temperature, top_p, seed, stop, presence_penalty, frequency_penalty) are not
		 * baked here — ChatCompletions sends those on each request.
		 *
		 * When for_ollama is true, returns this.name immediately — native Call.Chat
		 * sends options on each /api/chat request; baking would double-apply.
		 *
		 * @param connection The connection to use for API calls
		 * @param options Runtime options; -1 / -1.0 means unset for numeric fields
		 * @param for_ollama When true, skip temp-model creation (native chat path)
		 * @return The model name to use (base name or temp variant)
		 * @throws Error if model creation fails
		 */
		public async string customize(
			Settings.Connection connection,
			Call.Options options,
			bool for_ollama = false
		) throws Error
		{
			if (for_ollama) {
				return this.name;
			}

			if (connection.ollama_native != 1) {
				return this.name;
			}

			string suffix =
				(options.num_ctx == -1 ? "" :
					("-ctx" + (options.num_ctx / 1024).to_string() + "K")) +
				(options.top_k == -1 ? "" :
					("-tk" + options.top_k.to_string())) +
				(options.min_p == -1.0 ? "" :
					("-mp" + options.min_p.to_string().replace(".", "p"))) +
				(options.typical_p == -1.0 ? "" :
					("-typ" + options.typical_p.to_string().replace(".", "p"))) +
				(options.repeat_last_n == -1 ? "" :
					("-rln" + options.repeat_last_n.to_string())) +
				(options.repeat_penalty == -1.0 ? "" :
					("-rp" + options.repeat_penalty.to_string().replace(".", "p")));

			if (suffix == "") {
				return this.name;
			}

			string temp_name = "ollmchat-temp/" + this.name + suffix;

			if (connection.models.has_key(temp_name)) {
				return temp_name;
			}

			var create_call = new Call.Create(connection, temp_name) {
				from = this.name
			};

			if (options.num_ctx != -1) {
				create_call.parameters.num_ctx = options.num_ctx;
			}
			if (options.top_k != -1) {
				create_call.parameters.top_k = options.top_k;
			}
			if (options.min_p != -1.0) {
				create_call.parameters.min_p = options.min_p;
			}
			if (options.typical_p != -1.0) {
				create_call.parameters.typical_p = options.typical_p;
			}
			if (options.repeat_last_n != -1) {
				create_call.parameters.repeat_last_n = options.repeat_last_n;
			}
			if (options.repeat_penalty != -1.0) {
				create_call.parameters.repeat_penalty = options.repeat_penalty;
			}

			try {
				yield create_call.exec_create();
			} catch (Error e) {
				GLib.warning(
					"Failed to create temp model '%s': %s. Falling back to base model '%s'",
					temp_name,
					e.message,
					this.name
				);
				return this.name;
			}

			return temp_name;
		}
		
	}

}
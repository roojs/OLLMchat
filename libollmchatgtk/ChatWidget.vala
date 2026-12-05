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

namespace OLLMchatGtk
{
	/**
	 * Reusable chat widget that can be embedded anywhere in the project.
	 * 
	 * This widget provides a complete chat interface with markdown rendering
	 * and streaming support. The caller must pass an OLLMchat.Client instance
	 * to the constructor.
	 * 
	 * @since 1.0
	 */
	public class ChatWidget : Gtk.Box
	{
		public ChatView chat_view { get; private set; }
		/**
		 * Content stack: named ''chat'' is {@link chat_view}; tool hosts
		 * may be added by the application (Android chat ↔ tool).
		 */
		public Gtk.Stack view_stack { get; private set; }
		/**
		 * Overlay over the transcript and the composer.
		 *
		 * The child is the stack plus the lower box. The phone
		 * project and file sheet is added here.
		 */
		public Gtk.Overlay cover { get; private set; }
		public ChatPermission permission_widget { get; private set; }
		public ChatBar chat_bar { get; private set; }
		public ChatInput chat_input { get; private set; }
		private Gtk.Box input_column;
		/**
		 * Empty box directly above {@link ChatInput}; app/occoder may add
		 * children (e.g. task progress strip). ChatWidget does not populate
		 * this — only allocates layout.
		 */
		public Gtk.Box above_input { get; private set; }
		/**
		 * Pending mid-run queue ColumnView (shown when caller sets
		 * ''queue.items'' / ''visible'').
		 */
		public MessageQueueView queue_view { get; private set; }
		private Gtk.Box lower_box;
		public OLLMchat.History.Manager manager { get; private set; }

		private string? last_sent_text = null;
		private bool streaming = false;
		/** True while restoring a session from history; used to keep autoscroll disabled until restoration is done. */
		internal bool restoring_session { get; private set; default = false; }
		/**
		* Default message text to display in the input field.
		* 
		* @since 1.0
		*/
		public string default_message { get; set; default = ""; }

		/**
		 * Whether to show the model selection dropdown.
		 * 
		 * If true, the dropdown will be displayed and models will be loaded.
		 * Default is true.
		 * 
		 * @since 1.0
		 */
		public bool show_models { get; set; default = true; }

		/**
		 * When true, keep the composer usable while the session is running
		 * (mid-run follow-up / urgent queue). Default false = hide composer
		 * while streaming.
		 */
		public bool can_queue { get; set; default = false; }

		/**
	 	* Emitted when a message is sent by the user.
		 * 
		 * @param text The message text that was sent
		 * @since 1.0
		 */
		public signal void message_sent(string text);

		/**
		 * Emitted when a response is received from the assistant.
		 * 
		 * @param text The complete response text
		 * @since 1.0
		 */
		public signal void response_received(string text);

		/**
		 * Emitted when an error occurs during chat operations.
		 * 
		 * @param error The error message
		 * @since 1.0
		 */
		public signal void error_occurred(string error);

		/**
		 * Creates a new ChatWidget instance.
		 * 
		 * @param manager The history manager instance
		 * @since 1.0
		 */
		public ChatWidget(OLLMchat.History.Manager manager)
		{
			Object(orientation: Gtk.Orientation.VERTICAL, spacing: 0);

			this.manager = manager;

			// Create permission widget (hidden by default)
			this.permission_widget = new ChatPermission() {
				vexpand = false
			};

			// ChatWidget assembles layout: chat view + lower box (composer, permission, bar)
			this.chat_input = new ChatInput();
			this.chat_bar = new ChatBar(this.manager);

			this.chat_input.send_clicked.connect(this.on_send_clicked);
			this.chat_bar.send_requested.connect(() => {
				if (this.chat_input.text().length > 0) {
					this.on_send_clicked(this.chat_input.text());
				}
			});
			this.chat_bar.stop_clicked.connect(this.on_stop_clicked);
			this.chat_input.expanded_changed.connect((expanded) => {
				this.chat_bar.composer_expanded = expanded;
				this.chat_bar.action_button.visible = this.streaming || expanded;
				var half = this.chat_view.get_allocated_height() / 2;
				if (half > 0) {
					this.chat_input.scrolled.max_height = half;
				}
			});

			// Layout: Box -> [ chat_view, lower_box(input_column, permission, chat_bar) ]
			this.chat_view = new ChatView(this) {
				hexpand = true,
				vexpand = true
			};
			this.above_input = new Gtk.Box(Gtk.Orientation.VERTICAL, 0) {
				hexpand = true,
				vexpand = false
			};
			this.queue_view = new MessageQueueView(this);
			this.above_input.append(this.queue_view);
			this.input_column = new Gtk.Box(Gtk.Orientation.VERTICAL, 0) {
				hexpand = true,
				vexpand = false
			};
			this.input_column.append(this.above_input);
			this.input_column.append(this.chat_input);

			this.lower_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0) {
				hexpand = true,
				vexpand = false
			};
			this.lower_box.add_css_class("chat-composer-strip");
			this.lower_box.append(this.input_column);
			this.lower_box.append(this.permission_widget);
			this.lower_box.append(this.chat_bar);

			this.view_stack = new Gtk.Stack() {
				hexpand = true,
				vexpand = true,
				transition_type = Gtk.StackTransitionType.NONE,
			};
			this.view_stack.add_named(this.chat_view, "chat");
			this.view_stack.visible_child_name = "chat";

			var main_box = new Gtk.Box(Gtk.Orientation.VERTICAL, 0) {
				hexpand = true,
				vexpand = true
			};
			main_box.append(this.view_stack);
			main_box.append(this.lower_box);

			// Connect to manager signals (which relay from active session)
			this.manager.stream_chunk.connect(this.on_stream_chunk_handler);
			this.manager.tool_message.connect((message) => {
				if (this.chat_view == null) {
					return;
				}
				var tail = this.chat_view.append_tool_message(message);
				message.idx_first = this.chat_view.render_box.first_id;
				message.idx_last = tail;
			});
			this.manager.message_added.connect(this.on_message_created);
			
			// session_activated: scroll only when not mid-restore; restoring_session cleared on session_restored
			this.manager.session_activated.connect((session) => {
				GLib.Idle.add(() => {
					if (!this.restoring_session && session is OLLMchat.History.EmptySession) {
						this.chat_view.finalize_assistant_message();
						this.clear_chat();
					}
					if (!this.restoring_session && session.is_running) {
						this.chat_view.scroll_enabled = true;
						/* GLib.debug("scroll_to_bottom_caller reason=session_activated_idle"); */
						this.chat_view.scroll_to_bottom();
					}
					return false;
				});
			});

			this.manager.session_restored.connect((_session) => {
				this.restoring_session = false;
				this.streaming_state(this.manager.session.is_running);
				GLib.Idle.add(() => {
					this.chat_view.scroll_enabled = true;
					/* GLib.debug("scroll_to_bottom_caller reason=session_restored_idle"); */
					this.chat_view.scroll_to_bottom();
					return false;
				});
			});

			// Single source for unhide footer + Stop→Send: agent_status_change (chat start/end, session switch)
			this.manager.agent_status_change.connect(() => {
				if (this.restoring_session) {
					this.streaming_state(true);
					return;
				}
				this.streaming_state(this.manager.session.is_running);
			});

			this.cover = new Gtk.Overlay() {
				hexpand = true,
				vexpand = true,
				child = main_box,
			};
			this.append(this.cover);

			this.manager.notification.connect((notif) => {
				switch (notif.method) {
				case "client.run_tool.start":
					this.chat_view.renderer.on_code_block(true,
						"bash.oc-frame-info " + notif.message);
					this.chat_view.renderer.tool_view.status = notif.action;
					this.chat_view.renderer.tool_view.request_id = notif.id;
					return;

				case "client.run_tool.output":
					this.chat_view.renderer.tool_view.output(notif.message);
					return;

				case "client.run_tool.end":
					this.chat_view.renderer.on_code_block(false, "");
					return;
				}
			});

			this.chat_view.notify["height-request"].connect(() => {
				var half = this.chat_view.get_allocated_height() / 2;
				if (half > 0) {
					this.chat_input.scrolled.max_height = half;
				}
			});

			this.chat_bar.init_models();

			// Connect to notify signal to propagate default_message when property is set
			// messy but usefull for testing.
			this.notify["default-message"].connect(() => {
				/* GLib.debug("[ChatWidget] default_message property set to '%s' (length=%d)", this.default_message, this.default_message.length); */
				this.chat_input.update_entry(this.default_message);
			});
		}

		/** Updates streaming state: hide composer while running unless {@link can_queue}. */
		private void streaming_state(bool streaming)
		{
			this.streaming = streaming;
			var hide_composer = streaming && !this.can_queue;
			/* Drop IME focus before editable/sensitive/visible flip (Android ImContext deadlock). */
			if (hide_composer) {
				var root = this.get_root();
				if (root != null) {
					root.set_focus(null);
				}
			}
			this.chat_input.editable(!hide_composer);
			this.chat_input.sensitive = !hide_composer;
			this.chat_input.visible = !hide_composer;
			this.input_column.visible = !hide_composer;
			this.chat_bar.sync_streaming(streaming);
			if (streaming) {
				return;
			}
			GLib.Idle.add(() => {
				/* GLib.debug("scroll_to_bottom_caller reason=streaming_stop_idle"); */
				this.chat_view.scroll_to_bottom();
				return false;
			});
		}

		/**
		* Switches to a new session, deactivating the current one and activating the new one.
		* 
		* @param session The session to switch to
		* @since 1.0
		*/
		public async void switch_to_session(OLLMchat.History.SessionBase session)
		{
			this.chat_view.finalize_assistant_message();
			this.streaming_state(true);
			this.clear_chat();
			this.chat_view.scroll_enabled = false;
			this.restoring_session = true;

			try {
				yield this.manager.switch_to_session(session);
			} catch (Error e) {
				GLib.warning("Error loading session: %s", e.message);
				this.streaming_state(false);
				this.chat_view.scroll_enabled = true;
				this.restoring_session = false;
				return;
			}
		}

		/**
		 * Handler for message_created signal from manager.
		 * Displays messages in the UI based on their role and is_ui_visible property.
		 */
		private void on_message_created(OLLMchat.Message m, OLLMchat.History.SessionBase? session)
		{
			// Re-enable scrolling only when new messages arrive live, not during history restoration
			if (!this.restoring_session) {
				this.chat_view.scroll_enabled = true;
			}
			if (session == null) {
				GLib.warning("ChatWidget.on_message_created: session is null, cannot render message");
				return;
			}
			if (this.restoring_session && m.role == "tool" &&
					(m.name == "bash" || m.name == "run_command")) {
				var command = "";
				for (var i = 0; i < session.messages.size; i++) {
					var prior = session.messages.get(i);
					for (var c = 0; c < prior.tool_calls.size; c++) {
						var call = prior.tool_calls.get(c);
						if (call.id != m.tool_call_id) {
							continue;
						}
						if (call.function.arguments.has_member("command")) {
							command = call.function.arguments.get_string_member("command");
						}
					}
				}
				var ui_msg = new OLLMchat.Message("assistant",
					OLLMchat.Message.fenced(
						"bash.oc-frame-info.collapsed " + command,
						m.content),
					m.thinking);
				ui_msg.idx_last = this.chat_view.append_complete_assistant_message(ui_msg, session);
				ui_msg.idx_first = this.chat_view.render_box.first_id;
				m.idx_first = ui_msg.idx_first;
				m.idx_last = ui_msg.idx_last;
				return;
			}
			if (!m.is_ui_visible) {
				return;
			}
			
			// Display message based on role (only UI-visible messages reach here)
			switch (m.role) {
				case "ui":
					// "You said" user block and tool/error/preview all arrive as "ui" with fenced content
					var ui_msg = new OLLMchat.Message("assistant", m.content, m.thinking);
					ui_msg.idx_last = this.chat_view.append_complete_assistant_message(ui_msg, session);
					ui_msg.idx_first = this.chat_view.render_box.first_id;
					m.idx_first = ui_msg.idx_first;
					m.idx_last = ui_msg.idx_last;
					/* GLib.debug(
						"chat bind role=%s first=%d last=%d by_id_n=%d rb_first_id=%d msg=%p",
						m.role,
						m.idx_first,
						m.idx_last,
						this.chat_view.render_box.by_id.size,
						this.chat_view.render_box.first_id,
						m); */
					break;
				case "ui-waiting":
				case "ui-waiting-bg":
					GLib.debug("waiting role=%s label=%s is_running=%s streaming=%s",
						m.role,
						m.content,
						this.manager.session.is_running.to_string(),
						this.streaming.to_string());
					this.chat_view.show_waiting_indicator(
						m.content != "" ? m.content : "waiting for a reply");
					if (m.role == "ui-waiting") {
						this.streaming_state(true);
					}
					break;
				case "ui-warning":
					var warning_msg = new OLLMchat.Message("assistant", "⚠️ " + m.content, m.thinking);
					warning_msg.idx_last = this.chat_view.append_complete_assistant_message(warning_msg, session);
					warning_msg.idx_first = this.chat_view.render_box.first_id;
					m.idx_first = warning_msg.idx_first;
					m.idx_last = warning_msg.idx_last;
					/* GLib.debug(
						"chat bind role=%s first=%d last=%d by_id_n=%d rb_first_id=%d msg=%p",
						m.role,
						m.idx_first,
						m.idx_last,
						this.chat_view.render_box.by_id.size,
						this.chat_view.render_box.first_id,
						m); */
					break;
				case "think-stream":
					// For think-stream, content is the thinking text
					var stream_msg = new OLLMchat.Message("assistant", "", m.content);
					stream_msg.idx_last = this.chat_view.append_complete_assistant_message(stream_msg, session);
					stream_msg.idx_first = this.chat_view.render_box.first_id;
					m.idx_first = stream_msg.idx_first;
					m.idx_last = stream_msg.idx_last;
					/* GLib.debug(
						"chat bind role=%s first=%d last=%d by_id_n=%d rb_first_id=%d msg=%p",
						m.role,
						m.idx_first,
						m.idx_last,
						this.chat_view.render_box.by_id.size,
						this.chat_view.render_box.first_id,
						m); */
					break;
				case "content-stream":
				case "content-non-stream":
					// Render streaming/non-streaming messages as assistant messages
					var stream_msg = new OLLMchat.Message("assistant", m.content, m.thinking);
					stream_msg.idx_last = this.chat_view.append_complete_assistant_message(stream_msg, session);
					stream_msg.idx_first = this.chat_view.render_box.first_id;
					m.idx_first = stream_msg.idx_first;
					m.idx_last = stream_msg.idx_last;
					/* GLib.debug(
						"chat bind role=%s first=%d last=%d by_id_n=%d rb_first_id=%d msg=%p",
						m.role,
						m.idx_first,
						m.idx_last,
						this.chat_view.render_box.by_id.size,
						this.chat_view.render_box.first_id,
						m); */
					break;
				case "summary":
					GLib.debug("summary bound is_running=%s streaming=%s content_len=%u",
						this.manager.session.is_running.to_string(),
						this.streaming.to_string(),
						m.content.length);
					this.chat_view.clear_waiting_indicator();
					this.streaming_state(this.manager.session.is_running);
					var summary_body = m.content != "" ? m.content : "…";
					var summary_msg = new OLLMchat.Message(
						"assistant",
						OLLMchat.Message.fenced(
							"markdown.oc-frame-summary.collapsed Conversation summary",
							summary_body));
					summary_msg.idx_last = this.chat_view.append_complete_assistant_message(
						summary_msg, session);
					summary_msg.idx_first = this.chat_view.render_box.first_id;
					m.idx_first = summary_msg.idx_first;
					m.idx_last = summary_msg.idx_last;
					break;
				default:
					// Should not reach here if is_ui_visible is working correctly
					break;
			}
		}
		
		/**
		 * Sends a message programmatically.
		 * 
		 * @param text The message text to send
		 * @since 1.0
		 */
		public void send_message(string text)
		{
			if (text.strip().length == 0) {
				return;
			}

			this.on_send_clicked(text);
		}

		/**
		* Clears the chat history.
		* 
		* @since 1.0
		*/
		public void clear_chat()
		{
			this.chat_view.clear();
			this.last_sent_text = null;
		}

		/**
		* Starts a new chat with the given text in the input field.
		* 
		* Clears the current chat and fills the input field with the text,
		* but does not send it.
		* 
		* @param text The text to put in the input field
		* @since 1.0
		*/
		public async void start_new_chat_with_text(string text)
		{
			// Create a new EmptySession using Manager.create_new_session() to ensure proper initialization
			var empty_session = this.manager.create_new_session();
			
			// Switch to the EmptySession (this clears the chat)
			yield this.switch_to_session(empty_session);
			
			// Set the text in the input field
			this.chat_input.update_entry(text);
		}

		/**
		 * Loads a history session into the chat widget.
		 * 
		 * This method switches to the session and loads its data.
		 * 
		 * @param session The session to load
		 * @throws Error if loading fails
		 * @since 1.0
		 */
		public async void load_session(OLLMchat.History.SessionBase session) throws Error
		{
			// load_session() is essentially the same as switch_to_session()
			// Delegate to switch_to_session() which handles all the logic
			yield this.switch_to_session(session);
		}


	
		private void on_stream_chunk_handler(string new_text, bool is_thinking, OLLMchat.Response.Chat response)
		{
			// Skip only when session was stopped (e.g. user clicked Stop) and this is not the final chunk.
			// When response.done is true we must run to finalize the message; do not return—is_running is cleared by the agent when send_async returns, then agent_status_change drives streaming_state(false).
			if (!this.manager.session.is_running && !response.done) {
				return;
			}

			// Process chunk (even if done, there might be final text to process)
			if (new_text.length > 0) {
				{
					var tail = this.chat_view.append_assistant_chunk(new_text, response);
					response.message.idx_first = this.chat_view.render_box.first_id;
					response.message.idx_last = tail;
				}
			} else if (response.done) {
				// Metrics-only final packet: no text, but ChatView must still leave thinking mode
				// and close the thinking frame before finalize (thinking-only replies).
				{
					var tail = this.chat_view.append_assistant_chunk("", response);
					response.message.idx_first = this.chat_view.render_box.first_id;
					response.message.idx_last = tail;
				}
			}

			// If response is not done, continue waiting
			if (!response.done) {
				return;
			}

			// Response is done - if we have tool_calls but no content was received, we still need to initialize
			// the assistant message state so statistics can be displayed in finalize_assistant_message
			// (append_assistant_chunk safely handles empty text and won't re-initialize if already initialized)
			if (response.message.tool_calls.size > 0 && response.message.content.length == 0) {
				{
					var tail = this.chat_view.append_assistant_chunk("", response);
					response.message.idx_first = this.chat_view.render_box.first_id;
					response.message.idx_last = tail;
				}
			}

			// Response is done - finalize the message
			this.chat_view.finalize_assistant_message(response);
			response.message.idx_first = this.chat_view.render_box.first_id;
			response.message.idx_last = this.chat_view.render_box.last_id;
			
			// Check if this response has tool_calls - if so, tools will be executed and conversation will continue
			// Don't stop streaming yet if tools are being executed (they will auto-continue)
			if (response.message.tool_calls.size > 0) {
				// Clear waiting indicator so permission widgets can be shown
				this.chat_view.clear_waiting_indicator();
				
				// Tools will be executed and conversation will continue automatically
				// Keep streaming active so we can receive the final response
				// Don't emit response_received signal yet - wait for final response after tool execution
				/* GLib.debug("ChatWidget: Response has tool_calls, waiting for tool execution and continuation"); */
				// Don't set streaming to false yet - tools will execute and continue
				// Don't emit response_received - this is not the final response
				return;
			}

			// No tool calls - this is the final response. Do not set_streaming(false) here:
			// the send/stop button is driven by session.is_running via agent_status_change.
			// For skill runner, the first response (task list) is not the end — handle_task_list
			// continues; only when agent send_async returns does is_running become false.
			
			// Clear last_sent_text on successful response
			this.last_sent_text = null;
			
			// Emit response received signal only for final responses (no tool_calls)
			this.response_received(response.message.content);
		}

		private void on_send_clicked(string text)
		{
			// Store the text before clearing input (for error recovery)
			this.last_sent_text = text;

			// Clear input - message will be displayed when message_created signal is received
			this.chat_input.update_entry("");

			// Emit message sent signal
			this.message_sent(text);

			// Set streaming state
			this.streaming_state(true);

			// Send chat request asynchronously (EmptySession will convert to Session on first message)
			// The waiting indicator will be shown when send_starting signal is emitted
			this.send_chat_request.begin(text);
		}

		private async void send_chat_request(string text)
		{
			// Check if we're sending the same question twice (backend duplicate check)
			if (this.last_sent_text != null && this.last_sent_text == text) {
				GLib.warning("[ChatWidget] Warning: Attempting to send the same message again: '%s'", 
					text.length > 50 ? text.substring(0, 50) + "..." : text);
			}
			
			// Create cancellable for stop functionality
			var cancellable = new GLib.Cancellable();
			
			try {
				// Phase 5: Use new pattern - create Message object and call manager.send(session, message)
				// This is the preferred method. EmptySession will convert to Session on first message.
				// Create Message object with "user" role
				// Note: Message is added to Session
				var user_message = new OLLMchat.Message("user", text);
				
				// Call manager.send() - this routes to session.send() which handles everything
				yield this.manager.send(this.manager.session, user_message, cancellable);
				
				// Response is handled by streaming callback
			} catch (GLib.IOError e) {
				// Check if this was a user-initiated cancellation
				if (e.code == GLib.IOError.CANCELLED) {
					// User cancelled - don't show error, just clean up state
					this.cleanup_streaming_state();
					return;
				}
				// Handle other IO errors with specific messages
				string error_msg = "";
				switch (e.code) {
					case GLib.IOError.CONNECTION_REFUSED:
						var default_connection = this.manager.config.connections.get(this.manager.default_model_usage.connection);
						error_msg = "Connection refused. Please ensure the Ollama server is running at " + default_connection.url + ".";
						break;
					case GLib.IOError.TIMED_OUT:
						error_msg = "Request timed out. Please check your network connection and try again.";
						break;
					case GLib.IOError.HOST_UNREACHABLE:
						error_msg = "Host unreachable. Please check your network connection and server URL.";
						break;
					case GLib.IOError.NETWORK_UNREACHABLE:
						error_msg = "Network unreachable. Please check your internet connection.";
						break;
					case GLib.IOError.INVALID_ARGUMENT:
						// Validation/refinement/parse errors (e.g. "Task refinement: ...")
						error_msg = e.message;
						break;
					default:
						error_msg = @"Network error: $(e.message)";
						break;
				}
				this.handle_error(error_msg);
			} catch (OLLMchat.OllmError e) {
				// Provide specific error messages for different error types
				string error_msg = "";
				if (e is OLLMchat.OllmError.INVALID_ARGUMENT) {
					error_msg = e.message;
				} else if (e is OLLMchat.OllmError.FAILED) {
					error_msg = @"Request failed: $(e.message)";
				} else {
					error_msg = @"Error: $(e.message)";
				}
				this.handle_error(error_msg);
			} catch (GLib.Error e) {
				// Generic error handling
				this.handle_error("Unexpected error [%s:%d]: %s".printf(
					e.domain.to_string(), e.code, e.message));
			}
		}

		private void handle_error(string error_msg)
		{
			// Finalize any ongoing assistant message before showing error
			if (this.manager.session.is_running) {
				this.chat_view.finalize_assistant_message();
			}
			
			// Clear any partial response content if streaming was active
			// This ensures we don't show incomplete responses
			// Note: We keep partial response content as it may have content the user wants to see
			
			var error_ui_msg = new OLLMchat.Message("ui",
				OLLMchat.Message.fenced("markdown.oc-frame-danger Error", error_msg));
			this.manager.session.messages.add(error_ui_msg);
			this.manager.message_added(error_ui_msg, this.manager.session);
			this.manager.session.save_async.begin();
			this.error_occurred(error_msg);
			this.cleanup_streaming_state();
			
			// Auto-fill the input with the last sent text so user can retry easily
			if (this.last_sent_text != null && this.last_sent_text.length > 0) {
				this.chat_input.update_entry(this.last_sent_text);
			}
			
			// Conversation history is preserved in session.chat
			// User can retry or continue the conversation after the error
		}

		private void cleanup_streaming_state()
		{
			// Reset all streaming-related state
			this.streaming_state(false);
			// Conversation history is preserved in session.chat
			// Only clear if explicitly requested via clear_chat()
		}

		private void on_stop_clicked()
		{
			this.manager.session.cancel_current_request();
			this.chat_view.finalize_assistant_message();
			// Unhide + Send button are driven only by agent_status_change (cancel_current_request emits it)
		}

	}
}


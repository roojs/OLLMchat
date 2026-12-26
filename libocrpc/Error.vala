/*
 * Copyright (C) 2026 Alan Knowles <alan@roojs.com>
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 3 of the License, or (at your option) any later version.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with this library; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301  USA
 */

namespace OLLMrpc
{
	/**
	 * Wire error object (''code'', ''message'', ''domain'', ''gerror_code'').
	 *
	 * Not {@link GLib.Error} — {@link GLib.Object} for bin encode/decode.
	 * {@link code} is the JSON-RPC number (a {@link RpcErrorCode} value).
	 * {@link domain} / {@link gerror_code} are the {@link GLib.Error} to throw
	 * on the client (function throw or {@link RpcErrorCode}).
	 */
	public class Error : GLib.Object, OLLMrpc.Bin.Serializable
	{
		public int code { get; set; }
		public string message { get; set; default = ""; }
		/**
		 * GLib error domain quark string (e.g. ''g-file-error-quark'').
		 * Always set on replies from {@link RpcErrorCode.to_error}.
		 */
		public string domain { get; set; default = ""; }
		/**
		 * Thrown {@link GLib.Error} code (e.g. {@link GLib.FileError.NOENT}).
		 * Not {@link code}.
		 */
		public int gerror_code { get; set; default = 0; }

		/**
		 * @param method optional RPC method (reserved; logging is on {@link Client})
		 * @param request_id optional request id (reserved)
		 */
		public static void rpc_register()
		{
			OLLMrpc.Bin.register("Error", typeof(Error));
		}

		/**
		 * @param code error number — pass {@link RpcErrorCode} constants
		 *   (e.g. {@link RpcErrorCode.INTERNAL_ERROR})
		 * @param message wire error message
		 * @param method optional RPC method (reserved; logging is on {@link Client})
		 * @param request_id optional request id (reserved)
		 */
		public Error(
			int code,
			string message,
			string method = "",
			int request_id = 0
		) {
			Object(code: code, message: message);
		}

		public unowned ParamSpec? find_property(string name)
		{
			return this.get_class().find_property(name);
		}

		/**
		 * Build a JSON-RPC parse error.
		 *
		 * @param message wire error message
		 */
		public Error.PARSE_ERROR(string message)
		{
			Object(code: (int) RpcErrorCode.PARSE_ERROR, message: message);
		}

		/**
		 * Build a JSON-RPC invalid request error.
		 *
		 * @param message wire error message
		 */
		public Error.INVALID_REQUEST(string message)
		{
			Object(code: (int) RpcErrorCode.INVALID_REQUEST, message: message);
		}

		/**
		 * Build a JSON-RPC method not found error.
		 *
		 * @param message wire error message
		 */
		public Error.METHOD_NOT_FOUND(string message)
		{
			Object(code: (int) RpcErrorCode.METHOD_NOT_FOUND, message: message);
		}

		/**
		 * Build a JSON-RPC invalid parameters error.
		 *
		 * @param message wire error message
		 */
		public Error.INVALID_PARAMS(string message)
		{
			Object(code: (int) RpcErrorCode.INVALID_PARAMS, message: message);
		}

		/**
		 * Build a JSON-RPC internal error.
		 *
		 * @param message wire error message
		 */
		public Error.INTERNAL_ERROR(string message)
		{
			Object(code: (int) RpcErrorCode.INTERNAL_ERROR, message: message);
		}

		/**
		 * Wrap a caught {@link GLib.Error} as an {@link RpcErrorCode.INTERNAL_ERROR} wire error.
		 *
		 * Copies {@link GLib.Error.message}, the domain quark string, and the GLib code.
		 *
		 * @param e caught {@link GLib.Error}
		 */
		public Error.from_glib(GLib.Error e)
		{
			Object(
				code: (int) RpcErrorCode.INTERNAL_ERROR,
				message: e.message,
				domain: e.domain.to_string(),
				gerror_code: e.code
			);
		}

		/**
		 * Build an RPC operation not implemented error.
		 *
		 * @param message wire error message
		 */
		public Error.NOT_IMPLEMENTED(string message)
		{
			Object(code: (int) RpcErrorCode.NOT_IMPLEMENTED, message: message);
		}

		/**
		 * Build an unregistered TLS client certificate error.
		 *
		 * @param message wire error message
		 */
		public Error.CERT_NOT_REGISTERED(string message)
		{
			Object(code: (int) RpcErrorCode.CERT_NOT_REGISTERED, message: message);
		}

		/**
		 * Build an RPC transport not connected error.
		 *
		 * @param message wire error message
		 */
		public Error.NOT_CONNECTED(string message)
		{
			Object(code: (int) RpcErrorCode.NOT_CONNECTED, message: message);
		}

		/**
		 * Build an RPC query returned too many results error.
		 *
		 * @param message wire error message
		 */
		public Error.TOO_MANY_RESULTS(string message)
		{
			Object(code: (int) RpcErrorCode.TOO_MANY_RESULTS, message: message);
		}
	}
}

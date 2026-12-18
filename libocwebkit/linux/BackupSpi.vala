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

/**
 * Page controls from WebDriver when AT-SPI has no document.
 *
 * Find Elements, then Get Computed Role and Get Computed Label.
 * Talks to a short-lived ''WebKitWebDriver'' on {@link inspector_port}.
 * Does not send ''evaluateJavaScriptFunction''.
 *
 * == Example ==
 *
 * {{{
 * var spi = new OLLMwebkit.BackupSpi();
 * spi.inspector_port = WebDriver.instance.inspector_port;
 * spi.browser_name = WebDriver.instance.browser_name;
 * var nodes = yield spi.read();
 * }}}
 */
public class OLLMwebkit.BackupSpi : GLib.Object
{
	/**
	 * Inspector the driver attaches to. Set from {@link WebDriver.inspector_port}
	 * before {@link read}.
	 */
	public uint16 inspector_port { get; set; default = 0; }

	/**
	 * ''browserName'' for the session. Must match WebKit ApplicationInfo.
	 */
	public string browser_name { get; set; default = "OLLMchat"; }

	private Soup.Session http;
	private GLib.Subprocess driver;
	private bool driver_up = false;
	private uint16 driver_port = 0;

	public BackupSpi()
	{
		base();
		this.http = new Soup.Session();
		this.http.set_timeout(120);
	}

	/**
	 * Visible controls as {@link A11yNode} rows.
	 *
	 * @return the node list
	 * @throws GLib.Error when the driver or the session fails
	 */
	public async Gee.ArrayList<A11yNode> read() throws GLib.Error
	{
		if (this.inspector_port == 0) {
			throw new GLib.IOError.FAILED("backup SPI: inspector port is not bound");
		}
		var driver_path = GLib.Environment.find_program_in_path("WebKitWebDriver");
		if (driver_path == null) {
			throw new GLib.IOError.FAILED("backup SPI: WebKitWebDriver is not installed");
		}
		var probe = new GLib.Socket(
			GLib.SocketFamily.IPV4, GLib.SocketType.STREAM, GLib.SocketProtocol.TCP
		);
		probe.bind(
			new GLib.InetSocketAddress(new GLib.InetAddress.loopback(GLib.SocketFamily.IPV4), 0),
			true
		);
		this.driver_port = ((GLib.InetSocketAddress) probe.get_local_address()).get_port();
		probe.close();
		string[] driver_argv = {};
		driver_argv += driver_path;
		driver_argv += "-t";
		driver_argv += "127.0.0.1:" + this.inspector_port.to_string();
		driver_argv += "-p";
		driver_argv += this.driver_port.to_string();
		this.driver = new GLib.Subprocess.newv(
			driver_argv, GLib.SubprocessFlags.STDOUT_SILENCE | GLib.SubprocessFlags.STDERR_SILENCE
		);
		this.driver_up = true;
		var nodes = new Gee.ArrayList<A11yNode>();
		try {
			yield this.wait_port();
		} catch (GLib.Error e) {
			if (this.driver_up) {
				this.driver.force_exit();
				this.driver_up = false;
			}
			throw e;
		}
		var browser = this.browser_name != "" ? this.browser_name : "OLLMchat";
		var match = new Json.Object();
		match.set_string_member("browserName", browser);
		var caps = new Json.Object();
		caps.set_object_member("alwaysMatch", match);
		var session_root = new Json.Object();
		session_root.set_object_member("capabilities", caps);
		Json.Object session_body;
		try {
			session_body = yield this.send("POST", "/session", session_root);
		} catch (GLib.Error e) {
			if (this.driver_up) {
				this.driver.force_exit();
				this.driver_up = false;
			}
			throw e;
		}
		var session_id = session_body.get_object_member("value").get_string_member("sessionId");
		var find = new Json.Object();
		find.set_string_member("using", "css selector");
		find.set_string_member("value", "a, button, input, textarea, select, [role]");
		Json.Object found;
		try {
			found = yield this.send("POST", "/session/" + session_id + "/elements", find);
		} catch (GLib.Error e) {
			if (this.driver_up) {
				this.driver.force_exit();
				this.driver_up = false;
			}
			throw e;
		}
		var elements = found.get_member("value").get_array();
		var next_press = 1;
		foreach (var element in elements.get_elements()) {
			if (element.get_node_type() != Json.NodeType.OBJECT) {
				continue;
			}
			var element_id = "";
			foreach (var key in element.get_object().get_members()) {
				if (!key.has_prefix("element-")) {
					continue;
				}
				element_id = element.get_object().get_string_member(key);
				break;
			}
			if (element_id == "") {
				continue;
			}
			var element_path = "/session/" + session_id + "/element/" + element_id;
			Json.Object shown_body;
			try {
				shown_body = yield this.send("GET", element_path + "/displayed", null);
			} catch (GLib.Error element_error) {
				continue;
			}
			if (!shown_body.get_boolean_member("value")) {
				continue;
			}
			Json.Object role_body;
			try {
				role_body = yield this.send("GET", element_path + "/computedrole", null);
			} catch (GLib.Error element_error) {
				continue;
			}
			Json.Object label_body;
			try {
				label_body = yield this.send("GET", element_path + "/computedlabel", null);
			} catch (GLib.Error element_error) {
				continue;
			}
			var label = label_body.get_string_member("value");
			if (label == "") {
				continue;
			}
			var raw = role_body.get_string_member("value");
			raw = raw.down().replace(" ", "").replace("-", "");
			var folded = raw == "pushbutton" ? "button" : raw;
			var node = new A11yNode() {
				display_role = folded,
				label = label,
				heading = folded == "heading"
			};
			switch (folded) {
				case "button":
				case "link":
				case "textbox":
				case "searchbox":
				case "combobox":
				case "checkbox":
				case "radio":
				case "switch":
				case "tab":
				case "menuitem":
				case "entry":
					node.pressable = true;
					node.press_id = next_press;
					next_press++;
					break;

				default:
					break;
			}
			nodes.add(node);
		}
		GLib.debug("backup SPI elements=%u nodes=%u", elements.get_length(), nodes.size);
		if (this.driver_up) {
			this.driver.force_exit();
			this.driver_up = false;
		}
		return nodes;
	}

	private async Json.Object send(string method, string path, Json.Object? body) throws GLib.Error
	{
		var msg = new Soup.Message(
			method, "http://127.0.0.1:" + this.driver_port.to_string() + path
		);
		if (body != null) {
			var node = new Json.Node(Json.NodeType.OBJECT);
			node.set_object(body);
			msg.set_request_body_from_bytes(
				"application/json", new GLib.Bytes(Json.to_string(node, false).data)
			);
		}
		var bytes = yield this.http.send_and_read_async(msg, GLib.Priority.DEFAULT, null);
		var parser = new Json.Parser();
		parser.load_from_data((string) bytes.get_data(), (ssize_t) bytes.get_size());
		var root = parser.get_root();
		if (root == null || root.get_node_type() != Json.NodeType.OBJECT) {
			throw new GLib.IOError.FAILED("backup SPI: " + method + " " + path + " is not JSON");
		}
		var reply = root.get_object();
		if (msg.status_code < 400) {
			return reply;
		}
		var detail = "HTTP " + msg.status_code.to_string();
		if (reply.has_member("value")
				&& reply.get_member("value").get_node_type() == Json.NodeType.OBJECT
				&& reply.get_object_member("value").has_member("message")) {
			detail = reply.get_object_member("value").get_string_member("message");
		}
		throw new GLib.IOError.FAILED("backup SPI: " + detail);
	}

	private async void wait_port() throws GLib.Error
	{
		var client = new GLib.SocketClient();
		for (var i = 0; i < 50; i++) {
			try {
				var conn = yield client.connect_to_host_async("127.0.0.1", this.driver_port, null);
				conn.close();
				return;
			} catch (GLib.Error connect_error) {
				GLib.Timeout.add(100, this.wait_port.callback);
				yield;
			}
		}
		throw new GLib.IOError.FAILED("backup SPI: WebKitWebDriver did not listen");
	}
}
#!/usr/bin/env python3
"""Read-only HTTP JSON bridge for tailscaled LocalAPI /localapi/v0/status."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import http.client
import json
import os
import socket
import sys

SOCKET_PATH = os.environ.get("TAILSCALE_SOCKET", "/run/tailscale/tailscaled.sock")
LISTEN_HOST = os.environ.get("LISTEN_HOST", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("LISTEN_PORT", "3003"))


class UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, socket_path: str, timeout: float = 2.0) -> None:
        super().__init__("local-tailscaled.sock", timeout=timeout)
        self.socket_path = socket_path

    def connect(self) -> None:
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        sock.connect(self.socket_path)
        self.sock = sock


def normalize_node(raw: dict, *, is_self: bool, backend_state: str) -> dict:
    ips = raw.get("TailscaleIPs") or []
    ipv4 = next((ip for ip in ips if ":" not in ip), ips[0] if ips else "")
    dns_name = (raw.get("DNSName") or "").rstrip(".")
    host_name = (raw.get("HostName") or "").strip()
    name = host_name or (dns_name.split(".")[0] if dns_name else ipv4)
    online = bool(raw.get("Online")) or (is_self and backend_state == "Running")
    cur_addr = raw.get("CurAddr") or ""
    relay = raw.get("Relay") or ""
    if is_self:
        connection = "local"
    elif not online:
        connection = "offline"
    elif cur_addr:
        connection = "direct"
    elif relay:
        connection = f"derp:{relay}"
    else:
        connection = "idle"
    tags = raw.get("Tags") or []
    routes = raw.get("PrimaryRoutes") or []
    return {
        "name": name,
        "dnsName": dns_name,
        "ip": ipv4,
        "os": raw.get("OS") or "",
        "online": online,
        "active": bool(raw.get("Active", False)),
        "self": is_self,
        "isRouter": bool(routes) or "tag:router" in tags,
        "exitNode": bool(raw.get("ExitNode", False)),
        "connection": connection,
        "lastSeen": raw.get("LastSeen") or "",
    }


def fetch_status() -> dict:
    conn = UnixHTTPConnection(SOCKET_PATH)
    try:
        conn.request(
            "GET",
            "/localapi/v0/status",
            headers={"Host": "local-tailscaled.sock"},
        )
        resp = conn.getresponse()
        body = resp.read()
        if resp.status != 200:
            raise RuntimeError(f"tailscaled returned HTTP {resp.status}")
        data = json.loads(body)
    finally:
        conn.close()

    backend_state = data.get("BackendState") or "Unknown"
    tailnet_info = data.get("CurrentTailnet") or {}
    magic_dns_suffix = (
        tailnet_info.get("MagicDNSSuffix") or data.get("MagicDNSSuffix") or ""
    ).rstrip(".")

    nodes = []
    if data.get("Self"):
        nodes.append(
            normalize_node(data["Self"], is_self=True, backend_state=backend_state)
        )
    for peer in (data.get("Peer") or {}).values():
        if peer.get("ShareeNode"):
            continue
        nodes.append(normalize_node(peer, is_self=False, backend_state=backend_state))

    nodes.sort(key=lambda n: (not n["online"], not n["self"], n["name"].lower()))
    online_count = sum(1 for n in nodes if n["online"])

    return {
        "available": backend_state == "Running",
        "backendState": backend_state,
        "magicDnsSuffix": magic_dns_suffix,
        "onlineCount": online_count,
        "totalCount": len(nodes),
        "error": "" if backend_state == "Running" else f"state: {backend_state}",
        "nodes": nodes,
    }


class StatusHandler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        if self.path == "/healthz":
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(b"ok\n")
            return

        if self.path != "/status":
            self.send_error(404)
            return

        try:
            payload = fetch_status()
        except Exception as exc:
            payload = {
                "available": False,
                "backendState": "Unavailable",
                "magicDnsSuffix": "",
                "onlineCount": 0,
                "totalCount": 0,
                "error": str(exc),
                "nodes": [],
            }

        encoded = json.dumps(payload).encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def log_message(self, format: str, *args: object) -> None:
        return


def main() -> int:
    server = ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), StatusHandler)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

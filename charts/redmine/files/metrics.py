"""Expose per-pod reachability and latency for the local Rails login page."""
from http.client import HTTPConnection, HTTPException
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import time


def measure(port=3000):
    start = time.monotonic()
    conn = HTTPConnection("127.0.0.1", port, timeout=4)
    try:
        conn.request("GET", "/login")
        success = int(200 <= conn.getresponse().status < 400)
    except (OSError, HTTPException):
        success = 0
    finally:
        conn.close()
    return ("# HELP redmine_http_up The login page returned HTTP 2xx or 3xx.\n"
            "# TYPE redmine_http_up gauge\n"
            f"redmine_http_up {success}\n"
            "# HELP redmine_http_duration_seconds Time to login response headers.\n"
            "# TYPE redmine_http_duration_seconds gauge\n"
            f"redmine_http_duration_seconds {time.monotonic() - start:.6f}\n").encode()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            return self.send_error(404)
        body = measure()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 9394), Handler).serve_forever()

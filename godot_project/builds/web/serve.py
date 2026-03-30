#!/usr/bin/env python3
"""Serve Godot web export with required cross-origin headers."""
import http.server
import sys

class GodotHTTPRequestHandler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Access-Control-Allow-Origin", "*")
        super().end_headers()

    def guess_type(self, path):
        if path.endswith(".wasm"):
            return "application/wasm"
        if path.endswith(".pck"):
            return "application/octet-stream"
        return super().guess_type(path)

port = int(sys.argv[1]) if len(sys.argv) > 1 else 8060
print(f"Serving on http://localhost:{port}")
http.server.HTTPServer(("", port), GodotHTTPRequestHandler).serve_forever()

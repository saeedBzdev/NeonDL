#!/usr/bin/env python3
"""Local test server with HTTP Range support, ETag and per-connection throttling.
usage: range_server.py <root> <port> [bytes_per_sec_per_conn]"""
import os
import sys
import time
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler

ROOT, PORT = sys.argv[1], int(sys.argv[2])
RATE = int(sys.argv[3]) if len(sys.argv) > 3 else 0


class H(SimpleHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def __init__(self, *a, **k):
        super().__init__(*a, directory=ROOT, **k)

    def log_message(self, *a):
        pass

    def do_GET(self):
        path = self.translate_path(self.path.split('?')[0])
        if not os.path.isfile(path):
            return super().do_GET()
        size = os.path.getsize(path)
        st = os.stat(path)
        etag = '"%x-%x"' % (int(st.st_mtime), size)
        rng = self.headers.get('Range')
        ifr = self.headers.get('If-Range')
        start, end, code = 0, size - 1, 200
        if rng and rng.startswith('bytes=') and (ifr is None or ifr == etag):
            a, b = rng[6:].split('-', 1)
            start = int(a) if a else size - int(b)
            end = int(b) if (a and b) else size - 1
            end = min(end, size - 1)
            code = 206
        self.send_response(code)
        if path.endswith('.m3u8'):
            ctype = 'application/vnd.apple.mpegurl'
        elif path.endswith('.html'):
            ctype = 'text/html; charset=utf-8'
        elif path.endswith('.css'):
            ctype = 'text/css'
        else:
            ctype = 'application/octet-stream'
        self.send_header('Content-Type', ctype)
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('ETag', etag)
        self.send_header('Content-Length', str(end - start + 1))
        if code == 206:
            self.send_header('Content-Range', 'bytes %d-%d/%d' % (start, end, size))
        self.end_headers()
        with open(path, 'rb') as f:
            f.seek(start)
            left = end - start + 1
            while left > 0:
                d = f.read(min(64 * 1024, left))
                if not d:
                    break
                try:
                    self.wfile.write(d)
                except Exception:
                    return
                left -= len(d)
                if RATE:
                    time.sleep(len(d) / RATE)


ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()

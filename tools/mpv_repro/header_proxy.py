"""Header-logging reverse proxy for the mpv repro.

mpv hits http://127.0.0.1:8760/p?u=<url-encoded real URL>; the proxy prints
the exact request headers mpv put on the wire, replays the same logical
request to the real CDN from a neutral TLS stack, and streams the answer
back. A refusal at mpv side can then be attributed: if the proxy logged full
headers AND the replay answered 206, mpv's own fetch was the odd one out; if
the logged headers were missing referer/user-agent, the mpv race is proven.

Run:  python header_proxy.py
"""
import http.client
import sys
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOP_HEADERS = {
    'connection', 'keep-alive', 'proxy-authenticate', 'proxy-authorization',
    'te', 'trailers', 'transfer-encoding', 'upgrade', 'host',
    'proxy-connection', 'content-length',
}

lock = threading.Lock()
counter = 0


def log(text):
    with lock:
        print(text, flush=True)


class Proxy(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, fmt, *args):  # silence the default chatter
        pass

    def do_GET(self):
        global counter
        with lock:
            counter += 1
            rid = counter
        parsed = urllib.parse.urlparse(self.path)
        query = urllib.parse.parse_qs(parsed.query)
        target = query.get('u', [''])[0]
        if not target.startswith('http'):
            self.send_error(400, 'missing u=')
            return
        host = urllib.parse.urlsplit(target).netloc

        headers = {k: v for k, v in self.headers.items() if k.lower() not in HOP_HEADERS}
        log(f'PROXY#{rid} -> CDN {target[:90]}…')
        for k, v in headers.items():
            log(f'PROXY#{rid} HDR {k}: {v}')

        try:
            conn = http.client.HTTPSConnection(host, timeout=20)
            conn.request('GET', target, headers=headers)
            response = conn.getresponse()
            body = response.read()
            log(f'PROXY#{rid} <- CDN {response.status} {len(body)}B')
            self.send_response(response.status)
            for k, v in response.getheaders():
                if k.lower() in HOP_HEADERS or k.lower() == 'content-length':
                    continue
                self.send_header(k, v)
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            conn.close()
        except OSError as error:
            log(f'PROXY#{rid} !! {error}')
            try:
                self.send_error(502, str(error))
            except OSError:
                pass


if __name__ == '__main__':
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8760
    server = ThreadingHTTPServer(('127.0.0.1', port), Proxy)
    log(f'header proxy on 127.0.0.1:{port}')
    server.serve_forever()

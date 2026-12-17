"""Loopback-only static candidate and synthetic weather fixture for browser CI."""
import argparse
import json
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


class Handler(SimpleHTTPRequestHandler):
    def do_POST(self):
        url = urlsplit(self.path)
        if url.path not in ('/__bt_weather_test', '/__bt_weather_redirect_target'):
            self.send_error(404)
            return
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 65536:
                raise ValueError('invalid length')
            body = json.loads(self.rfile.read(length))
            points = body['points']
            if not isinstance(points, list):
                raise ValueError('invalid points')
        except (ValueError, KeyError, TypeError):
            self.send_error(400)
            return
        if url.path == '/__bt_weather_test' and url.query == 'redirect=1':
            self.send_response(307)
            self.send_header('Location', '/__bt_weather_redirect_target')
            self.send_header('Content-Length', '0')
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            return
        payload = json.dumps({'source': 'BT synthetic', 'forecasts': [
            {'minC': 1, 'maxC': 2} for _ in points
        ]}).encode('utf-8')
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(payload)))
        self.send_header('Cache-Control', 'no-store')
        self.end_headers()
        self.wfile.write(payload)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--directory', required=True)
    args = parser.parse_args()
    with ThreadingHTTPServer(('127.0.0.1', 8765), partial(Handler, directory=args.directory)) as server:
        server.serve_forever()

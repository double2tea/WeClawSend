import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess
import threading
import unittest

BINARY = Path(os.environ.get('WECLAW_TEST_BINARY',
                  Path(__file__).resolve().parents[2] / '.build/debug/weclaw'))


class LocalApp(BaseHTTPRequestHandler):
    requests = []
    status = 200

    def handle_call(self):
        length = int(self.headers.get('Content-Length', '0'))
        body = json.loads(self.rfile.read(length)) if length else None
        self.requests.append((self.path, body))
        reply = json.dumps(
            {'ok': True, 'status': 'added_to_basket' if body and body['mode'] == 'basket' else 'sent'}
        ).encode()
        self.send_response(self.status)
        self.send_header('Content-Length', str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)

    do_GET = do_POST = handle_call

    def log_message(self, *_args):
        pass


class MCPTest(unittest.TestCase):
    def setUp(self):
        LocalApp.requests = []
        LocalApp.status = 200
        self.server = HTTPServer(('127.0.0.1', 0), LocalApp)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def run_session(self, *messages, protocol='2025-11-25'):
        request = [{'id': 1, 'method': 'initialize', 'params': {
            'protocolVersion': protocol, 'capabilities': {}, 'clientInfo': {'name': 'test', 'version': '1'}
        }}, {'method': 'notifications/initialized'}, *messages]
        raw = ''.join(json.dumps({'jsonrpc': '2.0', **item})+'\n' for item in request)
        result = subprocess.run(
            [str(BINARY), 'mcp'], input=raw, text=True, capture_output=True, timeout=10,
            env={**os.environ, 'WECLAW_CLI_PORT': str(self.server.server_port)}
        )
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stderr, '')
        return [json.loads(line) for line in result.stdout.splitlines()]

    @staticmethod
    def tool(n, name, **args):
        return {'id': n, 'method': 'tools/call', 'params': {'name': name, 'arguments': args}}

    def test_handshake_and_catalog(self):
        reply = self.run_session({'id': 2, 'method': 'tools/list'}, protocol='2025-06-18')
        self.assertEqual(len(reply), 2)
        self.assertEqual(reply[0]['result']['protocolVersion'], '2025-06-18')
        self.assertEqual(set(t['name'] for t in reply[1]['result']['tools']), {
            'weclaw_status', 'weclaw_inbox_list', 'weclaw_receive', 'weclaw_send'
        })

    def test_default_basket_and_explicit_direct(self):
        response = self.run_session(
            self.tool(2, 'weclaw_send', file_path='/tmp/中文 take.mov'),
            self.tool(3, 'weclaw_send', file_path='/tmp/中文 take.mov', mode='direct')
        )
        self.assertFalse(response[1]['result']['isError'])
        self.assertFalse(response[2]['result']['isError'])
        self.assertEqual(LocalApp.requests, [
            ('/mcp/send', {'file_path': '/tmp/中文 take.mov', 'mode': 'basket'}),
            ('/mcp/send', {'file_path': '/tmp/中文 take.mov', 'mode': 'direct'})
        ])

    def test_invalid_input_and_old_app_never_send(self):
        LocalApp.status = 404
        response = self.run_session(
            self.tool(2, 'weclaw_send', file_path='relative.mov'),
            self.tool(3, 'weclaw_send', file_path='/tmp/movie.mov'),
            self.tool(4, 'weclaw_receive', id='../../credentials.json'),
            self.tool(5, 'weclaw_inbox_list', limit=101)
        )
        self.assertTrue(all(reply['result']['isError'] for reply in response[1:]))
        self.assertEqual(LocalApp.requests, [('/mcp/send', {
            'file_path': '/tmp/movie.mov', 'mode': 'basket'
        })])

    def test_ambiguous_send_is_not_retried(self):
        LocalApp.status = 503
        response = self.run_session(self.tool(2, 'weclaw_send', file_path='/tmp/movie.mov', mode='direct'))
        self.assertTrue(response[1]['result']['isError'])
        msg = json.loads(response[1]['result']['content'][0]['text'])['error']
        self.assertIn('不要重复', msg)
        self.assertEqual(len(LocalApp.requests), 1)


if __name__ == '__main__':
    unittest.main()

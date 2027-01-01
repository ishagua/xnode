import http.server,json
class H(http.server.BaseHTTPRequestHandler):
 def do_GET(self):
  d=dict(protocol="shadowsocks",server_port=18080,listen_ip="127.0.0.1",cipher="aes-128-gcm",base_config=dict(push_interval=60,pull_interval=60)) if 'config' in self.path else dict(users=[dict(id=1,uuid="12345678-1234-1234-1234-123456789abc")])
  self.send_response(200);self.send_header("Content-Type","application/json");self.end_headers();self.wfile.write(json.dumps(d).encode())
 do_POST=do_GET
http.server.HTTPServer(('127.0.0.1',19091),H).serve_forever()

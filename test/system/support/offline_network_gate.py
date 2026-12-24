import socketserver, socket, threading, http.server, os
state = {'offline': False}
class Control(http.server.BaseHTTPRequestHandler):
 def do_GET(self):
  state['offline'] = self.path == '/offline'
  self.send_response(200); self.end_headers(); self.wfile.write(b'ok')
 def log_message(self, *args): pass
class Proxy(socketserver.BaseRequestHandler):
 def handle(self):
  if state['offline']: return
  try: remote = socket.create_connection((os.environ['PWA_APP_IP'], 9887), timeout=5)
  except OSError: return
  remote.settimeout(None)
  def copy(a,b):
   try:
    while data := a.recv(65536):
     if state['offline']: break
     b.sendall(data)
   except OSError: pass
   try: b.shutdown(socket.SHUT_WR)
   except OSError: pass
  threading.Thread(target=copy,args=(self.request,remote),daemon=True).start(); copy(remote,self.request); remote.close()
class TCP(socketserver.ThreadingTCPServer): allow_reuse_address=True; daemon_threads=True
threading.Thread(target=lambda: http.server.ThreadingHTTPServer((os.environ.get('PWA_GATE_BIND', '127.0.0.1'),9888),Control).serve_forever(), daemon=True).start()
TCP(('127.0.0.1',9887),Proxy).serve_forever()

"""Puente local para ChromeDriver directo: implementa la subida de archivos de Selenium Grid.
Uso: python3 test/system/support/chromedriver_file_bridge.py IP_DOCKER_GATEWAY
ChromeDriver debe escuchar sólo en 127.0.0.1:4445. Los archivos se conservan hasta cerrar el puente.
"""
import base64
import http.client
import io
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
import tempfile
import zipfile

with tempfile.TemporaryDirectory(prefix="rutahoy-selenium-files-") as directory:
    class Bridge(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass

        def request(self):
            body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            if self.command == "POST" and self.path.endswith("/se/file"):
                try:
                    archive = zipfile.ZipFile(io.BytesIO(base64.b64decode(json.loads(body)["file"], validate=True)))
                    entries = archive.infolist()
                    if len(entries) != 1 or entries[0].file_size > 20 * 1024 * 1024:
                        raise ValueError("Archivo inválido")
                    target_dir = Path(tempfile.mkdtemp(dir=directory))
                    target = target_dir / Path(entries[0].filename).name
                    target.write_bytes(archive.read(entries[0]))
                    response = json.dumps({"value": str(target)}).encode()
                    status = 200
                except (ValueError, KeyError, zipfile.BadZipFile) as error:
                    status = 400
                    response = json.dumps({"value": {"error": "invalid argument", "message": str(error)}}).encode()
            else:
                upstream = http.client.HTTPConnection("127.0.0.1", 4445, timeout=180)
                upstream.request(self.command, self.path, body, {"Content-Type": "application/json"})
                result = upstream.getresponse()
                status, response = result.status, result.read()
                upstream.close()
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)

        do_POST = request
        do_GET = request
        do_DELETE = request

    try:
        ThreadingHTTPServer((sys.argv[1], 4444), Bridge).serve_forever()
    except KeyboardInterrupt:
        pass

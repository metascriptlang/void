# python -m http.server for one directory, with a listen backlog of 128. The default backlog of 5 resets
# connections when a page fetches its assets in one burst on a loaded host, and the page reports "Failed to fetch".
#
#   python scripts/serveDir.py <port> <dir>
import functools
import http.server
import sys


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 128


handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[2])
Server(("", int(sys.argv[1])), handler).serve_forever()

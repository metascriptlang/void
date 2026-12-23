# python -m http.server for one directory, with a listen backlog of 128. The default backlog of 5 resets
# connections when a page fetches its assets in one burst on a loaded host, and the page reports "Failed to fetch".
#
# It takes a free port and writes it into <port file>, so two runs on one host never read each other's pages.
#
#   python scripts/serveDir.py <dir> <port file>
import functools
import http.server
import sys


class Server(http.server.ThreadingHTTPServer):
    request_queue_size = 128


handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1])
server = Server(("", 0), handler)
with open(sys.argv[2], "w") as told:
    told.write(str(server.server_port))
server.serve_forever()

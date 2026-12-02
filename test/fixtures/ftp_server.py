# Local FTP server for test/ftp_test.dart (needs pyftpdlib).
# usage: ftp_server.py <root_dir> [--no-rest] [--max-per-ip N]
# Prints "PORT <n>" once listening.
import sys
from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.handlers import FTPHandler
from pyftpdlib.servers import FTPServer

root = sys.argv[1]
args = sys.argv[2:]
auth = DummyAuthorizer()
auth.add_user("user", "p@ss:word", root, perm="elr")
auth.add_anonymous(root)


class H(FTPHandler):
    authorizer = auth
    passive_ports = None
    # Advertise a bogus private address in PASV replies: the client must use
    # the control connection's peer instead (NAT-misconfigured servers).
    masquerade_address = "10.255.255.1"


if "--no-rest" in args:
    def ftp_REST(self, line):
        self.respond("502 Command not implemented.")
    H.ftp_REST = ftp_REST
    H.proto_cmds = dict(FTPHandler.proto_cmds)

if "--max-per-ip" in args:
    H.max_cons_per_ip = int(args[args.index("--max-per-ip") + 1])

srv = FTPServer(("127.0.0.1", 0), H)
print("PORT %d" % srv.address[1], flush=True)
srv.serve_forever(handle_exit=True)

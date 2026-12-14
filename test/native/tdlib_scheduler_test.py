"""Exercise TDLib client isolation and shutdown without credentials or network.

Run with Python 3 and a native tdjson path. On macOS also check the process
thread budget. No client progresses beyond waiting for TDLib parameters.
"""

import ctypes
import itertools
import json
import os
import subprocess
import sys
import time
import unittest
from pathlib import Path


def threads():
    if sys.platform == "darwin":
        output = subprocess.check_output(["ps", "-M", "-p", str(os.getpid())])
        return len(output.splitlines()) - 1
    if sys.platform.startswith("linux"):
        return len(os.listdir("/proc/self/task"))
    return None


class ClientPoolTest(unittest.TestCase):
    def setUp(self):
        self.td = ctypes.CDLL(str(Path(sys.argv[1]).resolve(strict=True)))
        self.td.td_execute.restype = ctypes.c_char_p
        self.td.td_execute.argtypes = [ctypes.c_char_p]
        self.td.td_create_client_id.restype = ctypes.c_int
        self.td.td_create_client_id.argtypes = []
        self.td.td_receive.restype = ctypes.c_char_p
        self.td.td_receive.argtypes = [ctypes.c_double]
        self.td.td_send.argtypes = [ctypes.c_int, ctypes.c_char_p]
        self.td.td_send.restype = None
        self.td.td_execute(b'{"@type":"setLogVerbosityLevel","new_verbosity_level":0}')
        self.serial = itertools.count()

    def receive(self):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            raw = self.td.td_receive(0.25)
            if raw:
                yield json.loads(raw)
        self.fail("TDLib did not deliver all expected responses")

    def round_trip(self, clients, count):
        pending = {}
        for _ in range(count):
            for client in clients:
                serial = next(self.serial)
                pending[serial] = client
                self.td.td_send(client, json.dumps({
                    "@type": "getAuthorizationState", "@extra": serial
                }).encode())
        for response in self.receive():
            if "@extra" not in response:
                continue
            self.assertEqual(response["@type"], "authorizationStateWaitTdlibParameters")
            self.assertEqual(response["@client_id"], pending.pop(response["@extra"]))
            if not pending:
                return

    def close(self, clients):
        remaining = set(clients)
        for client in clients:
            self.td.td_send(client, b'{"@type":"close"}')
        for response in self.receive():
            state = response.get("authorization_state", {}).get("@type")
            if state == "authorizationStateClosed":
                remaining.remove(response["@client_id"])
                if not remaining:
                    return

    def test_shared_scheduler(self):
        baseline = threads()
        for _ in range(2):
            clients = []
            for n in (1, 3, 6):
                clients.extend(self.td.td_create_client_id() for _ in range(n - len(clients)))
                self.assertEqual(len(set(clients)), n)
                self.round_trip(clients, 200)
                current = threads()
                print(f"clients={n} threads={current}")
                if baseline is not None:
                    self.assertLessEqual(current - baseline, 4)
            self.close(clients[::2])
            self.round_trip(clients[1::2], 20)
            self.close(clients[1::2])
            if baseline is not None:
                self.assertEqual(threads(), baseline)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: tdlib_scheduler_test.py <path to tdjson binary>")
    unittest.main(argv=sys.argv[:1])

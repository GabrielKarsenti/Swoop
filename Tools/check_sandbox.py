"""Negative access checks in the model worker sandbox. Creates no listener."""

import os
import socket
import sys
from pathlib import Path

import mlx.core as mx


def denied(label, action):
    try:
        action()
    except PermissionError:
        print("BLOCKED", label)
        return
    raise RuntimeError(f"Unexpected access to {label}")


def probe():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))


def check_send():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.connect(("127.0.0.1", 9))


denied("socket bind", probe)
denied("outbound UDP connect", check_send)
canary = Path(sys.argv[1])
denied("home file read", canary.read_bytes)
denied("write outside scratch", lambda: os.close(os.open(canary, os.O_WRONLY)))
assert mx.sum(mx.ones((8, 8))).item() == 64
print("PASS", mx.default_device())

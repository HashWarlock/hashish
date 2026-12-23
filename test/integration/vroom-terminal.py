"""Exercise the signed-in Linux CLI on a real PTY. Keep all screen bytes private."""
import fcntl
import os
import pty
import select
import struct
import subprocess
import sys
import termios
import time


def resize(fd, columns, rows):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))


def expect(fd, marker, stage, timeout=14):
    data = b""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline and len(data) < 131072:
        if not select.select([fd], [], [], 0.1)[0]:
            continue
        data += os.read(fd, 4096)
        if marker in data:
            return
    raise RuntimeError("Terminal did not reach " + stage)


def run(exit_key, status, locale, position):
    fd, keyboard = pty.openpty()
    resize(keyboard, 92, 14)
    modes = termios.tcgetattr(keyboard)
    cli, root, room = sys.argv[1:]
    child = subprocess.Popen([cli, "vroom", "tui", room, "--root", root],
                             stdin=keyboard, stdout=keyboard, stderr=subprocess.DEVNULL,
                             env={**os.environ, "HASHISH_VROOM_LOCALE": locale, "LC_ALL": "es_MX.UTF-8"})
    try:
        expect(fd, position, "initial view")
        if exit_key:
            os.write(fd, exit_key)
        else:
            os.write(fd, b"\x1b[A")
            expect(fd, b"Message 1 of 2", "up")
            os.write(fd, b"\r")
            expect(fd, b"user  /  Message 1", "detail")
            resize(keyboard, 24, 5)
            expect(fd, b"Resize to", "narrow screen")
            resize(keyboard, 90, 15)
            expect(fd, b"Message 1 of 2", "restored screen")
            os.write(fd, b"\x1b")
            expect(fd, b"Enter  Read", "list")
            os.write(fd, b"\x1b")
            expect(fd, b"Enter  Open", "directory")
            os.write(fd, b"\r")
            expect(fd, b"Message 2 of 2", "open")
            print("append", flush=True)
            expect(fd, b"Message 3 of 3", "live update")
            print("revoke", flush=True)
        if child.wait(timeout=15) != status:
            raise RuntimeError("Unexpected terminal exit")
        expect(fd, b"\x1b[?1049l", "restored buffer", 2)
        if termios.tcgetattr(keyboard) != modes:
            raise RuntimeError("Keyboard mode was not restored")
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()
        os.close(fd)
        os.close(keyboard)


run(b"q", 0, "fr-CA", b"Message 2 sur 2")
run(b"\x03", 130, "system", b"Mensaje 2 de 2")
run(None, 1, "en", b"Message 2 of 2")
print("closed", flush=True)

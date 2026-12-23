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
            expect(fd, b"Message 20 of 21", "up")
            os.write(fd, b"\x1b[5~")
            expect(fd, b"Message 10 of 21", "page up")
            os.write(fd, b"\x1b[5~")
            expect(fd, b"Message 1 of 21", "earlier page")
            os.write(fd, b"\r")
            expect(fd, b"user  /  Message 1", "detail")
            resize(keyboard, 24, 5)
            expect(fd, b"Resize to", "narrow screen")
            resize(keyboard, 90, 15)
            expect(fd, b"Message 1 of 21", "restored screen")
            os.write(fd, b"\x1b")
            expect(fd, b"Enter  Read", "list")
            os.write(fd, b"\x1b[6~")
            expect(fd, b"Message 12 of 21", "page down")
            os.write(fd, b"\x1b[D")
            expect(fd, b"Message 1 of 21", "left")
            os.write(fd, b"\x1b[C")
            expect(fd, b"Message 2 of 21", "right")
            os.write(fd, b"\x1b")
            expect(fd, b"Enter  Open", "directory")
            os.write(fd, b"\r")
            expect(fd, b"Message 21 of 21", "open")
            print("append", flush=True)
            expect(fd, b"Message 22 of 22", "live update")
            os.write(fd, b"\x1b[D")
            expect(fd, b"Message 2 of 22", "pin before revoke")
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


run(b"q", 0, "fr-CA", b"Message 21 sur 21")
run(b"\x03", 130, "system", b"Mensaje 21 de 21")
run(None, 1, "en", b"Message 21 of 21")
print("closed", flush=True)

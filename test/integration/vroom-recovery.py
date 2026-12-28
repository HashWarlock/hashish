"""Check exact restoration of a foreground terminal on exit and cancellation."""
import os
import pty
import select
import subprocess
import sys
import termios
import time


def read_until(master, marker):
    data = b""
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline and len(data) < 8192:
        if select.select([master], [], [], 0.1)[0]:
            data += os.read(master, 1024)
            if marker in data:
                return data
    raise RuntimeError("Timed out waiting for terminal output")


def check(keys, expected):
    master, slave = pty.openpty()
    try:
        modes = termios.tcgetattr(slave)
        modes[6][termios.VMIN] = 3
        termios.tcsetattr(slave, termios.TCSANOW, modes)
        original = termios.tcgetattr(slave)
        with subprocess.Popen([sys.argv[1], "--console"], stdin=slave, stdout=slave,
                              stderr=subprocess.DEVNULL) as child:
            try:
                first = read_until(master, b"press Enter")
                assert b"Terminal connected" in first
                raw = termios.tcgetattr(slave)
                assert not raw[3] & (termios.ICANON | termios.ECHO | termios.ISIG)
                os.write(master, keys)
                output = read_until(master, b"\x1b[?1049l\x1b[0m")
                assert child.wait(timeout=12) == expected
                restored = termios.tcgetattr(slave)
                fields = ("iflag", "oflag", "cflag", "lflag", "ispeed", "ospeed", "cc")
                assert restored == original, {
                    name: (before, after) for name, before, after in zip(fields, original, restored)
                    if before != after
                }
                if expected == 0:
                    assert output.count(b"Review complete") == 1
                    assert b"Resized to 112 x 34" in output
                else:
                    assert b"Review complete" not in output
            finally:
                if child.poll() is None:
                    child.kill()
    finally:
        os.close(master)
        os.close(slave)


check(b"status\r", 0)
check(b"\x03", 1)
print("Restored exact console modes and display after reconnect and cancellation")

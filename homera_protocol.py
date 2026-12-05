"""HOMERA board UART protocol (shared by the live app, the simulator and the checker).

PC -> board   A5 5A 01 ctrl <16384 pixels>     frame   (ctrl bit7 = use ctrl bits
                                                         bit0 adapt, bit1 split, bit2 clear)
              A5 5A 02                         reset retina
              A5 5A 03                         ping
board -> PC   5A A5 81 frame ctrl_used th_on(2) th_off(2) n_on(2) n_off(2)
                    <2048 B ON bitmap> <2048 B OFF bitmap> xor      (4110 bytes)
              5A A5 82   image stored (demo mode)
              5A A5 83   reset done
              5A A5 84 'HOMERA' 0x80 0x01   pong
"""
import numpy as np

W = H = 128
NPIX = W * H
RESULT_LEN = 4110
HOST = 0x80


def frame_packet(img, adapt=1, split=1, clear=0, host=True):
    img = np.asarray(img, np.uint8).reshape(-1)
    assert img.size == NPIX
    ctrl = (HOST if host else 0) | (adapt & 1) | ((split & 1) << 1) | ((clear & 1) << 2)
    return bytes([0xA5, 0x5A, 0x01, ctrl]) + img.tobytes()


RESET_PACKET = bytes([0xA5, 0x5A, 0x02])
PING_PACKET = bytes([0xA5, 0x5A, 0x03])
PONG = bytes([0x5A, 0xA5, 0x84]) + b"HOMERA" + bytes([0x80, 0x01])


def encode_result(frame, ctrl_used, th_on, th_off, n_on, n_off, on_map, off_map):
    """Build a result packet exactly as the FPGA does (used by the simulator)."""
    body = bytes([frame & 0xFF, ctrl_used & 0xFF, th_on >> 8, th_on & 0xFF, th_off >> 8, th_off & 0xFF,
                  n_on >> 8, n_on & 0xFF, n_off >> 8, n_off & 0xFF])
    bits = np.packbits(np.asarray(on_map, np.uint8).reshape(-1), bitorder="little").tobytes() + \
        np.packbits(np.asarray(off_map, np.uint8).reshape(-1), bitorder="little").tobytes()
    x = 0
    for b in body + bits:
        x ^= b
    return bytes([0x5A, 0xA5, 0x81]) + body + bits + bytes([x])


def decode_result(pkt):
    """pkt: 4110 bytes starting with 5A A5 81 -> dict, or raises ValueError."""
    if len(pkt) != RESULT_LEN or pkt[:3] != b"\x5a\xa5\x81":
        raise ValueError("not a result packet")
    x = 0
    for b in pkt[3:-1]:
        x ^= b
    if x != pkt[-1]:
        raise ValueError(f"checksum error (got {pkt[-1]:02x}, computed {x:02x})")
    p = pkt
    on = np.unpackbits(np.frombuffer(p[13:13 + 2048], np.uint8), bitorder="little").reshape(H, W).astype(bool)
    off = np.unpackbits(np.frombuffer(p[2061:2061 + 2048], np.uint8), bitorder="little").reshape(H, W).astype(bool)
    return dict(frame=p[3], ctrl=p[4], adapt=p[4] & 1, split=(p[4] >> 1) & 1, clear=(p[4] >> 2) & 1,
                was_reset=(p[4] >> 6) & 1, host=(p[4] >> 7) & 1,
                th_on=(p[5] << 8) | p[6], th_off=(p[7] << 8) | p[8],
                n_on=(p[9] << 8) | p[10], n_off=(p[11] << 8) | p[12], on=on, off=off)


class PacketReader:
    """Splits a byte stream from the board into packets."""
    LEN = {0x81: RESULT_LEN, 0x82: 3, 0x83: 3, 0x84: 11}

    def __init__(self):
        self.buf = bytearray()

    def feed(self, data):
        self.buf += data
        out = []
        while True:
            i = self.buf.find(b"\x5a\xa5")
            if i < 0:
                self.buf = self.buf[-1:]
                return out
            if i > 0:
                del self.buf[:i]
            if len(self.buf) < 3:
                return out
            n = self.LEN.get(self.buf[2])
            if n is None:
                del self.buf[:2]
                continue
            if len(self.buf) < n:
                return out
            out.append(bytes(self.buf[:n]))
            del self.buf[:n]


# Retina parameters built into homera_board_top (same as the t128 golden test)
BOARD_PARAMS = dict(W=128, H=128, TH_FIX=40, TH_INIT=40, R_MIN=300, R_MAX=900)

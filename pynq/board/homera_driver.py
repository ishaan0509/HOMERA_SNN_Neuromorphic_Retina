"""HOMERA driver for PYNQ-Z2: talks to the homera overlay (homera.bit + homera.hwh).

    from homera_driver import HomeraFPGA
    h = HomeraFPGA()                       # loads the overlay
    r = h.frame(img)                       # img: 128x128 uint8 -> spikes + thresholds

Data path: DDR -> AXI DMA (MM2S) -> HOMERA retina -> AXI DMA (S2MM) -> DDR.
Control:   AXI4-Lite registers of homera_0 (see homera_axis.v).
"""
import time
import numpy as np

W = H = 128
NIN = W * H                  # pixels per frame
NOUT = (W - 2) * (H - 2)     # one result byte per interior pixel

# register map (homera_axis.v)
CTRL, FRAMES, TH, COUNTS, ID, VERSION, SIZE, BATCH = 0x00, 0x04, 0x08, 0x0C, 0x10, 0x14, 0x18, 0x1C


def unpack(out_bytes):
    """126x126 result bytes -> (on, off) boolean maps of 128x128 (border = 0)."""
    o = np.zeros((H, W), np.uint8)
    o[1:H - 1, 1:W - 1] = np.asarray(out_bytes, np.uint8).reshape(H - 2, W - 2)
    return (o & 2) > 0, (o & 1) > 0


class HomeraFPGA:
    def __init__(self, bitfile="homera.bit", max_batch=64):
        from pynq import Overlay, allocate
        self.ol = Overlay(bitfile)
        self.dma = self.ol.axi_dma_0
        self.ip = self.ol.homera_0
        self._allocate = allocate
        self.max_batch = max_batch
        self.inb = allocate(shape=(NIN,), dtype=np.uint8)
        self.outb = allocate(shape=(NOUT,), dtype=np.uint8)
        ident = self.ip.read(ID)
        if ident != 0x484F4D52:
            raise RuntimeError(f"homera_0 ID register reads {ident:#x}, expected 0x484f4d52")
        self.ip.write(BATCH, 1)
        self.reset()

    # ---------------- control ----------------
    def reset(self, adapt=1, split=1):
        """Retina back to its power-on state (next frame is an init frame)."""
        self.ip.write(CTRL, (1 << 31) | (adapt & 1) | ((split & 1) << 1))
        time.sleep(0.001)

    def set_mode(self, adapt=1, split=1, clear=0):
        self.ip.write(CTRL, (adapt & 1) | ((split & 1) << 1) | ((clear & 1) << 2))

    def status(self):
        th, cnt = self.ip.read(TH), self.ip.read(COUNTS)
        return dict(th_on=th & 0xFFF, th_off=(th >> 16) & 0xFFF,
                    n_on=cnt & 0x7FFF, n_off=(cnt >> 16) & 0x7FFF, frames=self.ip.read(FRAMES))

    # ---------------- one frame ----------------
    def frame(self, img, adapt=1, split=1, clear=0):
        """Process one 128x128 uint8 frame. Returns dict(on, off, th_on, th_off, n_on, n_off, frames)."""
        self.set_mode(adapt, split, clear)
        self.inb[:] = np.asarray(img, np.uint8).reshape(-1)
        self.dma.recvchannel.transfer(self.outb)       # start receiving first
        self.dma.sendchannel.transfer(self.inb)
        self.dma.sendchannel.wait()
        self.dma.recvchannel.wait()
        on, off = unpack(self.outb)
        r = self.status()
        r.update(on=on, off=off)
        return r

    # ---------------- many frames in one DMA transfer (speed test) ----------------
    def batch(self, frames, adapt=1, split=1):
        """frames: (N,128,128) uint8, N <= max_batch. Returns (N,126*126) result bytes."""
        n = len(frames)
        inb = self._allocate(shape=(n * NIN,), dtype=np.uint8)
        outb = self._allocate(shape=(n * NOUT,), dtype=np.uint8)
        inb[:] = np.asarray(frames, np.uint8).reshape(-1)
        self.set_mode(adapt, split, 0)
        self.ip.write(BATCH, n)                          # one TLAST after n frames
        try:
            self.dma.recvchannel.transfer(outb)
            self.dma.sendchannel.transfer(inb)
            self.dma.sendchannel.wait()
            self.dma.recvchannel.wait()
            res = np.array(outb).reshape(n, NOUT)
        finally:
            self.ip.write(BATCH, 1)
            inb.freebuffer(); outb.freebuffer()
        return res

    def close(self):
        self.inb.freebuffer(); self.outb.freebuffer()

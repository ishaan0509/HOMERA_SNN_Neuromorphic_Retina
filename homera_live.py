"""HOMERA Live - send images to the FPGA retina over USB-UART and watch the spikes.

    python homera_live.py

Needs:  pip install numpy pillow pyserial
Port list includes "SIMULATED BOARD": the bit-exact Python model answers exactly
like the FPGA, so the whole app can be tried without hardware.

Every frame the board returns is also computed by a software twin of the retina;
"bit-exact" means the board's spikes and thresholds equal the model's.
"""
import os
import queue
import threading
import time
import tkinter as tk
from tkinter import ttk, filedialog, messagebox

import numpy as np
from PIL import Image, ImageTk

from homera_model import Homera, Params
from homera_protocol import (BOARD_PARAMS, NPIX, PING_PACKET, PONG, RESET_PACKET, RESULT_LEN,
                             PacketReader, decode_result, encode_result, frame_packet)
import stimuli

ROOT = os.path.dirname(os.path.abspath(__file__))
SIM_PORT = "SIMULATED BOARD (no hardware)"
BAUDS = {"115200  (SW15:14 = 00)": 115200, "921600  (SW15:14 = 01)": 921600,
         "2000000 (SW15:14 = 10)": 2000000, "1000000 (SW15:14 = 11)": 1000000}
JIT = [(0, 0), (1, 0), (2, 1), (1, 2), (0, 1)]
PANEL = 300          # on-screen size of each 128x128 panel (pixels)


# ======================================================================
# Board links: real serial port, or a simulated board using the model
# ======================================================================
class SerialLink:
    def __init__(self, port, baud):
        import serial
        self.ser = serial.Serial(port, baud, timeout=0.05, write_timeout=10)
        self.ser.reset_input_buffer()
        self.baud = baud

    def write(self, data):
        self.ser.write(data)

    def read(self):
        n = self.ser.in_waiting
        return self.ser.read(n if n else 1)

    def close(self):
        self.ser.close()


class SimLink:
    """Behaves like the FPGA board in PC mode (SW2 = 0) with SW0 = SW1 = 1."""
    def __init__(self):
        self.out = bytearray()
        self.inbuf = bytearray()
        self.baud = 0
        self._reset()

    def _reset(self):
        self.model = Homera(Params(**BOARD_PARAMS), 1)
        self.frame = 0
        self.rst_seen = 1

    def write(self, data):
        self.inbuf += data
        while True:
            i = self.inbuf.find(b"\xa5\x5a")
            if i < 0 or len(self.inbuf) < i + 3:
                return
            del self.inbuf[:i]
            cmd = self.inbuf[2]
            if cmd == 0x02:
                del self.inbuf[:3]; self._reset(); self.out += b"\x5a\xa5\x83"
            elif cmd == 0x03:
                del self.inbuf[:3]; self.out += PONG
            elif cmd == 0x01:
                if len(self.inbuf) < 4 + NPIX:
                    return
                ctrl = self.inbuf[3]
                img = np.frombuffer(bytes(self.inbuf[4:4 + NPIX]), np.uint8).reshape(1, 128, 128)
                del self.inbuf[:4 + NPIX]
                host = ctrl >> 7
                a, s, c = (ctrl & 1, (ctrl >> 1) & 1, (ctrl >> 2) & 1) if host else (1, 1, 0)
                r = self.model.step(img, adapt=a, split=s, clear=c)
                cu = (host << 7) | (self.rst_seen << 6) | (c << 2) | (s << 1) | a
                self.rst_seen = 0
                self.out += encode_result(self.frame, cu, int(r["th_on"][0]), int(r["th_off"][0]),
                                          int(r["n_on"][0]), int(r["n_off"][0]), r["on"][0], r["off"][0])
                self.frame = (self.frame + 1) & 0xFF
            else:
                del self.inbuf[:2]

    def read(self):
        time.sleep(0.002)
        d, self.out = bytes(self.out), bytearray()
        return d

    def close(self):
        pass


# ======================================================================
# Worker thread: talks to the board, runs the software twin
# ======================================================================
class Worker(threading.Thread):
    def __init__(self, app):
        super().__init__(daemon=True)
        self.app, self.cmds, self.link = app, queue.Queue(), None
        self.reader = PacketReader()
        self.twin = Homera(Params(**BOARD_PARAMS), 1)
        self.streaming = False
        self.start()

    def post(self, *cmd):
        self.cmds.put(cmd)

    def ui(self, kind, data=None):
        self.app.q.put((kind, data))

    def wait_packet(self, code, timeout):
        t0 = time.time()
        while time.time() - t0 < timeout:
            for p in self.reader.feed(self.link.read()):
                if p[2] == code:
                    return p
        return None

    def frame_timeout(self):
        b = self.link.baud or 10_000_000
        return (NPIX + RESULT_LEN) * 10 / b + 2.0

    def exchange(self, img, adapt, split, clear, host):
        self.link.write(frame_packet(img, adapt, split, clear, host))
        p = self.wait_packet(0x81, self.frame_timeout())
        if p is None:
            raise TimeoutError("no reply from the board (check COM port, baud switches SW15:14, SW2 = 0)")
        r = decode_result(p)
        if r["was_reset"]:
            self.twin = Homera(Params(**BOARD_PARAMS), 1)
        t = self.twin.step(img.reshape(1, 128, 128), adapt=r["adapt"], split=r["split"], clear=r["clear"])
        r["match"] = bool(np.array_equal(t["on"][0], r["on"]) and np.array_equal(t["off"][0], r["off"]) and
                          t["th_on"][0] == r["th_on"] and t["th_off"][0] == r["th_off"])
        r["twin_on"], r["twin_off"] = t["on"][0], t["off"][0]
        return r

    def run(self):
        while True:
            try:
                cmd = self.cmds.get(timeout=0.01)
            except queue.Empty:
                cmd = None
            try:
                if cmd:
                    self.handle(cmd)
                if self.streaming and self.link:
                    img, sw = self.app.next_frame()
                    t0 = time.time()
                    r = self.exchange(img, *sw)
                    r["img"], r["dt"] = img, time.time() - t0
                    self.ui("frame", r)
            except Exception as e:          # report and stop streaming
                self.streaming = False
                self.ui("error", str(e))

    def handle(self, cmd):
        k = cmd[0]
        if k == "connect":
            if self.link:
                self.link.close()
            self.link = SimLink() if cmd[1] == SIM_PORT else SerialLink(cmd[1], cmd[2])
            self.reader = PacketReader()
            self.ui("log", f"Opened {cmd[1]} at {cmd[2]} baud" if cmd[1] != SIM_PORT else "Simulated board ready")
            self.link.write(PING_PACKET)
            p = self.wait_packet(0x84, 2.0)
            self.ui("connected", p == PONG)
        elif k == "disconnect":
            self.streaming = False
            if self.link:
                self.link.close()
            self.link = None
            self.ui("log", "Disconnected")
        elif not self.link:
            self.ui("error", "Not connected")
        elif k == "ping":
            self.link.write(PING_PACKET)
            p = self.wait_packet(0x84, 2.0)
            self.ui("log", "Ping: HOMERA answered" if p == PONG else "Ping: no answer")
        elif k == "reset":
            self.link.write(RESET_PACKET)
            p = self.wait_packet(0x83, 2.0)
            self.ui("log", "Retina reset" if p else "Reset: no answer")
        elif k == "stream":
            self.streaming = cmd[1]
        elif k == "single":
            img, sw = self.app.next_frame()
            r = self.exchange(img, *sw)
            r["img"], r["dt"] = img, 0
            self.ui("frame", r)
        elif k == "upload":
            self.link.write(frame_packet(cmd[1], 1, 1, 0, True))
            p = self.wait_packet(0x82, self.frame_timeout())
            self.ui("log", "Image stored on the board (demo mode)" if p else
                    "Upload: no 'stored' reply - is SW2 (demo mode) ON?")
        elif k == "golden":
            self.golden()

    def golden(self):
        """Send the 40-frame t128 golden video and compare with expected.txt."""
        from check_board import load_expected
        d = os.path.join(ROOT, "sim_data", "t128")
        px = np.array([int(l, 16) for l in open(os.path.join(d, "input.hex"))], np.uint8).reshape(-1, 128, 128)
        ctrl = [int(l, 16) for l in open(os.path.join(d, "ctrl.hex"))]
        exp = load_expected(os.path.join(d, "expected.txt"))
        self.streaming = False
        self.link.write(RESET_PACKET)
        if not self.wait_packet(0x83, 2.0):
            self.ui("golden", (-1, "no reset reply")); return
        fails = 0
        for f in range(len(px)):
            c = ctrl[f]
            r = self.exchange(px[f], c & 1, (c >> 1) & 1, (c >> 2) & 1, True)
            e = exp[f]
            ok = (r["th_on"] == e["th_on"] and r["th_off"] == e["th_off"] and r["n_on"] == e["n_on"] and
                  r["n_off"] == e["n_off"] and np.array_equal(r["on"], e["on"]) and np.array_equal(r["off"], e["off"]))
            fails += not ok
            r["img"], r["dt"] = px[f], 0
            self.ui("frame", r)
            self.ui("golden", (f + 1, f"frame {f}: {'PASS' if ok else 'FAIL'}"))
        self.ui("golden", (len(px), "DONE", fails))


# ======================================================================
# GUI
# ======================================================================
class App:
    def __init__(self, root):
        self.root, self.q = root, queue.Queue()
        root.title("HOMERA Live - FPGA retina over UART")
        root.geometry("1420x840")
        self.scene = stimuli.cat_image(128)
        self.jit_i = 0
        self.hist = []
        self.n_frames = self.n_match = 0
        self.sw_lock = threading.Lock()
        self._build()
        self.worker = Worker(self)
        self.refresh_ports()
        self.show_scene()
        root.after(30, self.poll)

    # ---------------- layout ----------------
    def _build(self):
        L = ttk.Frame(self.root, padding=6); L.pack(side="left", fill="y")
        R = ttk.Frame(self.root, padding=6); R.pack(side="left", fill="both", expand=True)

        c = ttk.LabelFrame(L, text="1. Connection", padding=6); c.pack(fill="x", pady=3)
        self.port = ttk.Combobox(c, width=34, state="readonly"); self.port.pack(fill="x")
        f = ttk.Frame(c); f.pack(fill="x", pady=2)
        ttk.Button(f, text="Refresh ports", command=self.refresh_ports).pack(side="left")
        self.baud = ttk.Combobox(c, values=list(BAUDS), width=34, state="readonly"); self.baud.current(0)
        self.baud.pack(fill="x", pady=2)
        f = ttk.Frame(c); f.pack(fill="x")
        ttk.Button(f, text="Connect", command=self.connect).pack(side="left")
        ttk.Button(f, text="Disconnect", command=lambda: self.worker.post("disconnect")).pack(side="left")
        ttk.Button(f, text="Ping", command=lambda: self.worker.post("ping")).pack(side="left")
        self.status = ttk.Label(c, text="Not connected", foreground="gray"); self.status.pack(anchor="w")

        s = ttk.LabelFrame(L, text="2. Image", padding=6); s.pack(fill="x", pady=3)
        f = ttk.Frame(s); f.pack(fill="x")
        ttk.Button(f, text="Cat", command=self.use_cat).pack(side="left")
        ttk.Button(f, text="MNIST digit", command=self.use_digit).pack(side="left")
        ttk.Button(f, text="Shapes", command=self.use_shapes).pack(side="left")
        ttk.Button(f, text="Open file...", command=self.open_image).pack(side="left")

        v = ttk.LabelFrame(L, text="3. Viewing conditions (done on the PC)", padding=6); v.pack(fill="x", pady=3)
        self.jitter = tk.BooleanVar(value=True)
        ttk.Checkbutton(v, text="Jitter (eye microsaccades) - needed for spikes", variable=self.jitter).pack(anchor="w")
        self.bright = tk.DoubleVar(value=100); self.contrast = tk.DoubleVar(value=100); self.noise = tk.DoubleVar(value=4)
        for txt, var, lo, hi in [("Brightness %", self.bright, 5, 100), ("Contrast %", self.contrast, 10, 100),
                                 ("Noise sigma", self.noise, 0, 40)]:
            g = ttk.Frame(v); g.pack(fill="x")
            ttk.Label(g, text=txt, width=12).pack(side="left")
            lab = ttk.Label(g, width=4)
            ttk.Scale(g, from_=lo, to=hi, variable=var).pack(side="left", fill="x", expand=True)
            var.trace_add("write", lambda *a, l=lab, vv=var: l.config(text=f"{vv.get():.0f}"))
            lab.config(text=f"{var.get():.0f}"); lab.pack(side="left")
        f = ttk.Frame(v); f.pack(fill="x", pady=2)
        for name, b, c_, n in [("Normal", 100, 100, 4), ("Dim", 30, 100, 4), ("Low contrast", 100, 35, 4),
                               ("Noisy", 100, 100, 20), ("Dim+noisy", 40, 100, 12)]:
            ttk.Button(f, text=name, width=11 if len(name) > 6 else 7,
                       command=lambda b=b, c_=c_, n=n: self.preset(b, c_, n)).pack(side="left")

        t = ttk.LabelFrame(L, text="4. Retina switches", padding=6); t.pack(fill="x", pady=3)
        self.adapt = tk.BooleanVar(value=True); self.split = tk.BooleanVar(value=True)
        self.use_sw = tk.BooleanVar(value=False)
        ttk.Checkbutton(t, text="Adapt (self-regulation, HOMERA)", variable=self.adapt).pack(anchor="w")
        ttk.Checkbutton(t, text="Split ON/OFF thresholds", variable=self.split).pack(anchor="w")
        ttk.Checkbutton(t, text="Use the board's SW0/SW1 instead", variable=self.use_sw).pack(anchor="w")
        f = ttk.Frame(t); f.pack(fill="x")
        ttk.Button(f, text="Clear state (next frame)", command=self.request_clear).pack(side="left")
        ttk.Button(f, text="Reset retina", command=lambda: self.worker.post("reset")).pack(side="left")

        r = ttk.LabelFrame(L, text="5. Run", padding=6); r.pack(fill="x", pady=3)
        f = ttk.Frame(r); f.pack(fill="x")
        ttk.Button(f, text="Start live", command=lambda: self.worker.post("stream", True)).pack(side="left")
        ttk.Button(f, text="Stop", command=lambda: self.worker.post("stream", False)).pack(side="left")
        ttk.Button(f, text="One frame", command=lambda: self.worker.post("single")).pack(side="left")
        ttk.Button(r, text="Upload image for on-board demo (SW2 = 1)", command=self.upload).pack(fill="x", pady=2)

        g = ttk.LabelFrame(L, text="6. Verify the board (golden test)", padding=6); g.pack(fill="x", pady=3)
        ttk.Button(g, text="Run 40-frame golden test", command=lambda: self.worker.post("golden")).pack(fill="x")
        self.gprog = ttk.Progressbar(g, maximum=40); self.gprog.pack(fill="x", pady=2)
        self.glabel = ttk.Label(g, text="Compares every spike with the Python model"); self.glabel.pack(anchor="w")

        # right side: images
        top = ttk.Frame(R); top.pack(fill="x")
        self.cv = {}
        for key, title in [("in", "Input sent to the FPGA"), ("board", "FPGA spikes (green ON, red OFF)"),
                           ("twin", "Software twin (expected)")]:
            fr = ttk.Frame(top); fr.pack(side="left", padx=4)
            ttk.Label(fr, text=title, font=("Segoe UI", 10, "bold")).pack()
            cv = tk.Label(fr, bg="black", width=PANEL, height=PANEL); cv.pack()
            self.cv[key] = cv
        self.info = ttk.Label(R, text="", font=("Consolas", 11)); self.info.pack(anchor="w", pady=4)
        self.plot = tk.Canvas(R, height=210, bg="white"); self.plot.pack(fill="x")
        self.log = tk.Text(R, height=9, font=("Consolas", 9)); self.log.pack(fill="both", expand=True, pady=4)
        self.clear_flag = False

    # ---------------- actions ----------------
    def refresh_ports(self):
        ports = []
        try:
            from serial.tools import list_ports
            ports = [p.device + "  " + (p.description or "") for p in list_ports.comports()]
        except Exception as e:
            self.say(f"pyserial not available ({e}); only the simulated board works")
        self.port["values"] = ports + [SIM_PORT]
        self.port.current(0)

    def connect(self):
        p = self.port.get()
        port = SIM_PORT if p == SIM_PORT else p.split()[0]
        self.worker.post("connect", port, BAUDS[self.baud.get()])

    def preset(self, b, c, n):
        self.bright.set(b); self.contrast.set(c); self.noise.set(n)

    def request_clear(self):
        self.clear_flag = True

    def use_cat(self):
        self.scene = stimuli.cat_image(128); self.show_scene()

    def use_digit(self):
        z = np.load(os.path.join(ROOT, "data", "mnist.npz"))
        d = z["xt"][np.random.randint(len(z["xt"]))].astype(float) / 255
        big = np.array(Image.fromarray((d * 255).astype(np.uint8)).resize((112, 112), Image.BILINEAR)) / 255.0
        s = np.zeros((136, 136)); s[12:124, 12:124] = big
        self.scene = s; self.show_scene()

    def use_shapes(self):
        yy, xx = np.mgrid[0:136, 0:136]
        s = np.zeros((136, 136))
        s[((xx - 45) ** 2 + (yy - 45) ** 2) < 25 ** 2] = 1
        s[80:120, 70:125] = 0.7
        s[20:60, 90:100] = 0.5
        self.scene = s; self.show_scene()

    def open_image(self):
        f = filedialog.askopenfilename(filetypes=[("Images", "*.png *.jpg *.jpeg *.bmp *.gif *.tif")])
        if not f:
            return
        im = Image.open(f).convert("L")
        w, h = im.size; m = min(w, h)
        im = im.crop(((w - m) // 2, (h - m) // 2, (w - m) // 2 + m, (h - m) // 2 + m)).resize((136, 136), Image.LANCZOS)
        a = np.asarray(im, float)
        self.scene = (a - a.min()) / max(a.max() - a.min(), 1e-6)
        self.show_scene()

    def upload(self):
        img, _ = self.next_frame()
        self.worker.post("upload", img)

    def next_frame(self):
        """Called from the worker: render the next frame and the switch settings."""
        dx, dy = JIT[self.jit_i % len(JIT)] if self.jitter.get() else (0, 0)
        self.jit_i += 1
        crop = self.scene[4 + dy:4 + dy + 128, 4 + dx:4 + dx + 128][None]
        rng = np.random.default_rng()
        img = stimuli.render(crop, self.bright.get() / 100, self.contrast.get() / 100, self.noise.get(), rng)[0]
        clear = self.clear_flag; self.clear_flag = False
        return img, (int(self.adapt.get()), int(self.split.get()), int(clear), not self.use_sw.get())

    def show_scene(self):
        crop = self.scene[4:132, 4:132][None]
        img = stimuli.render(crop, 1, 1, 0, np.random.default_rng())[0]
        self.put(self.cv["in"], img)

    # ---------------- drawing ----------------
    def put(self, label, arr):
        if arr.ndim == 2:
            im = Image.fromarray(arr.astype(np.uint8), "L")
        else:
            im = Image.fromarray(arr.astype(np.uint8), "RGB")
        im = im.resize((PANEL, PANEL), Image.NEAREST)
        ph = ImageTk.PhotoImage(im)
        label.configure(image=ph, width=PANEL, height=PANEL); label.image = ph

    @staticmethod
    def spikes_rgb(on, off):
        rgb = np.full((128, 128, 3), 18, np.uint8)
        rgb[on] = (40, 255, 40); rgb[off] = (255, 50, 50); rgb[on & off] = (255, 255, 0)
        return rgb

    def say(self, s):
        self.log.insert("end", time.strftime("%H:%M:%S  ") + s + "\n"); self.log.see("end")

    def draw_plot(self):
        c = self.plot; c.delete("all")
        w = max(c.winfo_width(), 400); h = 210
        hist = self.hist[-120:]
        if not hist:
            return
        c.create_text(8, 8, anchor="nw", text="spikes / frame (log)  —  blue: ON+OFF", fill="#2a5db0")
        c.create_text(w - 8, 8, anchor="ne", text="thresholds — green th_on, red th_off", fill="#333")
        n = len(hist); xs = [10 + i * (w - 20) / max(n - 1, 1) for i in range(n)]
        def ys(vals, top, bot, vmax):
            return [bot - (bot - top) * min(v / vmax, 1) for v in vals]
        sp = [np.log10(1 + a["n_on"] + a["n_off"]) for a in hist]
        pts = ys(sp, 25, 105, 4.5)
        if n > 1:
            c.create_line(*sum(zip(xs, pts), ()), fill="#2a5db0", width=2)
            tmax = max(64, max(max(a["th_on"], a["th_off"]) for a in hist) * 1.2)
            c.create_line(*sum(zip(xs, ys([a["th_on"] for a in hist], 120, 200, tmax)), ()), fill="#20a020", width=2)
            c.create_line(*sum(zip(xs, ys([a["th_off"] for a in hist], 120, 200, tmax)), ()), fill="#d02020", width=2)
        for i, a in enumerate(hist):
            if not a["match"]:
                c.create_line(xs[i], 20, xs[i], 205, fill="#ff9900")

    # ---------------- events from the worker ----------------
    def poll(self):
        try:
            while True:
                kind, d = self.q.get_nowait()
                if kind == "log":
                    self.say(d)
                elif kind == "error":
                    self.say("ERROR: " + d)
                elif kind == "connected":
                    self.status.config(text="Connected - HOMERA answered" if d else "Port open but no answer to ping",
                                       foreground="green" if d else "red")
                    self.say("Board found (HOMERA)" if d else "No ping reply: check baud switches SW15:14 and the bitstream")
                elif kind == "frame":
                    self.n_frames += 1; self.n_match += d["match"]
                    self.hist.append(d)
                    self.put(self.cv["in"], d["img"])
                    self.put(self.cv["board"], self.spikes_rgb(d["on"], d["off"]))
                    self.put(self.cv["twin"], self.spikes_rgb(d["twin_on"], d["twin_off"]))
                    fps = 1 / d["dt"] if d["dt"] > 0 else 0
                    self.info.config(text=(f"frame {d['frame']:3d} | adapt={d['adapt']} split={d['split']} "
                                           f"| th_on={d['th_on']:4d} th_off={d['th_off']:4d} | spikes ON {d['n_on']:5d} "
                                           f"OFF {d['n_off']:5d} | {fps:4.1f} fps | bit-exact {self.n_match}/{self.n_frames}"
                                           + ("" if d["match"] else "   <-- MISMATCH")))
                    self.draw_plot()
                elif kind == "golden":
                    if d[1] == "DONE":
                        msg = "GOLDEN TEST PASS - all 40 frames bit-exact" if d[2] == 0 else f"GOLDEN TEST FAIL - {d[2]} frame(s) differ"
                        self.glabel.config(text=msg, foreground="green" if d[2] == 0 else "red")
                        self.say(msg)
                    elif d[0] < 0:
                        self.glabel.config(text="Golden test: " + d[1], foreground="red")
                    else:
                        self.gprog["value"] = d[0]; self.glabel.config(text=d[1], foreground="black")
        except queue.Empty:
            pass
        self.root.after(30, self.poll)


if __name__ == "__main__":
    root = tk.Tk()
    App(root)
    root.mainloop()

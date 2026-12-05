"""Stimulus generation: still images turned into short videos by small eye-like
jitter (microsaccades), under controlled lighting conditions."""
import gzip
import os
import numpy as np

# name: (illumination gain, contrast scale, noise sigma)
CONDITIONS = {
    "normal":     (1.00, 1.00, 4),
    "dim":        (0.30, 1.00, 4),
    "low_contrast": (1.00, 0.35, 4),
    "noisy":      (1.00, 1.00, 20),
    "dim_noisy":  (0.40, 1.00, 12),
}

# 1 init frame (state settles on the still image) + 6 saccade frames
SACCADE = [(0, 0), (0, 0), (1, 0), (2, 1), (1, 2), (0, 1), (0, 0)]
BG, FG = 60, 220


def render(d01, illum, contrast, sigma, rng):
    """d01: (B,h,w) float scene in [0,1] -> uint8 frames with lighting and noise."""
    mid = 0.5
    scene = mid + contrast * (d01 - mid)
    lum = BG + (FG - BG) * scene
    img = illum * lum + rng.normal(0, sigma, d01.shape)
    return np.clip(np.rint(img), 0, 255).astype(np.uint8)


def place(img, size, dx, dy, pad=2):
    """Put a (B,h,w) image on a (B,size,size) canvas at offset (pad+dx, pad+dy)."""
    B, h, w = img.shape
    out = np.zeros((B, size, size), img.dtype)
    out[:, pad + dy:pad + dy + h, pad + dx:pad + dx + w] = img
    return out


def mnist_sample_frames(digits, cond, rng, size=32):
    """digits: (B,28,28) uint8 -> list of (B,size,size) uint8 frames (7 frames)."""
    illum, con, sig = CONDITIONS[cond]
    d = digits.astype(np.float64) / 255.0
    return [render(place(d, size, dx, dy), illum, con, sig, rng) for dx, dy in SACCADE]


ROOT = os.path.dirname(os.path.abspath(__file__))


def load_mnist(path=os.path.join(ROOT, "data", "mnist.npz")):
    z = np.load(path)
    return z["x"], z["y"], z["xt"], z["yt"]


def cat_image(size=128):
    """Grayscale cat photo (scikit-image 'chelsea', public domain) in [0,1].
    A 136x136 copy is stored in data/cat_136.npy so scikit-image is not needed."""
    f = os.path.join(ROOT, "data", "cat_136.npy")
    if size == 128 and os.path.exists(f):
        return np.load(f).astype(np.float64)
    from skimage import data, color, transform
    g = color.rgb2gray(data.chelsea())
    h, w = g.shape
    g = g[:, (w - h) // 2:(w - h) // 2 + h]           # centre square crop
    g = transform.resize(g, (size + 8, size + 8), anti_aliasing=True)
    return (g - g.min()) / (g.max() - g.min())


def cat_video(schedule, size=128, seed=0):
    """schedule: list of (cond, dx, dy). Returns list of (1,size,size) uint8 frames
    plus the clean (normal, noise-free) frames for ground truth."""
    rng = np.random.default_rng(seed)
    g = cat_image(size)
    frames, clean = [], []
    for cond, dx, dy in schedule:
        crop = g[4 + dy:4 + dy + size, 4 + dx:4 + dx + size][None]
        il, co, si = CONDITIONS[cond]
        frames.append(render(crop, il, co, si, rng))
        clean.append(render(crop, 1.0, 1.0, 0, rng))
    return frames, clean

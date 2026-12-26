#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""恒源纪元 · 恒源星火场远景太空/蓝白星自产贴图生成器（2026-12-25）

产出（全部自有程序化生成，无外部素材/许可问题；固定种子可复现）：
  中间等距柱状场 → 重采样为 3×2 Cubemap 图集（上行 +X,-X,+Y；下行 -Y,+Z,-Z；像素 v 自上而下）：
  assets/venue/space/planet_albedo_cube.png   1024²/面×6 RGB  昼面反照率（海/陆/冰/生物群系）
  assets/venue/space/planet_height_cube.png   512²/面×6  L     高程（0=深海 .. .5=海平面 .. 1=高山）
  assets/venue/space/planet_masks_cube.png    512²/面×6  RGBA  R=海洋 G=冰/雪 B=浅海 A=夜面微光
  assets/venue/space/planet_clouds_cube.png   1024²/面×6 RGBA  RGB=云色 A=云密度
  assets/venue/space/space_starfield_cube.png 1024²/面×6 RGB   低星数星空（约 8 千颗/全天，银河/尘带）

依赖：Python3 + numpy + Pillow。运行：python tools/gen_venue_space_maps.py
"""
from __future__ import annotations

import gc
import os
import sys
import time
import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "assets", "venue", "space")
PLANET_W, PLANET_H = 4096, 2048
SKY_W, SKY_H = 4096, 2048


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0 + 1e-9), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def fft_noise(shape, beta, seed, aniso=(1.0, 1.0), percentiles=(1.5, 98.5)):
    """周期 FFT 频域合成噪声，返回 0..1 的 float32（2D 环绕闭合，适合等距柱状）。"""
    h, w = shape
    rng = np.random.default_rng(seed)
    n = rng.standard_normal((h, w), dtype=np.float32)
    spec = np.fft.rfft2(n)
    ky = (np.fft.fftfreq(h).astype(np.float32) * h)[:, None]
    kx = (np.fft.rfftfreq(w).astype(np.float32) * w)[None, :]
    k = np.sqrt((kx * np.float32(aniso[0])) ** 2 + (ky * np.float32(aniso[1])) ** 2)
    k[0, 0] = 1.0
    amp = np.power(k, -beta).astype(np.float32)
    amp[0, 0] = 0.0
    spec *= amp
    out = np.fft.irfft2(spec, s=shape).astype(np.float32)
    lo, hi = np.percentile(out, percentiles)
    out = np.clip((out - lo) / (hi - lo + 1e-9), 0.0, 1.0)
    del spec, n, amp, k
    return out.astype(np.float32)


def col(hex_str):
    h = hex_str.lstrip("#")
    return np.array([int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)], dtype=np.float32) / 255.0


def lerp_c(img, color, t):
    """img is HxWx3 float; blend toward colour (len3 or HxWx3) by HxW float t (in-place)."""
    c = np.asarray(color, dtype=np.float32)
    if c.ndim == 1:
        c = c[None, None, :]
    if img.ndim == 2:
        img += (c - img) * t
    else:
        img += (c - img) * t[..., None]


def to_u8(a):
    return np.clip(a * 255.0 + 0.5, 0, 255).astype(np.uint8)


def save_rgb(a, name):
    Image.fromarray(to_u8(a), "RGB").save(os.path.join(OUT_DIR, name), optimize=False, compress_level=6)


def save_rgba(a, name):
    Image.fromarray(to_u8(a), "RGBA").save(os.path.join(OUT_DIR, name), optimize=False, compress_level=6)


def _cube_dirs(face: int, size: int):
    """Godot/OpenGL 标准 Cubemap 面方向（图层顺序 +X,-X,+Y,-Y,+Z,-Z；像素 v 自上而下）。
    3×2 图集布局：第一行 +X,-X,+Y；第二行 -Y,+Z,-Z。"""
    u = ((np.arange(size, dtype=np.float32) + 0.5) / size * 2.0 - 1.0)[None, :] * np.ones((size, 1), dtype=np.float32)
    v = ((np.arange(size, dtype=np.float32) + 0.5) / size * 2.0 - 1.0)[:, None] * np.ones((1, size), dtype=np.float32)
    if face == 0:      # +X
        dx, dy, dz = np.ones_like(u), -v, -u
    elif face == 1:    # -X
        dx, dy, dz = -np.ones_like(u), -v, u
    elif face == 2:    # +Y
        dx, dy, dz = u, np.ones_like(u), v
    elif face == 3:    # -Y
        dx, dy, dz = u, -np.ones_like(u), -v
    elif face == 4:    # +Z
        dx, dy, dz = u, -v, np.ones_like(u)
    else:              # -Z
        dx, dy, dz = -u, -v, -np.ones_like(u)
    n = np.sqrt(dx * dx + dy * dy + dz * dz)
    return dx / n, dy / n, dz / n


def _bilinear_sample(src, u, v):
    """src: HxWxC float in 0..1, 等距柱状；u 横向 wrap，v 纵向 clamp。u/v 0..1。"""
    h, w = src.shape[:2]
    x = (u % 1.0) * w - 0.5
    y = np.clip(v, 0.0, 1.0) * h - 0.5
    x0 = np.floor(x).astype(np.int32); y0 = np.floor(y).astype(np.int32)
    fx = (x - x0).astype(np.float32); fy = (y - y0).astype(np.float32)
    x0m = np.mod(x0, w); x1m = np.mod(x0 + 1, w)
    y0c = np.clip(y0, 0, h - 1); y1c = np.clip(y0 + 1, 0, h - 1)
    if src.ndim == 2:
        src = src[..., None]
    c00 = src[y0c, x0m]; c10 = src[y0c, x1m]; c01 = src[y1c, x0m]; c11 = src[y1c, x1m]
    return (c00 * (1 - fx)[..., None] + c10 * fx[..., None]) * (1 - fy)[..., None] \
        + (c01 * (1 - fx)[..., None] + c11 * fx[..., None]) * fy[..., None]


def save_cube_atlas(src, face_size: int, name: str):
    """将等距柱状 float 贴图重采样为 3×2 Cubemap 图集（+X,-X,+Y / -Y,+Z,-Z）。"""
    if src.ndim == 2:
        src = src[..., None]
    src = np.ascontiguousarray(src.astype(np.float32))
    faces = []
    for fi in range(6):
        dx, dy, dz = _cube_dirs(fi, face_size)
        az = np.arctan2(dx, -dz)
        lat = np.arcsin(np.clip(dy, -1.0, 1.0))
        u = az / (2.0 * np.pi) + 0.5
        v = 0.5 - lat / np.pi
        faces.append(_bilinear_sample(src, u, v))
    atlas = np.zeros((2 * face_size, 3 * face_size, src.shape[2]), dtype=np.float32)
    for fi, face in enumerate(faces):
        yy = (fi // 3) * face_size; xx = (fi % 3) * face_size
        atlas[yy:yy + face_size, xx:xx + face_size] = face
    c = atlas.shape[2]
    if c == 1:
        im = Image.fromarray(to_u8(atlas[..., 0]), "L")
    elif c == 3:
        im = Image.fromarray(to_u8(atlas), "RGB")
    elif c == 4:
        im = Image.fromarray(to_u8(atlas), "RGBA")
    else:
        raise ValueError("unsupported channels: %d" % c)
    im.save(os.path.join(OUT_DIR, name), optimize=False, compress_level=6)
    print("[cube] %s face=%d atlas=%dx%d channels=%d" % (name, face_size, 3 * face_size, 2 * face_size, c), flush=True)


def resize_mask_2k(arr, mode="L"):
    im = Image.fromarray(to_u8(arr), mode)
    im = im.resize((PLANET_W // 2, PLANET_H // 2), Image.Resampling.LANCZOS)
    return im


def make_planet():
    t0 = time.time()
    shape = (PLANET_H, PLANET_W)
    print("[planet] fields...", flush=True)
    y = ((np.arange(PLANET_H, dtype=np.float32) + 0.5) / PLANET_H)
    x = ((np.arange(PLANET_W, dtype=np.float32) + 0.5) / PLANET_W)
    lat = ((0.5 - y) * np.pi)[:, None] * np.ones((1, PLANET_W), dtype=np.float32)
    alat = np.abs(lat)
    latn = alat / (np.pi * 0.5)                    # 0 equator .. 1 pole
    lon = ((x - 0.5) * 2.0 * np.pi)[None, :] * np.ones((PLANET_H, 1), dtype=np.float32)

    # ── 海陆分布：宽尺度大陆 + 中尺度细节 + 海岸扰动 + 群岛
    cont = 0.72 * fft_noise(shape, 2.35, 101, (1.0, 1.15)) \
        + 0.28 * fft_noise(shape, 1.85, 102, (1.0, 1.0))
    cont_detail = fft_noise(shape, 1.30, 103, (1.0, 1.0))
    cont2 = cont + 0.045 * (cont_detail - 0.5)
    q_land = float(np.quantile(cont2, 0.675))
    land_soft = smoothstep(q_land - 0.006, q_land + 0.013, cont2)
    islands = smoothstep(0.760, 0.805, 0.62 * fft_noise(shape, 1.55, 104, (1.0, 1.0))
                         + 0.38 * fft_noise(shape, 1.15, 105, (1.0, 1.0)))
    islands *= (1.0 - land_soft)
    land = np.clip(np.maximum(land_soft, islands * 0.88), 0.0, 1.0).astype(np.float32)
    del islands, cont_detail
    land_u = np.clip((cont2 - q_land) / (1.0 - q_land), 0.0, 1.0)
    ocean_u = np.clip((q_land - cont2) / q_land, 0.0, 1.0)

    # ── 山脊与高程
    ridge = 1.0 - np.abs(2.0 * fft_noise(shape, 1.55, 106, (1.0, 1.2)) - 1.0)
    ridge = smoothstep(0.50, 0.98, ridge)
    ridge2 = 1.0 - np.abs(2.0 * fft_noise(shape, 1.22, 107, (1.0, 1.0)) - 1.0)
    ridge = np.clip(0.68 * ridge + 0.32 * ridge2, 0.0, 1.0)
    ocean_var = fft_noise(shape, 1.85, 108, (1.0, 1.0))
    h_ocean = 0.50 * np.power(np.clip(1.0 - ocean_u, 0.0, 1.0), 0.88) + 0.022 * (ocean_var - 0.5)
    h_ocean = np.clip(h_ocean, 0.0, 0.5)
    mtn_w = smoothstep(0.08, 0.58, land_u)
    h_land = 0.52 + 0.30 * np.power(land_u, 0.82) + 0.18 * ridge * mtn_w
    h_land = np.clip(h_land, 0.52, 1.0)
    height = h_ocean * (1.0 - land) + h_land * land
    height = np.clip(height, 0.0, 1.0).astype(np.float32)
    del h_ocean, h_land, ridge2, ocean_var

    # ── 极冰 / 高山雪
    n_ice = fft_noise(shape, 1.95, 109, (1.0, 1.15))
    ice_edge = 1.23 + 0.11 * (n_ice - 0.5)
    ice = smoothstep(ice_edge - 0.050, ice_edge + 0.050, alat)
    snow = smoothstep(0.935, 0.995, height) * land
    ice_mask = np.clip(np.maximum(ice, snow * 0.80), 0.0, 1.0).astype(np.float32)
    ocean = np.clip((1.0 - land) * (1.0 - ice), 0.0, 1.0).astype(np.float32)
    shallow = np.clip(ocean * smoothstep(0.26, 0.475, height), 0.0, 1.0).astype(np.float32)

    # ── 海洋颜色：深海 → 洋中 → 陆架 → 浅滩青
    water_n = fft_noise(shape, 2.0, 110, (1.0, 1.25))
    shallow_f = smoothstep(0.0, 0.52, height) * ocean
    oc = np.broadcast_to(col("041b3c"), (PLANET_H, PLANET_W, 3)).astype(np.float32).copy()
    lerp_c(oc, col("08366a"), smoothstep(0.10, 0.46, shallow_f))
    lerp_c(oc, col("12699a"), smoothstep(0.42, 0.80, shallow_f))
    lerp_c(oc, col("2f95a3"), smoothstep(0.82, 1.0, shallow_f) * 0.72)
    oc *= (0.84 + 0.34 * water_n[..., None])
    # 寒带海更深冷一点
    cold_sea = smoothstep(0.55, 1.0, latn)
    oc *= (1.05 - 0.20 * cold_sea[..., None])

    # ── 陆地生物群系：森林/稀树/荒漠/苔原/山地岩/雪
    moist = fft_noise(shape, 1.95, 111, (1.0, 1.0))
    dry_band = np.exp(-((latn - 0.43) / 0.20) ** 2)
    dry = np.clip(0.03 + 0.62 * dry_band + 0.62 * (moist - 0.5), 0.0, 1.0)
    cold = smoothstep(0.68, 1.0, latn)
    veg = fft_noise(shape, 1.55, 112, (1.0, 1.0))
    lc = np.empty((PLANET_H, PLANET_W, 3), dtype=np.float32)
    lc[:] = col("2c5b3a")
    lerp_c(lc, col("467448"), smoothstep(0.25, 0.78, veg))
    lerp_c(lc, col("7c7f4b"), smoothstep(0.26, 0.62, dry) * 0.78)
    lerp_c(lc, col("ad9162"), smoothstep(0.58, 0.88, dry) * 0.86)
    lerp_c(lc, col("c2a678"), smoothstep(0.80, 1.0, dry) * 0.55)
    lerp_c(lc, col("8b8b72"), smoothstep(0.76, 0.97, cold) * 0.82)
    # 低地海岸沙
    beach = land * (1.0 - smoothstep(0.535, 0.655, height))
    lerp_c(lc, col("b49a6a"), beach * 0.55)
    # 山地岩石 / 高雪
    lerp_c(lc, col("6d655a"), smoothstep(0.66, 0.82, height) * land * 0.72)
    lerp_c(lc, col("d6d2c8"), smoothstep(0.84, 0.95, height) * land * 0.82)
    # 细节起伏
    fine = fft_noise(shape, 1.30, 113, (1.0, 1.0))
    lc *= (0.88 + 0.24 * fine[..., None])

    albedo = oc * (1.0 - land[..., None]) + lc * land[..., None]
    # 极冠 / 冰盖
    ice_noise = fft_noise(shape, 1.65, 114, (1.0, 1.0))
    ice_col = col("dfeaf3") + (col("a9c5de") - col("dfeaf3")) * (ice_noise * 0.45)[..., None]
    lerp_c(albedo, ice_col, ice_mask * 0.96)
    albedo = np.clip(albedo, 0.0, 1.0).astype(np.float32)

    # ── 夜面微光（稀疏聚落；荒寒/冰盖/深海无光）
    ln1 = fft_noise(shape, 1.65, 115, (1.0, 1.0))
    ln2 = fft_noise(shape, 1.15, 116, (1.0, 1.0))
    lights = land * (1.0 - ice_mask) * (1.0 - smoothstep(0.66, 0.95, cold)) \
        * smoothstep(0.60, 0.84, 0.58 * ln1 + 0.42 * ln2)
    lights = np.clip(lights * 1.25, 0.0, 1.0).astype(np.float32)

    save_cube_atlas(albedo, 1024, "planet_albedo_cube.png")
    print("[planet] albedo saved, %.1fs" % (time.time() - t0), flush=True)
    del oc, lc, albedo, water_n, moist, veg, fine, ln1, ln2, n_ice, ice_noise

    # ── 云图（RGBA 4096×2048）
    print("[planet] clouds...", flush=True)
    cb = fft_noise(shape, 2.18, 301, (1.0, 1.55))
    cs = fft_noise(shape, 1.78, 302, (1.0, 1.15))
    cd = fft_noise(shape, 1.36, 303, (1.0, 1.0))
    cc = fft_noise(shape, 2.60, 304, (1.0, 1.20))
    itcz = np.exp(-(lat / 0.22) ** 2)
    midlat = np.exp(-((alat - 0.68) / 0.30) ** 2)
    subtrop = np.exp(-((alat - 0.38) / 0.17) ** 2)
    bias = 0.050 * itcz + 0.045 * midlat - 0.050 * subtrop
    base = 0.46 * cb + 0.22 * cs + 0.12 * cd + 0.20 * cc + bias
    lo, hi = np.percentile(base, [2.0, 98.0])
    field = np.clip((base - lo) / (hi - lo + 1e-9), 0.0, 1.0)
    low = float(np.quantile(field, 0.43))
    high = float(np.quantile(field, 0.80))
    density = smoothstep(low, high, field) * (0.68 + 0.32 * cd)
    density = smoothstep(0.035, 0.82, density)
    alpha = np.clip(density * 1.16, 0.0, 1.0).astype(np.float32)
    cloud_col = np.empty((PLANET_H, PLANET_W, 3), dtype=np.float32)
    cloud_col[:] = col("d4deea")
    lerp_c(cloud_col, col("ffffff"), smoothstep(0.18, 0.78, alpha) * 0.92)
    cloud_col *= (0.92 + 0.10 * cd[..., None])
    rgba = np.dstack([np.clip(cloud_col, 0, 1), alpha[..., None]])
    save_cube_atlas(rgba, 1024, "planet_clouds_cube.png")
    cloud_alpha_mean = float(alpha.mean())
    print("[planet] clouds saved, %.1fs" % (time.time() - t0), flush=True)
    del cb, cs, cd, cc, base, field, density, cloud_col, rgba, alpha, itcz, midlat, subtrop, bias
    gc.collect()

    # ── 高度图 & 掩码：等距柱状 2048×1024 仅作中间采样，输出 512/面 Cubemap 图集
    print("[planet] height & masks...", flush=True)
    ih = Image.fromarray(to_u8(height), "L").resize((PLANET_W // 2, PLANET_H // 2), Image.Resampling.LANCZOS)
    h2k = np.asarray(ih).astype(np.float32) / 255.0
    save_cube_atlas(h2k[..., None], 512, "planet_height_cube.png")
    masks = np.dstack([ocean, ice_mask, shallow, lights])
    # 逐通道 L 缩放再合并（Pillow 12 直接 resize RGBA 会因 alpha 预乘把颜色压没）
    mask_ch = []
    for ci in range(4):
        ch_im = Image.fromarray(to_u8(masks[..., ci]), "L").resize((PLANET_W // 2, PLANET_H // 2), Image.Resampling.LANCZOS)
        mask_ch.append(ch_im)
    im_masks = Image.merge("RGBA", mask_ch)
    print("[planet] masks mean pre", np.round(masks.mean(axis=(0, 1)), 3), "u8", np.round(to_u8(masks).mean(axis=(0, 1)), 1), "resized", np.round(np.asarray(im_masks).mean(axis=(0, 1)), 1), flush=True)
    save_cube_atlas(np.asarray(im_masks).astype(np.float32) / 255.0, 512, "planet_masks_cube.png")
    print("[planet] masks saved, total %.1fs" % (time.time() - t0), flush=True)
    print("[planet] stats: land_mean=%.3f ocean_mean=%.3f ice_mean=%.3f cloud_alpha_mean=%.3f lights_mean=%.4f height mean=%.3f" % (
        float(land.mean()), float(ocean.mean()), float(ice_mask.mean()), cloud_alpha_mean, float(lights.mean()), float(height.mean())))
    del height, ocean, ice_mask, shallow, lights, masks, ih, im_masks, cont, cont2, land, land_u, ocean_u, ridge, latn, alat, lat, lon, y, x
    gc.collect()


def star_xy(rng, count, band_n=None, band_sigma=0.24, band_only=False):
    """在球面均匀取样星星并投影到等距柱状像素坐标 (x, y, brightness, palette_index)。"""
    if band_only:
        cols = []
        need = count
        while need > 0:
            m = max(need * 5, 20000)
            y = rng.uniform(-1.0, 1.0, m).astype(np.float32)
            phi = rng.uniform(0.0, 2.0 * np.pi, m).astype(np.float32)
            rr = np.sqrt(np.maximum(0.0, 1.0 - y * y))
            x = rr * np.cos(phi)
            z = rr * np.sin(phi)
            bd = x * band_n[0] + y * band_n[1] + z * band_n[2]
            prob = np.exp(-(bd / band_sigma) ** 2)
            keep = rng.random(m) < prob
            if keep.any():
                cols.append((x[keep], y[keep], z[keep]))
                need -= int(keep.sum())
        x = np.concatenate([a[0] for a in cols])[:count]
        y3 = np.concatenate([a[1] for a in cols])[:count]
        z = np.concatenate([a[2] for a in cols])[:count]
    else:
        y3 = rng.uniform(-1.0, 1.0, count).astype(np.float32)
        phi = rng.uniform(0.0, 2.0 * np.pi, count).astype(np.float32)
        rr = np.sqrt(np.maximum(0.0, 1.0 - y3 * y3))
        x = rr * np.cos(phi)
        z = rr * np.sin(phi)
    az = np.arctan2(x, -z)
    el = np.arcsin(np.clip(y3, -1.0, 1.0))
    px = ((az / (2.0 * np.pi) + 0.5) * SKY_W).astype(np.float32) % SKY_W
    py = np.clip(((0.5 - el / np.pi) * SKY_H).astype(np.float32), 0.0, SKY_H - 1.0)
    return px, py


def make_sky():
    from PIL import ImageDraw, ImageFilter, ImageChops
    t0 = time.time()
    shape = (SKY_H, SKY_W)
    print("[sky] nebula fields...", flush=True)
    y = ((np.arange(SKY_H, dtype=np.float32) + 0.5) / SKY_H)
    x = ((np.arange(SKY_W, dtype=np.float32) + 0.5) / SKY_W)
    az = ((x - 0.5) * 2.0 * np.pi)[None, :]
    lat = ((0.5 - y) * np.pi)[:, None]
    coslat = np.cos(lat)
    dx = (np.sin(az) * coslat).astype(np.float32) * np.ones((SKY_H, 1), dtype=np.float32)
    dy = (np.sin(lat) * np.ones((1, SKY_W), dtype=np.float32)).astype(np.float32)
    dz = (-np.cos(az) * coslat).astype(np.float32) * np.ones((SKY_H, 1), dtype=np.float32)
    nb = np.array([0.64, 0.75, 0.16], dtype=np.float32)
    nb /= np.linalg.norm(nb)
    bd = dx * nb[0] + dy * nb[1] + dz * nb[2]
    core = np.exp(-(bd / 0.085) ** 2).astype(np.float32)
    halo = np.exp(-(bd / 0.245) ** 2).astype(np.float32)
    n1 = fft_noise(shape, 2.15, 501, (1.0, 1.55))
    n2 = fft_noise(shape, 1.60, 502, (1.0, 1.25))
    n3 = fft_noise(shape, 2.65, 503, (1.0, 1.4))
    dust = smoothstep(0.46, 0.76, 0.58 * n2 + 0.42 * n3)
    neb = np.zeros((SKY_H, SKY_W, 3), dtype=np.float32)
    # 冷蓝银河外晕 / 银心暖白亮带 / 紫红发射云
    neb += col("1b3154") * (halo * (0.30 + 0.70 * n1))[..., None] * 0.55
    neb += col("e9d7b6") * (halo * core * (0.25 + 0.75 * n3))[..., None] * 0.42
    neb += col("4a2b68") * (halo * smoothstep(0.40, 0.78, n3) * (1.0 - dust * 0.5))[..., None] * 0.30
    dust_mask = smoothstep(0.40, 0.78, 0.55 * n2 + 0.45 * n1)
    neb *= (1.0 - 0.62 * dust_mask * halo)[..., None]
    neb += col("091628") * (0.25 + 0.75 * n1)[..., None] * 0.75
    del core, halo, n1, n2, n3, dust, dust_mask, dx, dy, dz, coslat, az, lat, bd
    gc.collect()
    print("[sky] base %.1fs, stars..." % (time.time() - t0), flush=True)

    base_im = Image.fromarray(to_u8(np.clip(neb, 0.0, 1.0)), "RGB")
    del neb
    core_im = Image.new("RGB", (SKY_W, SKY_H), (0, 0, 0))
    glow_im = Image.new("RGB", (SKY_W, SKY_H), (0, 0, 0))
    dc = ImageDraw.Draw(core_im)
    dg = ImageDraw.Draw(glow_im)
    rng = np.random.default_rng(20261225)
    pal = np.array([[0.66, 0.78, 1.0], [0.84, 0.90, 1.0], [1.0, 0.98, 0.94], [1.0, 0.86, 0.70], [1.0, 0.66, 0.48]], dtype=np.float32)
    probs = [0.26, 0.36, 0.25, 0.10, 0.03]

    # 1) 细密暗星：按 (色阶, 亮度阶) 分桶，用批量 point 绘制（亚像素点）
    for band in (False, True):
        n = 5000 if not band else 3000
        px, py = star_xy(rng, n, band_n=nb, band_sigma=0.25, band_only=band)
        bri = 0.14 + 0.50 * (rng.random(n).astype(np.float32) ** 3.0)
        cols = pal[rng.choice(len(pal), size=n, p=probs)] * bri[:, None] * 255.0
        q = np.clip(cols, 0, 255).astype(np.uint8)
        # 量化到 32 级，减少 point 调用次数
        key = (q[:, 0].astype(np.int32) // 32) * 64 + (q[:, 1].astype(np.int32) // 32) * 8 + (q[:, 2].astype(np.int32) // 32)
        xs = np.floor(px).astype(np.int32)
        ys = np.floor(py).astype(np.int32)
        for k in np.unique(key):
            m = key == k
            pts = list(zip(xs[m].tolist(), ys[m].tolist()))
            rgb = q[m][0]
            dc.point(pts, fill=(int(rgb[0]), int(rgb[1]), int(rgb[2])))
        del px, py, bri, cols, q, key, xs, ys
    # 2) 中等星：小圆点 + 柔光
    for band in (False, True):
        n = 260 if not band else 100
        px, py = star_xy(rng, n, band_n=nb, band_sigma=0.30, band_only=band)
        bri = 0.42 + 0.46 * (rng.random(n).astype(np.float32) ** 1.6)
        cols = np.clip(pal[rng.choice(len(pal), size=n, p=probs)] * bri[:, None] * 255.0, 0, 255).astype(np.uint8)
        for i in range(n):
            x0 = int(px[i]); y0 = int(py[i]); r = 1 if bri[i] < 0.78 else 2
            c = cols[i]
            dc.ellipse((x0 - r, y0 - r, x0 + r, y0 + r), fill=(int(c[0]), int(c[1]), int(c[2])))
            g = (int(c[0] * 0.30), int(c[1] * 0.30), int(c[2] * 0.30))
            rg = r + 1
            dg.ellipse((x0 - rg, y0 - rg, x0 + rg, y0 + rg), fill=g)
        del px, py, bri, cols
    # 3) 亮星：核心 + 十字柔芒 + 大光晕
    n = 28
    px, py = star_xy(rng, n)
    bri = 0.82 + 0.18 * rng.random(n)
    cols = np.clip(pal[rng.choice(len(pal), size=n, p=probs)] * bri[:, None] * 255.0, 0, 255).astype(np.uint8)
    for i in range(n):
        x0 = int(px[i]); y0 = int(py[i]); c = cols[i]
        r = 2 if bri[i] < 0.93 else 3
        dc.ellipse((x0 - r, y0 - r, x0 + r, y0 + r), fill=(255, int(min(255, c[1] * 0.94 + 15)), int(min(255, c[2] * 0.94 + 15))))
        dg.ellipse((x0 - r * 3, y0 - r * 3, x0 + r * 3, y0 + r * 3), fill=(int(c[0] * 0.30), int(c[1] * 0.30), int(c[2] * 0.30)))
        gl = r * 2 + 2
        csp = (int(c[0] * 0.28), int(c[1] * 0.28), int(c[2] * 0.28))
        dc.line((x0 - gl, y0, x0 + gl, y0), fill=csp, width=1)
        dc.line((x0, y0 - gl, x0, y0 + gl), fill=csp, width=1)
    glow_im = glow_im.filter(ImageFilter.GaussianBlur(radius=2.4))
    final_im = ImageChops.add(ImageChops.add(base_im, core_im), glow_im)
    arr = np.asarray(final_im).astype(np.float32) / 255.0
    save_cube_atlas(arr, 1024, "space_starfield_cube.png")
    print("[sky] saved %.1fs, mean=%.3f max=%.0f, bright>200 px=%d" % (
        time.time() - t0, float(arr.mean()), float(arr.max()) * 255.0, int((arr.max(axis=2) > 200 / 255.0).sum())), flush=True)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    mode = sys.argv[1] if len(sys.argv) > 1 else "all"
    if mode in ("all", "planet"):
        make_planet()
    if mode in ("all", "sky"):
        make_sky()
    print("[done] outputs in", OUT_DIR)


if __name__ == "__main__":
    main()

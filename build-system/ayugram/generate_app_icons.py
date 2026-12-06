#!/usr/bin/env python3
"""Generate crisp original geometric AyuGram alternate app icons.

Uses only the Python standard library (`math`, `struct`, `zlib`) so it runs
identically on any macOS or Linux CI host with zero external dependencies.

Outputs valid 8-bit RGBA non-interlaced PNGs into
`Telegram/Telegram-iOS/<Name>.alticon/`:
  - `<Name>@2x.png` (120x120)
  - `<Name>@3x.png` (180x180)
"""

from __future__ import annotations

import argparse
import math
import struct
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, List, Sequence, Tuple

RGB = Tuple[float, float, float]
Point = Tuple[float, float]


@dataclass(frozen=True)
class IconSpec:
    name: str
    grad_start: str
    grad_end: str
    glyph: str
    fold_tint: str
    halo_alpha: float
    glow_strength: float
    shadow_alpha: float
    is_light: bool = False


ICON_SPECS: Tuple[IconSpec, ...] = (
    IconSpec(
        name="AyuDefault",
        grad_start="#6366F1",  # Indigo
        grad_end="#8B5CF6",    # Violet
        glyph="#FFFFFF",
        fold_tint="#C7D2FE",
        halo_alpha=0.42,
        glow_strength=0.18,
        shadow_alpha=0.22,
    ),
    IconSpec(
        name="AyuDark",
        grad_start="#18181B",  # Obsidian
        grad_end="#312E81",    # Deep Indigo
        glyph="#A78BFA",       # Lavender
        fold_tint="#7C3AED",
        halo_alpha=0.40,
        glow_strength=0.14,
        shadow_alpha=0.35,
    ),
    IconSpec(
        name="AyuMonochrome",
        grad_start="#111111",  # Carbon
        grad_end="#27272A",    # Charcoal
        glyph="#F4F4F5",       # Crisp silver
        fold_tint="#A1A1AA",
        halo_alpha=0.36,
        glow_strength=0.10,
        shadow_alpha=0.35,
    ),
    IconSpec(
        name="AyuSunset",
        grad_start="#F97316",  # Coral
        grad_end="#EC4899",    # Magenta
        glyph="#FFFFFF",
        fold_tint="#FDE68A",
        halo_alpha=0.42,
        glow_strength=0.18,
        shadow_alpha=0.22,
    ),
    IconSpec(
        name="AyuAurora",
        grad_start="#0EA5E9",  # Sky
        grad_end="#10B981",    # Emerald
        glyph="#FFFFFF",
        fold_tint="#BAE6FD",
        halo_alpha=0.42,
        glow_strength=0.18,
        shadow_alpha=0.20,
    ),
    IconSpec(
        name="AyuMinimal",
        grad_start="#F8FAFC",  # Frost
        grad_end="#E2E8F0",    # Slate
        glyph="#1E293B",       # Deep slate
        fold_tint="#475569",
        halo_alpha=0.24,
        glow_strength=0.06,
        shadow_alpha=0.12,
        is_light=True,
    ),
)

ICON_SIZES: Tuple[Tuple[str, int], ...] = (
    ("@2x.png", 120),
    ("@3x.png", 180),
)


def parse_hex_color(value: str) -> RGB:
    text = value.lstrip("#")
    if len(text) != 6:
        raise ValueError(f"Expected 6-digit hex color, got {value!r}")
    return (
        int(text[0:2], 16) / 255.0,
        int(text[2:4], 16) / 255.0,
        int(text[4:6], 16) / 255.0,
    )


def clamp(v: float, lo: float = 0.0, hi: float = 1.0) -> float:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def blend_rgb(dst: RGB, src: RGB, alpha: float) -> RGB:
    if alpha <= 0.0:
        return dst
    if alpha >= 1.0:
        return src
    inv = 1.0 - alpha
    return (
        dst[0] * inv + src[0] * alpha,
        dst[1] * inv + src[1] * alpha,
        dst[2] * inv + src[2] * alpha,
    )


def sdf_polygon(px: float, py: float, verts: Sequence[Point]) -> float:
    """Exact signed distance to a simple polygon (negative inside, positive outside)."""
    n = len(verts)
    min_dist_sq = float("inf")
    inside = False

    j = n - 1
    for i in range(n):
        ax, ay = verts[i]
        bx, by = verts[j]

        # Distance from point P to segment AB
        abx = bx - ax
        aby = by - ay
        apx = px - ax
        apy = py - ay
        denom = abx * abx + aby * aby
        if denom > 0.0:
            t = (apx * abx + apy * aby) / denom
            if t < 0.0:
                t = 0.0
            elif t > 1.0:
                t = 1.0
            dx = apx - abx * t
            dy = apy - aby * t
        else:
            dx = apx
            dy = apy
        dist_sq = dx * dx + dy * dy
        if dist_sq < min_dist_sq:
            min_dist_sq = dist_sq

        # Ray-casting odd-even test
        if (ay > py) != (by > py):
            x_intersect = ax + (py - ay) * (bx - ax) / (by - ay)
            if px < x_intersect:
                inside = not inside
        j = i

    dist = math.sqrt(min_dist_sq)
    return -dist if inside else dist


def sdf_arc(
    px: float,
    py: float,
    cx: float,
    cy: float,
    radius: float,
    half_thickness: float,
    center_angle: float,
    half_aperture: float,
) -> float:
    """Signed distance to a rounded-cap circular arc.

    The arc is centered at `(cx, cy)` with radius `radius`, centered along
    direction `center_angle` (radians), spanning `[-half_aperture, +half_aperture]`.
    """
    dx = px - cx
    dy = py - cy

    # Rotate into frame where arc is symmetric about +X axis
    ca = math.cos(-center_angle)
    sa = math.sin(-center_angle)
    rx = dx * ca - dy * sa
    ry = abs(dx * sa + dy * ca)

    # Check if angle falls within arc aperture
    sc_x = math.cos(half_aperture)
    sc_y = math.sin(half_aperture)

    # Projection test: ry * sc_x < rx * sc_y means inside the angular span
    if ry * sc_x < rx * sc_y:
        dist = abs(math.hypot(rx, ry) - radius)
    else:
        ex = rx - radius * sc_x
        ey = ry - radius * sc_y
        dist = math.hypot(ex, ey)

    return dist - half_thickness


def sdf_circle(px: float, py: float, cx: float, cy: float, radius: float) -> float:
    return math.hypot(px - cx, py - cy) - radius


def encode_png_rgba(width: int, height: int, rgba_rows: Iterable[bytes]) -> bytes:
    """Encode raw RGBA scanlines (width * 4 bytes per row) into a valid 8-bit RGBA PNG."""

    def make_chunk(chunk_type: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(chunk_type)
        crc = zlib.crc32(data, crc) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)

    signature = b"\x89PNG\r\n\x1a\n"
    ihdr_data = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)

    raw = bytearray()
    for row in rgba_rows:
        # Filter type 1 (Sub) compresses smooth gradients tightly while remaining simple & exact
        raw.append(1)
        filtered = bytearray(len(row))
        # First pixel (4 bytes) has left neighbor 0
        filtered[0:4] = row[0:4]
        for idx in range(4, len(row)):
            filtered[idx] = (row[idx] - row[idx - 4]) & 0xFF
        raw.extend(filtered)

    compressed = zlib.compress(bytes(raw), level=9)
    return (
        signature
        + make_chunk(b"IHDR", ihdr_data)
        + make_chunk(b"IDAT", compressed)
        + make_chunk(b"IEND", b"")
    )


def render_icon(spec: IconSpec, size: int) -> bytes:
    """Render an anti-aliased 8-bit RGBA PNG of `spec` at `size x size` pixels."""
    c_start = parse_hex_color(spec.grad_start)
    c_end = parse_hex_color(spec.grad_end)
    c_glyph = parse_hex_color(spec.glyph)
    c_fold = parse_hex_color(spec.fold_tint)
    c_white = (1.0, 1.0, 1.0)
    c_shadow = (0.04, 0.05, 0.12)

    # Geometric paper-plane silhouette (two crisp faceted wings + inner fold crease)
    # Coordinates in normalized [0, 1] space, visually centered around (0.50, 0.50).
    nose: Point = (0.745, 0.275)
    left_tip: Point = (0.235, 0.468)
    inner_notch: Point = (0.455, 0.545)
    tail_tuck: Point = (0.482, 0.655)
    right_tip: Point = (0.570, 0.748)
    inner_crease: Point = (0.518, 0.585)

    plane_outline: Tuple[Point, ...] = (
        nose,
        right_tip,
        inner_crease,
        tail_tuck,
        inner_notch,
        left_tip,
    )
    # Lower shaded fold facet connecting inner_notch -> nose -> inner_crease -> tail_tuck
    fold_facet: Tuple[Point, ...] = (
        nose,
        inner_crease,
        tail_tuck,
        inner_notch,
    )

    # Ghost-mode orbital halo ring: centered at (0.50, 0.50), gracefully open toward
    # the paper-plane nose direction (-42 deg), so the arc spans the opposite side.
    halo_cx, halo_cy = 0.50, 0.50
    halo_r = 0.362
    halo_half_w = 0.0145
    nose_angle = math.atan2(nose[1] - halo_cy, nose[0] - halo_cx)
    # Center the solid arc directly opposite the nose angle
    arc_center_angle = nose_angle + math.pi
    arc_half_aperture = math.radians(136.0)

    # Subtle secondary stealth dot near the open gap to suggest ghost-mode cloak
    dot_angle = nose_angle + math.radians(31.0)
    dot_cx = halo_cx + halo_r * math.cos(dot_angle)
    dot_cy = halo_cy + halo_r * math.sin(dot_angle)
    dot_r = 0.0175

    px = 1.0 / size
    aa = 1.15 * px
    corner_round = 0.012
    shadow_dx = 0.0
    shadow_dy = 0.024

    rows: List[bytes] = []
    for y in range(size):
        v = (y + 0.5) * px
        row = bytearray(size * 4)
        offset = 0

        for x in range(size):
            u = (x + 0.5) * px

            # 1. Smooth diagonal gradient background with gentle ambient radial highlight
            t_grad = clamp(0.42 * u + 0.58 * v)
            # Smoothstep ease for richer mid-tone transition
            t_smooth = t_grad * t_grad * (3.0 - 2.0 * t_grad)
            r = lerp(c_start[0], c_end[0], t_smooth)
            g = lerp(c_start[1], c_end[1], t_smooth)
            b = lerp(c_start[2], c_end[2], t_smooth)

            # Soft upper-left radial glow
            glow_d = math.hypot((u - 0.30) * 1.05, (v - 0.24) * 1.05)
            glow = max(0.0, 1.0 - glow_d / 0.82)
            glow = glow * glow * spec.glow_strength
            if glow > 0.0:
                r, g, b = blend_rgb((r, g, b), c_white, glow)

            # Subtle central aura behind the ghost halo
            aura_d = math.hypot(u - halo_cx, v - halo_cy)
            if aura_d < 0.44:
                aura = (1.0 - aura_d / 0.44)
                aura = aura * aura * (0.04 if spec.is_light else 0.10)
                aura_color = c_glyph if not spec.is_light else c_white
                r, g, b = blend_rgb((r, g, b), aura_color, aura)

            # Subtle top-edge specular sheen for refined iOS icon polish
            if v < 0.14:
                sheen = (1.0 - v / 0.14)
                sheen = sheen * sheen * (0.08 if spec.is_light else 0.06)
                r, g, b = blend_rgb((r, g, b), c_white, sheen)

            # 2. Ghost-mode orbital halo ring + subtle accent dot
            d_arc = sdf_arc(
                u,
                v,
                halo_cx,
                halo_cy,
                halo_r,
                halo_half_w,
                arc_center_angle,
                arc_half_aperture,
            )
            d_dot = sdf_circle(u, v, dot_cx, dot_cy, dot_r)
            d_halo = min(d_arc, d_dot)

            # Soft luminous outer halo bloom
            if d_halo < 0.045:
                bloom = clamp(1.0 - max(0.0, d_halo) / 0.045)
                bloom = bloom * bloom * (spec.halo_alpha * 0.28)
                r, g, b = blend_rgb((r, g, b), c_glyph, bloom)

            if d_halo < aa:
                halo_cov = clamp(0.5 - d_halo / aa)
                # Gentle directional shimmer along the ring (brighter toward top-left)
                shimmer = clamp(1.0 - 0.30 * (u + v) * 0.5, 0.72, 1.0)
                r, g, b = blend_rgb((r, g, b), c_glyph, halo_cov * spec.halo_alpha * shimmer)

            # 3. Soft drop shadow beneath the paper plane
            d_plane_shadow = sdf_polygon(u - shadow_dx, v - shadow_dy, plane_outline) - corner_round
            if d_plane_shadow < 0.055:
                sh = clamp(1.0 - (d_plane_shadow + 0.008) / 0.063)
                sh = sh * sh * spec.shadow_alpha
                r, g, b = blend_rgb((r, g, b), c_shadow, sh)

            # 4. Crisp faceted paper-plane glyph
            d_plane = sdf_polygon(u, v, plane_outline) - corner_round
            if d_plane < aa:
                plane_cov = clamp(0.5 - d_plane / aa)
                # Subtle internal shading on the origami fold facet
                d_fold = sdf_polygon(u, v, fold_facet)
                fold_cov = clamp(0.5 - d_fold / aa)

                # Slight specular sheen toward the top-right nose
                plane_col = c_glyph
                if fold_cov > 0.0:
                    fold_strength = 0.42 if not spec.is_light else 0.55
                    plane_col = blend_rgb(plane_col, c_fold, fold_cov * fold_strength)

                # Subtle highlight along upper wing edge
                if not spec.is_light and v < 0.50:
                    top_lift = clamp((0.50 - v) * 0.25, 0.0, 0.12)
                    plane_col = blend_rgb(plane_col, c_white, top_lift)

                r, g, b = blend_rgb((r, g, b), plane_col, plane_cov)

            row[offset] = int(clamp(r) * 255.0 + 0.5)
            row[offset + 1] = int(clamp(g) * 255.0 + 0.5)
            row[offset + 2] = int(clamp(b) * 255.0 + 0.5)
            row[offset + 3] = 255
            offset += 4

        rows.append(bytes(row))

    return encode_png_rgba(size, size, rows)


def verify_png_bytes(data: bytes, expected_width: int, expected_height: int) -> None:
    """Validate PNG magic, IHDR dimensions/depth/color-type, chunk CRCs, and IEND."""
    if len(data) < 33 or data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("Invalid PNG signature")

    pos = 8
    seen_ihdr = False
    seen_idat = False
    seen_iend = False
    idat_payload = bytearray()

    while pos + 12 <= len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        chunk_type = data[pos + 4 : pos + 8]
        chunk_start = pos + 8
        chunk_end = chunk_start + length
        crc_end = chunk_end + 4
        if crc_end > len(data):
            raise ValueError(f"Truncated PNG chunk {chunk_type!r}")
        chunk_data = data[chunk_start:chunk_end]
        expected_crc = struct.unpack(">I", data[chunk_end:crc_end])[0]
        actual_crc = zlib.crc32(chunk_data, zlib.crc32(chunk_type)) & 0xFFFFFFFF
        if actual_crc != expected_crc:
            raise ValueError(
                f"CRC mismatch in chunk {chunk_type!r}: {actual_crc:#x} != {expected_crc:#x}"
            )

        if chunk_type == b"IHDR":
            if length != 13:
                raise ValueError(f"Invalid IHDR length: {length}")
            w, h, bit_depth, color_type, comp, filt, interlace = struct.unpack(
                ">IIBBBBB", chunk_data
            )
            if (w, h) != (expected_width, expected_height):
                raise ValueError(
                    f"PNG dimensions {w}x{h} != expected {expected_width}x{expected_height}"
                )
            if bit_depth != 8 or color_type != 6 or comp != 0 or filt != 0 or interlace != 0:
                raise ValueError(
                    f"Unexpected PNG format (bit_depth={bit_depth}, color_type={color_type}, interlace={interlace})"
                )
            seen_ihdr = True
        elif chunk_type == b"IDAT":
            seen_idat = True
            idat_payload.extend(chunk_data)
        elif chunk_type == b"IEND":
            seen_iend = True
            break

        pos = crc_end

    if not (seen_ihdr and seen_idat and seen_iend):
        raise ValueError("Missing mandatory PNG chunks (IHDR/IDAT/IEND)")

    # Decompress IDAT to verify raw scanline size matches 8-bit RGBA
    decompressed = zlib.decompress(bytes(idat_payload))
    expected_raw_len = expected_height * (1 + expected_width * 4)
    if len(decompressed) != expected_raw_len:
        raise ValueError(
            f"Decompressed IDAT length {len(decompressed)} != expected {expected_raw_len}"
        )


def generate_all_icons(output_root: Path) -> List[Path]:
    written: List[Path] = []
    for spec in ICON_SPECS:
        alticon_dir = output_root / f"{spec.name}.alticon"
        alticon_dir.mkdir(parents=True, exist_ok=True)
        for suffix, size in ICON_SIZES:
            out_path = alticon_dir / f"{spec.name}{suffix}"
            png_bytes = render_icon(spec, size)
            verify_png_bytes(png_bytes, size, size)
            out_path.write_bytes(png_bytes)
            written.append(out_path)
    return written


def main() -> int:
    default_root = Path(__file__).resolve().parents[2] / "Telegram" / "Telegram-iOS"
    parser = argparse.ArgumentParser(
        description="Generate AyuGram custom alternate app icons (*.alticon)."
    )
    parser.add_argument(
        "--output-root",
        type=Path,
        default=default_root,
        help="Directory where <Name>.alticon folders are written (default: Telegram/Telegram-iOS).",
    )
    args = parser.parse_args()

    written = generate_all_icons(args.output_root)
    print(f"Generated {len(written)} AyuGram app icon PNGs in {args.output_root}:")
    for path in written:
        print(f"  {path.relative_to(args.output_root)} ({path.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

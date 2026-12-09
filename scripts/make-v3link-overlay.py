#!/usr/bin/env python3
"""Derive the Arducam V3Link IMX477 dual overlay from NVIDIA's stock overlay.

Usage: make-v3link-overlay.py <stock tegra234-p3767-camera-p3768-imx477-dual.dts> <out.dts>

Changes, matching what Arducam's r36.5 "imx477_v3link" package changes:
  * pix_clk_hz 300 MHz -> 320 MHz in every sensor mode (V3Link SerDes link).
  * adds mode2 = 4032x3040 @ 21 fps (needs the patched nv_imx477 in src/).
  * adds tegra-camera-platform bandwidth properties used by Arducam.
  * new overlay-name so jetson-io lists it next to NVIDIA's stock entry.
Fails loudly if the stock file doesn't have the expected shape.
"""
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()

def sub1(pattern, repl, text, count_expected, flags=0):
    new, n = re.subn(pattern, repl, text, flags=flags)
    if n != count_expected:
        sys.exit(f"expected {count_expected} match(es) for {pattern!r}, got {n}")
    return new

s = sub1(r'overlay-name = "Camera IMX477 Dual";',
         'overlay-name = "Camera IMX477 Dual (Arducam V3Link)";', s, 1)

# Active (non-comment) pix_clk_hz lines only: 2 modes x 2 cameras.
s = sub1(r'(\n\t+pix_clk_hz = )"300000000";', r'\1"320000000";', s, 4)

s = sub1(r'(\t+)compatible = "nvidia, tegra-camera-platform";\n',
         lambda m: (f'{m.group(1)}compatible = "nvidia, tegra-camera-platform";\n'
                    f'{m.group(1)}/* Bandwidth hints, as in Arducam\'s r36.5 overlay. */\n'
                    f'{m.group(1)}num_csi_lanes = <4>;\n'
                    f'{m.group(1)}max_lane_speed = <1500000>;\n'
                    f'{m.group(1)}min_bits_per_pixel = <10>;\n'
                    f'{m.group(1)}vi_peak_byte_per_pixel = <2>;\n'
                    f'{m.group(1)}vi_bw_margin_pct = <25>;\n'
                    f'{m.group(1)}max_pixel_rate = <7500000>;\n'
                    f'{m.group(1)}isp_peak_byte_per_pixel = <5>;\n'
                    f'{m.group(1)}isp_bw_margin_pct = <25>;\n'), s, 1)

# Clone each camera's mode0 (keeps its lane_polarity / tegra_sinterface) into mode2.
MODE0 = re.compile(r'(?P<ind>\t+)mode0 \{ /\* IMX477_MODE_3840x2160 \*/\n(?P<body>.*?)\n(?P=ind)\};\n', re.S)
MODE1_END = re.compile(r'(?P<ind>\t+)mode1 \{ /\* IMX477_MODE_1920X1080 \*/\n.*?\n(?P=ind)\};\n', re.S)
OVERRIDES = {
    'active_w': '"4032"',
    'active_h': '"3040"',
    'line_length': '"12352"',
    'max_framerate': '"21000000"; /* 21.0 fps */',
    'default_framerate': '"21000000"; /* 21.0 fps */',
}

out, pos, n = [], 0, 0
for m0 in MODE0.finditer(s):
    m1 = MODE1_END.search(s, m0.end())
    if not m1 or m1.start() != m0.end():
        sys.exit("mode1 does not directly follow mode0")
    body = m0.group('body')
    for key, val in OVERRIDES.items():
        body, k = re.subn(rf'^(\t+){key} = [^\n]*$', lambda mm: f'{mm.group(1)}{key} = {val}' + ('' if val.endswith(';') or '/*' in val else ';'), body, flags=re.M)
        if k != 1:
            sys.exit(f"{key} not found exactly once in mode0")
    ind = m0.group('ind')
    mode2 = f'{ind}mode2 {{ /* IMX477_MODE_4032x3040 (Arducam) */\n{body}\n{ind}}};\n'
    out.append(s[pos:m1.end()])
    out.append(mode2)
    pos = m1.end()
    n += 1
out.append(s[pos:])
if n != 2:
    sys.exit(f"expected 2 cameras, found {n}")
s = ''.join(out)

open(dst, 'w').write(s)

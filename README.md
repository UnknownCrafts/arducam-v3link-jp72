# Arducam V3Link IMX477 for JetPack 7.2 (Jetson Linux 39.2)

Arducam only ships V3Link drivers as prebuilt `.deb`s for JetPack 6 (L4T ≤ 36.5,
kernel 5.15). This repo rebuilds the equivalent for **JetPack 7.2 (L4T 39.2.0 / 39.2.1 / 39.2.2,
kernel 6.8)** from NVIDIA's public sources.

**Scope:** IMX477 V3Link kit on a Jetson **Orin Nano / Orin NX developer kit** (p3768
carrier, 22-pin CSI connectors), dual-camera overlay. Not AGX Orin, not Thor, not
third-party carriers.

> **Status: built and verified offline, not yet tested on hardware.** See "Testing on the
> Jetson" below.

## What "V3Link support" actually is

Diffing Arducam's L4T 36.5 packages (`..._imx477.deb` vs `..._imx477-v3link.deb`, built two
minutes apart) shows the kernel modules are byte-identical. The V3Link SerDes needs no Linux
driver; it is transparent on I2C/CSI. The only V3Link-specific change is in the
device tree: `pix_clk_hz` goes from 300 MHz to 320 MHz.

Arducam's IMX477 package (V3Link or not) does differ from NVIDIA's stock one in one way:
`nv_imx477` gains a **4032×3040 @ 21 fps** mode. Every other register table in Arducam's
module is byte-identical to NVIDIA's r39.2.2 source. Their replacement kernel `Image` and
`tegra-camera.ko` are by-products of their build pipeline (an older NVIDIA source
snapshot), not V3Link changes. This repo leaves NVIDIA's stock kernel and `tegra-camera` alone.

So this port is:

| Piece | Change vs NVIDIA r39.2.x stock |
|---|---|
| `src/nv_imx477.c`, `src/imx477_mode_tbls.h` | + 4032×3040 mode (register values extracted from Arducam's r36.5 module), explicit 2-lane/4-lane mode mapping, `numfmts` clamped to DT mode count so NVIDIA's stock 2-mode overlays keep working, builds against 39.2.0/.1 (legacy reset GPIO) and 39.2.2 (gpiod) headers |
| `dts/…-imx477-dual-v3link.dts` | `pix_clk_hz` 320 MHz on all modes, + `mode2` 4032×3040, + Arducam's `tegra-camera-platform` bandwidth hints, overlay name `Camera IMX477 Dual (Arducam V3Link)` |

Mode order in the overlay: `mode0` 3840×2160@30, `mode1` 1920×1080@60, `mode2` 4032×3040@21.
Arducam put 4032×3040 first; it is last here so stock overlays and 4-lane configs aren't shifted.
Arducam's own V3Link overlay left cam0's 1080p mode at 300 MHz (the other five modes are 320).
That looks like an oversight, and here all six are 320 MHz.

`git log` shows NVIDIA's unmodified files as the first commit (tag `nvidia-r39.2.2`), so
`git diff nvidia-r39.2.2 -- src dts` is the complete port.

## Install (on the Jetson)

Download the package from [Releases](https://github.com/UnknownCrafts/arducam-v3link-jp72/releases)
(or build it, see below; output lands in `out/l4t-<version>/`). Pick the one matching
`dpkg-query -W nvidia-l4t-kernel`. The package depends on that exact kernel version, so apt
refuses a mismatch.

```sh
sudo apt install ./arducam-v3link-imx477_39.2-v3link.1+l4t39.2.2_arm64.deb
sudo reboot
```

The package installs `nv_imx477.ko` under `updates/arducam/` with a depmod override, so it
takes precedence over NVIDIA's module without overwriting it. It also adds the overlay to
`/boot` and selects it via jetson-io. If jetson-io can't be scripted, it prints the manual
step: `sudo /opt/nvidia/jetson-io/jetson-io.py` → *Configure Jetson 22pin CSI Connector* →
*Camera IMX477 Dual (Arducam V3Link)*.

Remove with `sudo apt remove arducam-v3link-imx477`, then reselect a camera config in
jetson-io.

## Testing on the Jetson

```sh
modinfo nv_imx477 | grep -E '^(filename|version)'   # .../updates/arducam/..., 39.2-v3link.1
sudo dmesg | grep -i imx477                          # no "i2c read probe" errors
v4l2-ctl -d /dev/video0 --list-formats-ext           # 3840x2160, 1920x1080, 4032x3040
gst-launch-1.0 nvarguscamerasrc sensor-id=0 num-buffers=60 ! \
  'video/x-raw(memory:NVMM),width=4032,height=3040,framerate=21/1' ! fakesink
gst-launch-1.0 nvarguscamerasrc sensor-id=1 num-buffers=60 ! \
  'video/x-raw(memory:NVMM),width=1920,height=1080,framerate=60/1' ! fakesink
```

**Colour tuning:** none needed. JetPack 39.2.x ships `/var/nvidia/nvcam/settings/imx477.nito`
(NVIDIA's IMX477 ISP tuning: AWB, colour matrix, lens shading). Argus selects it through the
`RBPCV3` module badge, which this overlay keeps (`jakku_front_RBPCV3` / `jakku_rear_RBPCV3`).
Don't change the badge, or Argus falls back to generic tuning.

Arducam's packages also install `camera_overrides.isp`. It is deliberately not included: its header
says it was calibrated for an OV9782 on Xavier (2022), and an overrides file applies to every
camera on the system, on top of the `.nito`. Only try it if the colours are visibly wrong with
NVIDIA's tuning, and delete it again if it makes things worse.

## Build

**Without a Jetson** (Docker with linux/arm64, e.g. colima on Apple Silicon):

```sh
scripts/docker-build.sh 39.2.2      # or 39.2.1 / 39.2.0  ->  out/l4t-<ver>/
```

This fetches the exact `nvidia-l4t-kernel-headers` / `-oot-headers` for that release from
NVIDIA's apt repo and builds in Ubuntu 24.04 with the release-pocket gcc 13.2.0-23ubuntu4,
the compiler NVIDIA built the 39.2 kernels with. It then runs `scripts/verify.sh`:

1. Rebuilds NVIDIA's **unmodified** driver (`tests/baseline/`) and checks it is
   **byte-identical** to the `nv_imx477.ko` NVIDIA ships for that release (all code/data sections).
2. Checks the patched module's vermagic and every imported symbol CRC against that kernel and
   NVIDIA's OOT `Module.symvers`.
3. Applies the overlay with `fdtoverlay` to all Orin Nano/NX devkit base DTBs and checks it only
   adds/changes what's listed above.

Results: `out/l4t-<ver>/verify/report.txt`.

**On the Jetson** (e.g. after an L4T update):

```sh
sudo apt install nvidia-l4t-kernel-headers nvidia-l4t-kernel-oot-headers build-essential device-tree-compiler
make && make deb
```

## Layout

```
src/                 patched nv_imx477 driver + Kbuild
dts/                 V3Link dual overlay source
scripts/             docker-build.sh, verify.sh, make-deb.sh, make-v3link-overlay.py
third_party/nvidia/  vendored NVIDIA conftest + DT header (unmodified, see README there)
tests/baseline/      NVIDIA's unmodified driver per release, for the reproducibility check
```

`scripts/make-v3link-overlay.py` regenerates the overlay from NVIDIA's stock DTS, which
helps when a future L4T release changes it.

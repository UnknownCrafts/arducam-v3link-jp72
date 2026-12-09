# Vendored NVIDIA files

Copied unmodified from NVIDIA Jetson Linux r39.2.2 `public_sources.tbz2`
(`kernel_oot_modules_src.tbz2`):

| Here | Upstream path |
|---|---|
| `conftest/` | `nvidia-oot/scripts/conftest/` (`conftest.sh`, `conftest.h`, `Makefile`) |
| `dt-bindings/tegra234-p3767-0000-common.h` | `hardware/nvidia/t23x/nv-public/include/platforms/dt-bindings/` |

conftest probes the kernel headers it is pointed at, so it is not tied to one
39.2.x point release. Licenses are as stated in each file's SPDX header.

Unmodified `nv_imx477.c` / `imx477_mode_tbls.h` from NVIDIA Jetson Linux public sources
(`kernel_oot_modules_src.tbz2`, `nvidia-oot/drivers/media/i2c/`). Used only by
`scripts/verify.sh`, which rebuilds them and checks the result is byte-identical to the
`nv_imx477.ko` NVIDIA ships for that release.

- `r39.2.1/`: also identical to r39.2.0 (checked with cmp).
- `r39.2.2/`
- `r39.2.1/camera_gpio.h`: from `nvidia-oot/drivers/media/platform/tegra/camera/`; the r39.2.1 driver includes it by relative path.

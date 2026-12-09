#!/bin/bash
# Offline checks that need no Jetson. Run after `make` (docker-build.sh does this).
# usage: L4T=39.2.x verify.sh <out dir> <stock root (oot-modules + dtbs extracted)> <kernel release>
#
#  1. Rebuild NVIDIA's *unmodified* nv_imx477.c with the same toolchain/headers and
#     compare its code/data sections with the nv_imx477.ko NVIDIA ships. A match
#     proves this build environment reproduces NVIDIA's build exactly.
#  2. Patched module: vermagic matches stock; every imported symbol CRC matches
#     what the running kernel / tegra-camera export (otherwise modprobe refuses it).
#  3. Overlay: applies cleanly (fdtoverlay) to every Orin Nano/NX devkit base DTB,
#     and differs from NVIDIA's stock overlay only in the intended ways.
set -euo pipefail

OUT=$1 STOCK=$2 KREL=$3
HERE=$(cd "$(dirname "$0")/.." && pwd)
V=$OUT/verify
rm -rf "$V" && mkdir -p "$V"
STOCK_KO=$(find "$STOCK" -path '*updates/drivers/media/i2c/nv_imx477.ko' | head -1)
STOCK_TC=$(find "$STOCK" -path '*updates/drivers/media/platform/tegra/camera/tegra-camera.ko' | head -1)
KH=$(readlink -f /lib/modules/$KREL/build)
OOTH=/usr/src/nvidia/nvidia-public
fail=0
pass() { echo "PASS: $*" | tee -a "$V/report.txt"; }
bad()  { echo "FAIL: $*" | tee -a "$V/report.txt"; fail=1; }

# ---- 1. reproducibility of NVIDIA's own module ---------------------------------
mkdir -p "$V/stockbuild"
case ${L4T:-} in
    39.2.0|39.2.1) BASE=$HERE/tests/baseline/r39.2.1 ;;
    39.2.2)        BASE=$HERE/tests/baseline/r39.2.2 ;;
    *)             BASE= ;;
esac
if [[ -n $BASE ]]; then
    cp "$BASE/nv_imx477.c" "$BASE/imx477_mode_tbls.h" "$V/stockbuild/"
    # r39.2.1's driver includes "../platform/tegra/camera/camera_gpio.h" (unused).
    [[ -f $BASE/camera_gpio.h ]] && install -D -m0644 "$BASE/camera_gpio.h" "$V/platform/tegra/camera/camera_gpio.h"
else
    echo "no baseline for L4T '${L4T:-unset}'; skipping reproducibility check" | tee -a "$V/report.txt"
fi
if [[ -s $V/stockbuild/nv_imx477.c ]]; then
    cp "$HERE/src/Kbuild" "$V/stockbuild/"
    make -s ARCH=arm64 -C "$KH" M="$V/stockbuild" NV_CONFTEST_OUT="$OUT/conftest" \
        NV_OOT_HEADERS=$OOTH KBUILD_EXTRA_SYMBOLS=$OOTH/Module.symvers modules >/dev/null
    same=1
    for sec in .text .rodata .data .init.text .exit.text .rodata.str1.1 .rodata.str1.8; do
        objcopy -O binary --only-section=$sec "$STOCK_KO" "$V/a$sec" 2>/dev/null || true
        objcopy -O binary --only-section=$sec "$V/stockbuild/nv_imx477.ko" "$V/b$sec" 2>/dev/null || true
        if cmp -s "$V/a$sec" "$V/b$sec"; then echo "   $sec identical ($(stat -c%s "$V/a$sec") bytes)"
        else echo "   $sec DIFFERS"; same=0; fi
    done | tee -a "$V/report.txt"
    grep -q DIFFERS "$V/report.txt" && same=0
    [[ $same == 1 ]] && pass "unmodified NVIDIA source rebuilds byte-identical to shipped nv_imx477.ko" \
                     || bad "rebuild of NVIDIA source differs from shipped nv_imx477.ko (toolchain/header mismatch)"
fi

# ---- 2. patched module ABI ------------------------------------------------------
KO=$OUT/module/nv_imx477.ko
vm_ours=$(modinfo -F vermagic "$KO"); vm_stock=$(modinfo -F vermagic "$STOCK_KO")
[[ $vm_ours == "$vm_stock" ]] && pass "vermagic: $vm_ours" || bad "vermagic '$vm_ours' != stock '$vm_stock'"
[[ $(modinfo -F depends "$KO") == "$(modinfo -F depends "$STOCK_KO")" ]] \
    && pass "depends: $(modinfo -F depends "$KO")" || bad "depends differ"
modinfo -F version "$KO" | sed 's/^/   version: /' | tee -a "$V/report.txt"

# Exported CRCs: kernel (headers Module.symvers) + NVIDIA OOT (oot-headers Module.symvers).
cat "$KH/Module.symvers" "$OOTH/Module.symvers" | awk '{print $2, $1}' | sort -u > "$V/exports.txt"
# __versions (Ubuntu variable-length format): { u32 entry_len; u32 crc; char name[]; } padded.
objcopy -O binary --only-section=__versions "$KO" "$V/versions.bin"
python3 -I -c '
import struct, sys
d = open(sys.argv[1], "rb").read()
i = 0
while i < len(d):
    n, crc = struct.unpack_from("<II", d, i)
    if n == 0: break
    print(d[i+8:i+n].split(b"\0")[0].decode(), hex(crc))
    i += n
' "$V/versions.bin" | sort > "$V/imports.txt"
[[ -s $V/imports.txt ]] || bad "no __versions entries found"
missing=0
while read -r sym crc; do
    want=$(awk -v s="$sym" '$1==s{print $2; exit}' "$V/exports.txt")
    if [[ -z $want ]]; then echo "   $sym: not exported"; missing=1
    elif [[ $((want)) != $((crc)) ]]; then echo "   $sym: crc $crc != $want"; missing=1; fi
done < "$V/imports.txt" | tee -a "$V/report.txt"
grep -q -E 'not exported|!=' "$V/report.txt" && missing=1
[[ $missing == 0 ]] && pass "all $(wc -l < "$V/imports.txt") imported symbol CRCs match kernel/OOT exports" \
                    || bad "symbol CRC mismatch"

# ---- 3. overlay -----------------------------------------------------------------
DTBO=$OUT/tegra234-p3767-camera-p3768-imx477-dual-v3link.dtbo
STOCK_DTBO=$(find "$STOCK" -name tegra234-p3767-camera-p3768-imx477-dual.dtbo | head -1)
n=0
for base in $(find "$STOCK" -name 'tegra234-p3768-0000+p3767-*.dtb' | sort); do
    if fdtoverlay -i "$base" -o "$V/merged.dtb" "$DTBO" 2>"$V/fdtoverlay.err"; then n=$((n+1))
    else bad "overlay does not apply to $(basename "$base"): $(cat "$V/fdtoverlay.err")"; fi
done
[[ $n -gt 0 ]] && pass "overlay applies to $n Orin Nano/NX devkit base DTBs"
# Mode properties as seen in a merged tree.
dtc -q -I dtb -O dts "$V/merged.dtb" > "$V/merged.dts"
grep -c 'mode2 {' "$V/merged.dts" | xargs -I{} echo "   merged tree has {} mode2 nodes" | tee -a "$V/report.txt"
dtc -q -s -I dtb -O dts "$STOCK_DTBO" > "$V/stock-overlay.dts"
dtc -q -s -I dtb -O dts "$DTBO" > "$V/v3link-overlay.dts"
diff "$V/stock-overlay.dts" "$V/v3link-overlay.dts" > "$V/overlay.diff" || true
echo "   overlay diff vs stock: $(grep -c '^>' "$V/overlay.diff") added / $(grep -c '^<' "$V/overlay.diff") removed lines (see verify/overlay.diff)" | tee -a "$V/report.txt"
grep '^<' "$V/overlay.diff" | grep -v -E 'pix_clk_hz = "300000000"|overlay-name|fixup|phandle|= <0x[0-9a-f]+>;$|__' \
    | sed 's/^/   unexpected removal: /' | tee -a "$V/report.txt" | grep -q . && bad "overlay removes unexpected properties" || pass "overlay only adds modes/props and changes pix_clk_hz + name"

echo
[[ $fail == 0 ]] && echo "ALL CHECKS PASSED" | tee -a "$V/report.txt" || { echo "SOME CHECKS FAILED" | tee -a "$V/report.txt"; exit 1; }

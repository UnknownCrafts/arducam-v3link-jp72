#!/bin/bash
# Package out/module/nv_imx477.ko + the V3Link overlay into a .deb.
# usage: make-deb.sh <out dir> <kernel release, e.g. 6.8.12-1029-tegra>
# env:   KPKG_VER  exact nvidia-l4t-kernel version to depend on
#                  (default: whatever is installed, when run on the Jetson)
set -euo pipefail

OUT=$(cd "$1" && pwd)
KREL=$2
KO=$OUT/module/nv_imx477.ko
DTBO=$OUT/tegra234-p3767-camera-p3768-imx477-dual-v3link.dtbo
OVERLAY_NAME="Camera IMX477 Dual (Arducam V3Link)"
PKG=arducam-v3link-imx477
MODVER=$(sed -n 's/^MODULE_VERSION("\(.*\)");/\1/p' "$(dirname "$0")/../src/nv_imx477.c")

[[ -f $KO && -f $DTBO ]] || { echo "build first (make)"; exit 1; }

KPKG_VER=${KPKG_VER:-$(dpkg-query -W -f='${Version}' nvidia-l4t-kernel 2>/dev/null || true)}
[[ -n $KPKG_VER ]] || { echo "set KPKG_VER to the target nvidia-l4t-kernel version"; exit 1; }
# 6.8.12-tegra-39.2.2-20261112230500 -> 39.2.2
L4T=$(echo "$KPKG_VER" | sed -E 's/.*-tegra-([0-9.]+)-.*/\1/')
VERSION="${MODVER}+l4t${L4T}"

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT

install -D -m 0644 "$KO" "$ROOT/lib/modules/$KREL/updates/arducam/nv_imx477.ko"
install -D -m 0644 "$DTBO" "$ROOT/boot/$(basename "$DTBO")"
install -d "$ROOT/etc/depmod.d"
# Prefer this build over NVIDIA's updates/drivers/media/i2c/nv_imx477.ko
# without touching a file owned by nvidia-l4t-kernel-oot-modules.
echo "override nv_imx477 $KREL updates/arducam" > "$ROOT/etc/depmod.d/$PKG.conf"

install -d "$ROOT/DEBIAN"
cat > "$ROOT/DEBIAN/control" <<EOF
Package: $PKG
Version: $VERSION
Architecture: arm64
Maintainer: local build <root@localhost>
Depends: nvidia-l4t-kernel (= $KPKG_VER), nvidia-l4t-kernel-oot-modules (= $KPKG_VER), nvidia-l4t-jetson-io
Section: kernel
Priority: optional
Description: Arducam V3Link IMX477 support for Jetson Linux $L4T (JetPack 7.2)
 NVIDIA nv_imx477 driver with Arducam's 4032x3040 mode, plus a dual-camera
 overlay for the Orin Nano/NX developer kit (p3768) with the V3Link
 320 MHz pixel clock. Overlay name in jetson-io: "$OVERLAY_NAME".
EOF

cat > "$ROOT/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
[ "\$1" = configure ] || exit 0
depmod -a $KREL
echo
echo "nv_imx477 ($MODVER) installed for kernel $KREL."
JIO=/opt/nvidia/jetson-io/config-by-hardware.py
LOG=/var/log/$PKG-jetson-io.log
# Header number of the CSI connector, e.g. "Header 2: Jetson 22pin CSI Connector".
HDR=\$(\$JIO -l 2>>\$LOG | sed -n 's/^Header \([0-9]*\)[^:]*: Jetson 22pin CSI Connector\$/\1/p' | head -1)
if [ -n "\$HDR" ] && \$JIO -n "\$HDR=$OVERLAY_NAME" >>\$LOG 2>&1; then
    echo "Enabled \"$OVERLAY_NAME\" on header \$HDR via jetson-io. Reboot to use the cameras."
else
    echo "Could not enable the overlay automatically (details: \$LOG)."
    echo "Enable it with:  sudo /opt/nvidia/jetson-io/jetson-io.py"
    echo "  -> Configure Jetson 22pin CSI Connector -> \"$OVERLAY_NAME\""
fi
exit 0
EOF

cat > "$ROOT/DEBIAN/postrm" <<EOF
#!/bin/sh
set -e
depmod -a $KREL || true
if [ "\$1" = remove ] || [ "\$1" = purge ]; then
    echo "Removed the V3Link nv_imx477; NVIDIA's stock module is active again after reboot."
    echo "jetson-io keeps its generated DTB; reselect a camera config in jetson-io if needed."
fi
exit 0
EOF
chmod 0755 "$ROOT/DEBIAN/postinst" "$ROOT/DEBIAN/postrm"

DEB="$OUT/${PKG}_${VERSION}_arm64.deb"
dpkg-deb --root-owner-group -Zxz --build "$ROOT" "$DEB" >/dev/null
echo "built $DEB"

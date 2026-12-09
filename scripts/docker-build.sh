#!/bin/bash
# Build module + overlay + .deb for a Jetson Linux 39.2.x release without a Jetson.
# usage: scripts/docker-build.sh [L4T version, default 39.2.2]
# Needs Docker able to run linux/arm64 (native on Apple Silicon).
set -euo pipefail

L4T=${1:-39.2.2}
HERE=$(cd "$(dirname "$0")/.." && pwd)
CACHE=$HERE/.cache/l4t-$L4T
REPO=https://repo.download.nvidia.com/jetson/som
DEST=$HERE/out/l4t-$L4T
mkdir -p "$CACHE" "$DEST"

# Resolve exact package files for this release from NVIDIA's apt index.
INDEX=$CACHE/Packages
[[ -s $INDEX ]] || curl -fsSL "$REPO/dists/r${L4T%.*}/main/binary-arm64/Packages" -o "$INDEX"
fetch() {  # fetch <package>
    local f
    f=$(awk -v p="$1" -v l="-tegra-$L4T-" '
        /^Package: /{pkg=$2} /^Version: /{ver=$2}
        /^Filename: /{ if (pkg==p && index(ver,l)) print $2 }' "$INDEX" | head -1)
    [[ -n $f ]] || f=$(awk -v p="$1" -v l="$L4T-" '
        /^Package: /{pkg=$2} /^Version: /{ver=$2}
        /^Filename: /{ if (pkg==p && index(ver,l)==1) print $2 }' "$INDEX" | head -1)
    [[ -n $f ]] || { echo "no $1 for L4T $L4T in $REPO" >&2; exit 1; }
    [[ -s $CACHE/$(basename "$f") ]] || curl -fsSL "$REPO/$f" -o "$CACHE/$(basename "$f")"
    basename "$f"
}
HDR=$(fetch nvidia-l4t-kernel-headers)
OOTH=$(fetch nvidia-l4t-kernel-oot-headers)
OOTM=$(fetch nvidia-l4t-kernel-oot-modules)
DTBS=$(fetch nvidia-l4t-kernel-dtbs)
KPKG_VER=$(echo "$HDR" | sed -E 's/^nvidia-l4t-kernel-headers_(.*)_arm64\.deb$/\1/')
echo "L4T $L4T -> nvidia-l4t-kernel $KPKG_VER"

docker run --rm --platform linux/arm64 \
    -v "$HERE":/src:ro -v "$CACHE":/cache:ro -v "$DEST":/out \
    -e HDR="$HDR" -e OOTH="$OOTH" -e OOTM="$OOTM" -e DTBS="$DTBS" -e KPKG_VER="$KPKG_VER" -e L4T="$L4T" \
    ubuntu:noble-20240423 bash -euo pipefail -c '
        export DEBIAN_FRONTEND=noninteractive
        # NVIDIA built the 39.2 kernel with the 24.04 *release* gcc (13.2.0-23ubuntu4,
        # see CONFIG_CC_VERSION_TEXT); use only the release pocket to get exactly that.
        printf "Types: deb\nURIs: http://ports.ubuntu.com/ubuntu-ports/\nSuites: noble\nComponents: main universe\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n" \
            > /etc/apt/sources.list.d/ubuntu.sources
        apt-get update -qq
        apt-get install -y -qq --no-install-recommends \
            gcc-13 gcc make bc flex bison libelf-dev libssl-dev kmod cpp \
            device-tree-compiler dpkg-dev binutils python3 >/dev/null
        gcc --version | head -1
        # Extract via staging: dpkg -x straight into / would replace the merged-/usr
        # /lib symlink with a directory and break the dynamic loader.
        for d in $HDR $OOTH; do
            rm -rf /tmp/x && dpkg -x /cache/$d /tmp/x
            tar -C /tmp/x -cf - . | tar -C / -xf - --keep-directory-symlink
        done
        grep CONFIG_CC_VERSION_TEXT /usr/src/linux-headers-*/3rdparty/canonical/linux-noble/.config
        mkdir -p /stock && dpkg -x /cache/$OOTM /stock && dpkg -x /cache/$DTBS /stock
        KREL=$(ls /lib/modules | grep tegra | head -1)
        echo "kernel release: $KREL"
        cp -r /src /build && cd /build && rm -rf out .cache
        make OUT=/build/out KREL=$KREL KERNEL_HEADERS=$(readlink -f /lib/modules/$KREL/build)
        KPKG_VER=$KPKG_VER ./scripts/make-deb.sh /build/out $KREL
        L4T=$L4T ./scripts/verify.sh /build/out /stock $KREL
        rm -rf /out/* && cp -r /build/out/*.deb /build/out/*.dtbo /build/out/module/nv_imx477.ko /build/out/verify /out/
    '
echo "artifacts in $DEST"

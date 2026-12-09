# SPDX-License-Identifier: GPL-2.0-only
#
# Build the Arducam V3Link IMX477 driver + overlay for Jetson Linux 39.2 (JetPack 7.2).
#
# On a Jetson (needs: sudo apt install nvidia-l4t-kernel-headers nvidia-l4t-kernel-oot-headers
#                     build-essential device-tree-compiler):
#     make            # module + overlay into out/
#     make deb        # installable .deb into out/
#
# Anywhere else, use scripts/docker-build.sh, which fetches the headers for a given L4T release.

KREL           ?= $(shell uname -r)
KERNEL_HEADERS ?= /lib/modules/$(KREL)/build
OOT_HEADERS    ?= /usr/src/nvidia/nvidia-public
OUT            ?= $(CURDIR)/out
ifeq ($(origin CC),default)
CC := gcc
endif
LD             ?= ld
CPP            ?= cpp
DTC            ?= dtc

CONFTEST_OUT := $(OUT)/conftest
MODULE_OUT   := $(OUT)/module
DTS          := dts/tegra234-p3767-camera-p3768-imx477-dual-v3link.dts
DTBO         := $(OUT)/$(notdir $(DTS:.dts=.dtbo))

.PHONY: all module dtbo conftest deb clean check-inputs

all: module dtbo

check-inputs:
	@test -f $(KERNEL_HEADERS)/Makefile || { echo "kernel headers not found at $(KERNEL_HEADERS) (install nvidia-l4t-kernel-headers)"; exit 1; }
	@test -f $(OOT_HEADERS)/Module.symvers || { echo "NVIDIA OOT headers not found at $(OOT_HEADERS) (install nvidia-l4t-kernel-oot-headers)"; exit 1; }

$(CONFTEST_OUT)/nvidia/conftest/headers.h: | check-inputs
	mkdir -p $(CONFTEST_OUT)/nvidia
	cp third_party/nvidia/conftest/* $(CONFTEST_OUT)/nvidia/
	$(MAKE) ARCH=arm64 \
		src=$(CONFTEST_OUT)/nvidia obj=$(CONFTEST_OUT)/nvidia \
		CC="$(CC)" LD="$(LD)" \
		NV_KERNEL_SOURCES=$(KERNEL_HEADERS) \
		NV_KERNEL_OUTPUT=$(KERNEL_HEADERS) \
		-f $(CONFTEST_OUT)/nvidia/Makefile

conftest: $(CONFTEST_OUT)/nvidia/conftest/headers.h

module: conftest
	mkdir -p $(MODULE_OUT)
	cp src/Kbuild src/nv_imx477.c src/imx477_mode_tbls.h $(MODULE_OUT)/
	$(MAKE) ARCH=arm64 CC="$(CC)" LD="$(LD)" -C $(KERNEL_HEADERS) M=$(MODULE_OUT) \
		NV_CONFTEST_OUT=$(CONFTEST_OUT) \
		NV_OOT_HEADERS=$(OOT_HEADERS) \
		KBUILD_EXTRA_SYMBOLS=$(OOT_HEADERS)/Module.symvers \
		modules
	@echo "built $(MODULE_OUT)/nv_imx477.ko"

dtbo: $(DTBO)

$(DTBO): $(DTS) third_party/nvidia/dt-bindings/tegra234-p3767-0000-common.h | check-inputs
	mkdir -p $(OUT)
	$(CPP) -nostdinc -undef -D__DTS__ -x assembler-with-cpp \
		-I third_party/nvidia \
		-I $(KERNEL_HEADERS)/include \
		-I $(OOT_HEADERS)/include \
		$(DTS) -o $(OUT)/v3link.pp.dts
	$(DTC) -@ -q -I dts -O dtb -o $@ $(OUT)/v3link.pp.dts
	@echo "built $@"

deb: all
	./scripts/make-deb.sh "$(OUT)" "$(KREL)"

clean:
	rm -rf $(OUT)

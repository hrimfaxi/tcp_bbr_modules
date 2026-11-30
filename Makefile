# BBRv3 (bbr3) backport module - build against any prepared kernel tree.
#
# Usage:
#   make                      # against /lib/modules/$(uname -r)/build
#   make KDIR=/path/to/linux  # against a specific (prepared) kernel tree
#   make KDIR=... ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu-
#
# The build first runs gen_kconfig.py, which test-compiles the probes in
# kapi_checklist against KDIR and writes kernel_config.h (HAVE_* macros).
# tcp_bbr3.c + bbr_compat.h adapt purely on those macros.

# DKMS invokes make with KERNELRELEASE=$kernelver, which can differ from
# uname -r (e.g. building for a newly installed kernel before reboot).
KDIR           ?= $(if $(KERNELRELEASE),/lib/modules/$(KERNELRELEASE)/build,/lib/modules/$(shell uname -r)/build)
PWD            := $(shell pwd)

# Kernels built with clang (CachyOS, and any distro kernel built with LLVM) bake
# clang-only flags into the module build (-mllvm, -fsplit-lto-unit), and gcc
# aborts on them, so a bare `make` could not build anything there. kbuild
# selects the clang toolchain with LLVM=1, so match the target kernel's compiler
# family unless the caller already set LLVM= themselves.
ifeq ($(LLVM),)
KERNEL_CC_IS_CLANG := $(shell grep -qs '^CONFIG_CC_IS_CLANG=y' $(KDIR)/.config $(KDIR)/include/config/auto.conf $(if $(KERNELRELEASE),/boot/config-$(KERNELRELEASE)) 2>/dev/null && echo 1)
LLVM           := $(if $(KERNEL_CC_IS_CLANG),1)
endif

# Empty unless the target kernel (or the caller) asks for clang.
LLVM_ARG       := $(if $(filter 1,$(LLVM)),LLVM=1)
CROSS_ARG      := $(if $(CROSS_COMPILE),-x $(CROSS_COMPILE),)

# Compiler used for the probes; must match the toolchain kbuild uses.
CC_PROBE       ?= $(if $(filter 1,$(LLVM)),clang,$(CROSS_COMPILE)gcc)
PROBE_J        ?= $(shell nproc 2>/dev/null || echo 4)
PROBE_ARCH     := $(if $(ARCH),-a $(ARCH),)

obj-m          := tcp_nanqinlang.o tcp_tsunami.o tcp_bbrplus.o tcp_brutal.o tcp_bbr1.o tcp_bbr3.o
ccflags-y      := -I$(src)

KBUILD_VARS    := $(if $(ARCH),ARCH=$(ARCH),) $(if $(CROSS_COMPILE),CROSS_COMPILE=$(CROSS_COMPILE),) $(LLVM_ARG)

.PHONY: all modules probe clean distclean

all: modules

kernel_config.h: kapi_checklist gen_kconfig.py
	python3 gen_kconfig.py $(KDIR) $@ $(CC_PROBE) kapi_checklist -j $(PROBE_J) $(PROBE_ARCH) $(CROSS_ARG)

probe: kernel_config.h

modules: kernel_config.h
	$(MAKE) -C $(KDIR) M=$(PWD) $(KBUILD_VARS) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

distclean: clean
	rm -f kernel_config.h

dkms:
	dkms add .
	dkms install tcp_bbr_modules/1.0

dkms-remove:
	dkms remove tcp_bbr_modules/1.0 --all

# Run from the repository root. Keep the privileged probe inside QEMU.
ARCH ?= x86
OUT := .local/bpf/$(ARCH)
MOON_HOME ?= $(HOME)/.moon
BPFTOOL ?= bpftool
CLANG ?= clang
BPF_FLAGS ?= -I/usr/include/$(shell gcc -dumpmachine)
GUEST_FLAGS ?=
QEMU ?= qemu-system-x86_64
MACHINE ?= -machine q35 -cpu max
CONSOLE ?= ttyS0
MODULES ?=
CORE := $(MOON_HOME)/lib/core/_build/native/release/bundle

.PHONY: guest run
guest: $(OUT)/init

$(OUT):
	mkdir -p $@

$(OUT)/trace.bpf.o: lab/bpf/trace.bpf.c lab/bpf/event.h | $(OUT)
	$(CLANG) -target bpf -mcpu=v2 -D__TARGET_ARCH_$(ARCH) -O2 -g $(BPF_FLAGS) -c $< -o $@

$(OUT)/trace.skel.h: $(OUT)/trace.bpf.o
	$(BPFTOOL) gen skeleton $< > $@

$(OUT)/accounting.c: lab/bpf/accounting.mbt | $(OUT)
	$(MOON_HOME)/bin/moonc build-package $< -pkg lab -pkg-type foreign_library -target native -std-path $(CORE) -o $(OUT)/lab.core
	$(MOON_HOME)/bin/moonc link-core $(OUT)/lab.core -main lab -target native -o $@

$(OUT)/init: lab/bpf/guest.c agent/linux.c $(OUT)/accounting.c $(OUT)/trace.skel.h
	$(CC) -O2 -static -ffunction-sections -fdata-sections -I$(OUT) -I$(MOON_HOME)/include $(GUEST_FLAGS) $(filter %.c,$^) -Wl,--gc-sections -lbpf -lelf -lz -o $@

run: guest
	test -f "$(KERNEL)"
	mkdir -p $(OUT)/root
	cp $(OUT)/init $(OUT)/root/
	touch $(OUT)/root/insight-lab
	$(RM) $(OUT)/root/*.ko
	$(if $(MODULES),cp $(MODULES) $(OUT)/root/)
	cd $(OUT)/root && find . | cpio -o -H newc > ../guest.cpio
	timeout 180 $(QEMU) $(MACHINE) -m 512 -smp 2 -nodefaults -display none -serial stdio -nic none -no-reboot -kernel $(KERNEL) -initrd $(OUT)/guest.cpio -append "console=$(CONSOLE) quiet panic=1" > $(OUT)/serial.log
	cat $(OUT)/serial.log
	grep -q '^INSIGHT_LAB_PASS' $(OUT)/serial.log

.DELETE_ON_ERROR:

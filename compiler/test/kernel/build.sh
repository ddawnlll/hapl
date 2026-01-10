#!/bin/bash
set -e

# Configuration
KERNEL_DIR="test/kernel"
BUILD_DIR="${KERNEL_DIR}/_haplbuild"
ISO_DIR="${KERNEL_DIR}/iso"
OUTPUT_ISO="${KERNEL_DIR}/kernel.iso"

# 1. Clean
echo "[*] Cleaning..."
rm -rf ${BUILD_DIR} ${ISO_DIR} ${OUTPUT_ISO}
mkdir -p ${BUILD_DIR}

# 2. Assemble Multiboot Stub (boot.o)
echo "[*] Assembling boot.asm (32-bit)..."
if command -v nasm >/dev/null; then
    nasm -f elf32 ${KERNEL_DIR}/boot.asm -o ${BUILD_DIR}/boot.o
else
    echo "Error: nasm not found. Please install it (sudo apt install nasm)."
    exit 1
fi

# 3. Compile HAPL to Zig (vga_kernel.zig)
echo "[*] Compiling HAPL to Zig..."
# Explicitly output to the build directory so it exists for the next step
# Note: HAPL generates i64 by default for Int, which is fine on 32-bit (just 2 registers)
make ctr-run ARGS="--emit-zig ${KERNEL_DIR}/vga_kernel.hapl -o ${BUILD_DIR}/vga_kernel.zig"

# Copy mem.zig to build dir so the generated zig file can import it
cp ${KERNEL_DIR}/mem.zig ${BUILD_DIR}/

# Patch vga_kernel.zig to use 'export' for kmain so it's visible to the linker
sed -i 's/pub fn kmain/export fn kmain/' ${BUILD_DIR}/vga_kernel.zig

# 4. Compile Zig to Object (vga_kernel.o) inside Container
echo "[*] Compiling Zig to Object (in container)..."
# Target x86-freestanding (32-bit)
# -fno-stack-check: Disable stack probing (no __zig_probe_stack)
# -OReleaseSafe or -OReleaseSmall: Avoid debug code that needs memset/memcpy
# -fno-builtin: Don't use builtin libc functions
docker run --rm \
    -v "$PWD:/home/opam/app:Z" \
    -w /home/opam/app \
    haplc:dev \
    zig build-obj ${BUILD_DIR}/vga_kernel.zig -target x86-freestanding -I ${BUILD_DIR} -femit-bin=${BUILD_DIR}/vga_kernel.o -fno-stack-check -OReleaseSmall

# 5. Link Kernel (kernel.bin)
echo "[*] Linking kernel.bin (32-bit)..."
ld -n -m elf_i386 -T ${KERNEL_DIR}/linker.ld -o ${BUILD_DIR}/kernel.bin ${BUILD_DIR}/boot.o ${BUILD_DIR}/vga_kernel.o

# 6. Create ISO (Optional)
echo "[*] Creating ISO..."
mkdir -p ${ISO_DIR}/boot/grub
cp ${BUILD_DIR}/kernel.bin ${ISO_DIR}/boot/
cp ${KERNEL_DIR}/grub.cfg ${ISO_DIR}/boot/grub/

if command -v grub-mkrescue >/dev/null; then
    grub-mkrescue -o ${OUTPUT_ISO} ${ISO_DIR}
    echo "[SUCCESS] Kernel ISO created at ${OUTPUT_ISO}"
else
    echo "[WARNING] grub-mkrescue not found. Skipping ISO creation."
    echo "You can strict boot the kernel binary directly with QEMU."
fi

echo ""
echo "To boot directly with QEMU:"
echo "  qemu-system-i386 -kernel ${BUILD_DIR}/kernel.bin"
echo ""

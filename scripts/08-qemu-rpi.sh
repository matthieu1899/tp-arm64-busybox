#!/usr/bin/env bash
# Démarre le système dans QEMU en émulant un VRAI Raspberry Pi 3B (-M raspi3b) :
# SoC BCM2837, UART PL011, contrôleur USB DWC2, carte réseau USB.
# QEMU n'exécute pas le firmware du GPU (il ne lit donc pas config.txt) : on lui donne
# directement noyau, Device Tree et initramfs.
#
# Console : sur le Pi 3, le Device Tree attribue l'UART PL011 (ttyAMA0) au Bluetooth,
# et le mini UART (ttyS0) a besoin d'une horloge fournie par le firmware, absente dans
# QEMU. On applique donc nous-mêmes l'overlay "disable-bt" (comme le ferait le firmware
# avec la ligne dtoverlay=disable-bt de config.txt) pour rendre le PL011 à la console.
# Quitter QEMU : Ctrl-A puis X
set -euo pipefail
source "$(dirname "$0")/env.sh"

OUT_RPI="$OUT/rpi"
HOST_PORT="${HOST_PORT:-8080}"
DTB="$OUT_RPI/bcm2710-rpi-3-b.dtb"
DTB_QEMU="$OUT_RPI/bcm2710-rpi-3-b-qemu.dtb"

# Device Tree du Pi 3B + overlay disable-bt (fdtoverlay : paquet device-tree-compiler)
fdtoverlay -i "$DTB" -o "$DTB_QEMU" "$OUT_RPI/overlays/disable-bt.dtbo"

exec qemu-system-aarch64 \
  -M raspi3b -m 1G \
  -nographic -no-reboot \
  -kernel "$OUT_RPI/kernel8.img" \
  -dtb "$DTB_QEMU" \
  -initrd "$OUT/initramfs.cpio.gz" \
  -append "console=ttyAMA0,115200 rdinit=/init panic=5" \
  -drive file="$OUT_RPI/sdcard.img",if=sd,format=raw \
  -netdev user,id=net0,hostfwd=tcp::"$HOST_PORT"-:80 \
  -device usb-net,netdev=net0

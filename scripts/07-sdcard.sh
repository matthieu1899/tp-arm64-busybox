#!/usr/bin/env bash
# Prépare l'image de carte SD du Raspberry Pi : une partition FAT32 de boot contenant
# le firmware, le noyau, les Device Trees, l'initramfs (inchangé depuis la semaine 2)
# et les fichiers config.txt / cmdline.txt.
# Aucun droit root nécessaire : mtools écrit directement dans l'image, sans la monter.
set -euo pipefail
source "$(dirname "$0")/env.sh"
export PATH="$PATH:/usr/sbin:/sbin"   # mkfs.vfat et sfdisk sont dans /usr/sbin
export MTOOLS_SKIP_CHECK=1

OUT_RPI="$OUT/rpi"
FW_DIR="$DL/rpi-firmware"
FW_URL="https://github.com/raspberrypi/firmware/raw/${RPI_FW_REF:-stable}/boot"
IMG="$OUT_RPI/sdcard.img"
BOOT="$OUT_RPI/boot.vfat"
IMG_MB=256          # taille en puissance de 2 : exigé par QEMU pour une carte SD
PART_START=2048     # début de la partition à 1 Mio (secteurs de 512 o)
PART_MB=$((IMG_MB - 1))

[ -f "$OUT_RPI/kernel8.img" ] || { echo "Lancer d'abord 06-rpi-kernel.sh"; exit 1; }
[ -f "$OUT/initramfs.cpio.gz" ] || { echo "Lancer d'abord 03-rootfs.sh et 04-initramfs.sh"; exit 1; }

# 1. Firmware du GPU (chargeur de démarrage fourni par la fondation Raspberry Pi)
#    bootcode.bin/start.elf/fixup.dat : Pi 3 ; start4.elf/fixup4.dat : Pi 4
mkdir -p "$FW_DIR"
for f in bootcode.bin start.elf fixup.dat start4.elf fixup4.dat LICENCE.broadcom; do
  [ -f "$FW_DIR/$f" ] || wget -q -O "$FW_DIR/$f" "$FW_URL/$f"
done
( cd "$FW_DIR" && sha256sum -- * > "$TOP/configs/rpi-firmware.sha256" )   # traçabilité

# 2. Système de fichiers FAT32 de la partition de boot
rm -f "$BOOT" "$IMG"
mkfs.vfat -F 32 -n BOOT -C "$BOOT" $((PART_MB * 1024)) >/dev/null
mcopy -i "$BOOT" \
  "$FW_DIR"/bootcode.bin "$FW_DIR"/start.elf "$FW_DIR"/fixup.dat \
  "$FW_DIR"/start4.elf "$FW_DIR"/fixup4.dat "$FW_DIR"/LICENCE.broadcom \
  "$OUT_RPI"/kernel8.img "$OUT_RPI"/*.dtb \
  "$OUT"/initramfs.cpio.gz \
  "$TOP"/files/rpi/config.txt "$TOP"/files/rpi/cmdline.txt \
  ::/
mmd -i "$BOOT" ::/overlays
mcopy -i "$BOOT" "$OUT_RPI"/overlays/*.dtbo ::/overlays/

# 3. Image disque complète : table de partitions MBR + la partition FAT32
truncate -s "${IMG_MB}M" "$IMG"
echo "start=$PART_START, type=c, bootable" | sfdisk -q "$IMG"
dd if="$BOOT" of="$IMG" bs=512 seek="$PART_START" conv=notrunc status=none
rm -f "$BOOT"

echo
sfdisk -l "$IMG" | tail -2
mdir -i "$IMG@@1048576" ::/ | grep -v -e '^$' -e 'dtb' | head -20
echo "== Image SD prête : $IMG ($IMG_MB Mo) =="
echo "   Sur un vrai Pi : l'écrire sur la carte avec Raspberry Pi Imager ou balenaEtcher."

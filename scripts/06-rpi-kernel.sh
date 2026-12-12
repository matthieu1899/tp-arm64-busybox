#!/usr/bin/env bash
# Compile le noyau OFFICIEL Raspberry Pi (github.com/raspberrypi/linux) pour arm64
# + les Device Trees (.dtb) et overlays. Cible : Pi 3, Pi 4, Pi Zero 2 (et QEMU -M raspi3b).
set -euo pipefail
source "$(dirname "$0")/env.sh"

RPI_KERNEL_BRANCH="${RPI_KERNEL_BRANCH:-rpi-6.12.y}"
SRC="$BUILD/linux-rpi"
SAVED_CONFIG="$TOP/configs/kernel-rpi.config"
OUT_RPI="$OUT/rpi"
mkdir -p "$OUT_RPI/overlays"

# 1. Sources officielles (clone superficiel : seulement le dernier commit de la branche)
if [ ! -d "$SRC" ]; then
  git clone --depth=1 --branch "$RPI_KERNEL_BRANCH" https://github.com/raspberrypi/linux.git "$SRC"
fi
COMMIT="$(git -C "$SRC" rev-parse HEAD)"
echo "Noyau Raspberry Pi : branche $RPI_KERNEL_BRANCH, commit $COMMIT"
echo "$RPI_KERNEL_BRANCH $COMMIT" > "$TOP/configs/kernel-rpi.commit"   # traçabilité

cd "$SRC"
KMAKE=(make ARCH="$KARCH" CROSS_COMPILE="$CROSS_COMPILE")

# 2. Configuration : defconfig officiel des Pi 3/4 en 64 bits, sans modules
if [ -f "$SAVED_CONFIG" ]; then
  cp "$SAVED_CONFIG" .config
else
  "${KMAKE[@]}" bcm2711_defconfig
  ./scripts/config \
    --disable MODULES \
    --enable BLK_DEV_INITRD --enable RD_GZIP \
    --enable DEVTMPFS \
    --enable SERIAL_AMBA_PL011 --enable SERIAL_AMBA_PL011_CONSOLE \
    --enable USB_USBNET \
    --enable USB_NET_CDCETHER \
    --enable USB_NET_SMSC95XX \
    --enable USB_LAN78XX \
    --enable BCMGENET \
    --set-str LOCALVERSION "-tp-arm64"
  # CDCETHER : carte réseau USB émulée par QEMU ; SMSC95XX : Pi 3B ;
  # LAN78XX : Pi 3B+ ; BCMGENET : Pi 4
fi
"${KMAKE[@]}" olddefconfig

# 3. Compilation du noyau + des Device Trees
time "${KMAKE[@]}" -j"$JOBS" Image dtbs

# 4. Récupération des fichiers pour la partition de boot
cp arch/arm64/boot/Image "$OUT_RPI/kernel8.img"
cp arch/arm64/boot/dts/broadcom/bcm2710-rpi-*.dtb \
   arch/arm64/boot/dts/broadcom/bcm2711-rpi-*.dtb "$OUT_RPI/"
cp arch/arm64/boot/dts/overlays/*.dtbo "$OUT_RPI/overlays/"
cp .config "$SAVED_CONFIG"

echo
ls -lh "$OUT_RPI/kernel8.img"
ls "$OUT_RPI"/*.dtb
echo "== Noyau Raspberry Pi prêt dans $OUT_RPI (config sauvegardée dans configs/) =="

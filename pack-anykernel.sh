#!/bin/sh
# Pack the built kernel into a flashable AnyKernel3 zip.
#
# Usage: ./pack-anykernel.sh [kernel-image]
# Default kernel image: out/arch/arm64/boot/Image.gz-dtb
# Output: AnyKernel3-surya-<kernel-release>.zip in the repo root.
set -e
cd "$(dirname "$0")"
ROOT=$(pwd)
KERNEL=${1:-out/arch/arm64/boot/Image.gz-dtb}
if [ ! -f "$KERNEL" ]; then
  echo "Kernel image tidak ditemukan: $KERNEL" >&2
  exit 1
fi
REL=$(head -n 1 out/include/config/kernel.release 2>/dev/null || echo unknown)
OUT="AnyKernel3-surya-${REL}.zip"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM
cp -a anykernel3/. "$TMP"/
cp "$KERNEL" "$TMP/Image.gz-dtb"
# dtb.img sengaja TIDAK ikut zip: tidak ada partisi dtb di layout stock
# surya (ABL mengambil DTB dari section dtb di boot.img), jadi flash
# dtb.img selalu berujung "dtb partition not found". Cukup dtbo.img
# yang di-flash AK3 ke partisi dtbo via write_boot/flash_generic.
for img in dtbo.img; do
  if [ -f "$ROOT/$img" ]; then
    cp "$ROOT/$img" "$TMP/$img"
  else
    echo "Peringatan: $img tidak ada di root — jalankan ./pack-dtimg.sh untuk menyertakannya" >&2
  fi
done
sed -i "s/^kernel.string=.*/kernel.string=Surya Kernel $REL/" "$TMP/anykernel.sh"
(cd "$TMP" && zip -qr "$ROOT/$OUT" . -x '.*')
echo "Zip dibuat: $OUT"
unzip -l "$ROOT/$OUT" | grep -E 'Image.gz-dtb|dtb.img|dtbo.img|anykernel.sh|update-binary' || true

#!/bin/sh
# Build dtb.img + dtbo.img seperti skema partisi stock Xiaomi surya.
#
# Stock memakai: dtb.img = semua .dtb (base SoC + board QCOM) digabung polos,
# dtbo.img = DT-table (magic 0xd7b7ab1e) berisi overlay .dtbo.
# Itu hanya terbuild bila CONFIG_BUILD_ARM64_DT_OVERLAY=y, sedangkan defconfig
# stock mematikannya — build resmi Xiaomi men-toggle-nya hanya untuk langkah
# ini. Script ini melakukan hal yang sama: toggle di out/.config, build,
# pack kedua image, lalu restore out/.config.
# Kernel/AnyKernel (Image.gz-dtb mode standalone) tidak berubah.
#
# PERINGATAN v14: entry overlay surya (sdmmagpie-external-codec-idp 0x22/1 dan
# sdmmagpie-idp 0x22/0) di dtbo.img yang di-ship HARUS blob stock (dari
# prebuilts/dtbo.img spek). Overlay custom kita (graft+fixup clone) lolos
# cek fixup tapi bikin layar putih->mati di device; sumber bedanya belum
# terisolasi. Setelah pack-dtimg.sh, replace entry 13/14 dtbo.img dengan
# blob stock e7/e27 sebelum pack zip (lihat commit v14). Jangan ship
# overlay custom untuk surya sampai diff display vs stock terisolasi.
# Catatan overlay: dtc in-tree (1.4.4) tidak bisa mengompilasi overlay
# bergaya external-label (butuh dukungan __fixups__, dtc >= 1.5).
# Script memakai dtc eksternal untuk overlay:
#   DTC_NEW=/tmp/dtc-1.7.0/dtc   (override via env DTC_NEW)
# Base .dtb tetap dibangun kbuild seperti biasa (sudah termasuk __symbols__).
#
# Prasyarat: out/ sudah terkonfigurasi (vendor/surya-perf_defconfig).
# Toolchain bisa di-override via env: CROSS_COMPILE, PROTON, HOSTCC, DTC_NEW.
# Output: dtb.img dan dtbo.img di repo root.
set -e
cd "$(dirname "$0")"

PROTON=${PROTON:-/tmp/proton-clang}
CROSS_COMPILE=${CROSS_COMPILE:-/tmp/target-bin/aarch64-linux-gnu-}
HOSTCC=${HOSTCC:-/tmp/hosttools/bin/hostgcc}
DTC_NEW=${DTC_NEW:-/tmp/dtc-1.7.0/dtc}
DTBO_PAD=${DTBO_PAD:-8388608}   # samakan dengan ukuran file stock (8 MiB); 0 = tanpa pad
export PATH="/tmp/hosttools/bc-install/bin:$PATH"

M="make O=out ARCH=arm64 CROSS_COMPILE=$CROSS_COMPILE CROSS_COMPILE_ARM32=$PROTON/bin/arm-linux-gnueabi- CC=$PROTON/bin/clang LD=$PROTON/bin/ld.lld AR=$PROTON/bin/llvm-ar NM=$PROTON/bin/llvm-nm OBJCOPY=$PROTON/bin/llvm-objcopy OBJDUMP=$PROTON/bin/llvm-objdump STRIP=$PROTON/bin/llvm-strip HOSTCC=$HOSTCC"
CPP="$PROTON/bin/clang -E -nostdinc -Iarch/arm64/boot/dts -Iarch/arm64/boot/dts/include -Iinclude -undef -D__DTS__ -x assembler-with-cpp"
DTC_FLAGS="-Wno-unit_address_vs_reg -Wno-simple_bus_reg -Wno-unit_address_format -Wno-pci_bridge -Wno-pci_device_bus_num -Wno-pci_device_reg"

SRC=arch/arm64/boot/dts/qcom
QCOM_OUT=out/arch/arm64/boot/dts/qcom

if [ ! -f out/.config ]; then
  echo "out/.config tidak ada — konfigurasi dulu: make O=out ARCH=arm64 vendor/surya-perf_defconfig" >&2
  exit 1
fi
if [ ! -x "$DTC_NEW" ]; then
  echo "dtc eksternal tidak ditemukan: $DTC_NEW" >&2
  echo "butuh dtc >= 1.5 (dukungan __fixups__); set env DTC_NEW ke binary dtc yang benar" >&2
  exit 1
fi

cp out/.config out/.config.dtsimgbak
restore_config() {
  mv -f out/.config.dtsimgbak out/.config
  # mv menua-timestamp-kan .config di bawah auto.conf hasil build overlay
  # sebelumnya; tanpa touch, kbuild memakai auto.conf basi itu.
  touch out/.config
}
trap restore_config EXIT INT TERM

# --- aktifkan overlay hanya untuk build DTS ini ---
if grep -q '^CONFIG_BUILD_ARM64_DT_OVERLAY=y' out/.config; then
  echo "CONFIG_BUILD_ARM64_DT_OVERLAY sudah =y"
elif grep -q '^# CONFIG_BUILD_ARM64_DT_OVERLAY is not set' out/.config; then
  sed -i 's/^# CONFIG_BUILD_ARM64_DT_OVERLAY is not set/CONFIG_BUILD_ARM64_DT_OVERLAY=y/' out/.config
else
  echo 'CONFIG_BUILD_ARM64_DT_OVERLAY=y' >> out/.config
fi
$M olddefconfig > /dev/null
grep -q '^CONFIG_BUILD_ARM64_DT_OVERLAY=y' out/.config || { echo "gagal mengaktifkan overlay" >&2; exit 1; }

# --- build base .dtb via kbuild (-k: abaikan kegagalan rule .dtbo in-tree) ---
rm -f "$QCOM_OUT"/*.dtb "$QCOM_OUT"/*.dtbo
LOG=$(mktemp)
TMPDTS=$(mktemp)
trap 'rm -f "$LOG" "$TMPDTS"; restore_config' EXIT INT TERM
$M -k arch/arm64/boot/dts/qcom/ > "$LOG" 2>&1 || true
NDTB=$(ls "$QCOM_OUT"/*.dtb 2>/dev/null | wc -l)
echo "base dtb terbuild: $NDTB"
[ -f "$QCOM_OUT/sdmmagpie.dtb" ] || { echo "sdmmagpie.dtb tidak terbuild — cek log:" >&2; tail -20 "$LOG" >&2; exit 1; }

# --- dtb.img: gabung .dtb polos dengan urutan Makefile (dari log build) ---
ORDER=$(awk '/\.dtb$/{print $NF}' "$LOG" | while read -r f; do basename "$f"; done | awk '!seen[$0]++')
NMATCH=$(printf '%s\n' "$ORDER" | grep -c . || true)
: > dtb.img
if [ "$NMATCH" -eq "$NDTB" ]; then
  for f in $ORDER; do cat "$QCOM_OUT/$f" >> dtb.img; done
else
  echo "urutan log tidak lengkap ($NMATCH/$NDTB) — fallback urutan nama file" >&2
  cat "$QCOM_OUT"/*.dtb > dtb.img
fi

# Base QCS410/QCS610 tidak masuk dtb-y mode-overlay di versi source ini
# (stock 4.14.190 memilikinya) — kompile manual bila belum terbuild kbuild.
for b in qcs410 qcs610; do
  if [ ! -f "$QCOM_OUT/$b.dtb" ] && [ -f "$SRC/$b.dts" ]; then
    if $CPP -o "$TMPDTS" "$SRC/$b.dts" 2>/dev/null && \
       "$DTC_NEW" -@ -O dtb -o "$QCOM_OUT/$b.dtb" -b 0 $DTC_FLAGS "$TMPDTS" 2>/dev/null; then
      cat "$QCOM_OUT/$b.dtb" >> dtb.img
      echo "base $b.dtb dikompile manual (tidak ada di dtb-y source ini)"
    else
      echo "base $b.dtb gagal dikompile — dilewati" >&2
    fi
  fi
done

# --- overlay .dtbo: kompile manual dengan dtc eksternal (dukungan fixups) ---
# Keluarga overlay untuk ARCH_QCOM/SM6150/SDMMAGPIE seperti config stock.
rm -f "$QCOM_OUT"/*.dtbo
NOK=0; NFAIL=0; FAILS=""
for src in "$SRC"/sdmmagpie*-overlay.dts "$SRC"/sm6150*-overlay.dts \
           "$SRC"/sa6155*-overlay.dts "$SRC"/qcs410*-overlay.dts \
           "$SRC"/qcs610*-overlay.dts; do
  [ -f "$src" ] || continue
  out="$QCOM_OUT/$(basename "$src" .dts).dtbo"
  if $CPP -o "$TMPDTS" "$src" 2>/dev/null && \
     "$DTC_NEW" -@ -O dtb -o "$out" -b 0 $DTC_FLAGS "$TMPDTS" 2>/dev/null; then
    NOK=$((NOK+1))
  else
    NFAIL=$((NFAIL+1)); FAILS="$FAILS $(basename "$src")"
  fi
done
echo "overlay terbuild: $NOK, gagal: $NFAIL"
[ -n "$FAILS" ] && echo "  gagal:$FAILS" >&2
[ -f "$QCOM_OUT/sdmmagpie-qrd-overlay.dtbo" ] || { echo "overlay kunci sdmmagpie-qrd gagal terbuild" >&2; exit 1; }

# --- dtbo.img: DT-table (format mkdtimg), entry id/rev/custom = 0 seperti stock ---
python3 - "$QCOM_OUT" "$DTBO_PAD" <<'PYEOF'
import glob, os, struct, sys

outdir, pad = sys.argv[1], int(sys.argv[2])
files = sorted(glob.glob(os.path.join(outdir, "*.dtbo")))
blobs = []
off = 32 + 32 * len(files)
entries = []
for f in files:
    b = open(f, "rb").read()
    assert struct.unpack(">I", b[:4])[0] == 0xD00DFEED, f"{f}: bukan FDT"
    entries.append(struct.pack(">IIIIIIII", len(b), off, 0, 0, 0, 0, 0, 0))
    blobs.append(b)
    off += len(b)
total = off
hdr = struct.pack(">IIIIIIII", 0xD7B7AB1E, total, 32, 32, len(files), 32, 4096, 0)
data = hdr + b"".join(entries) + b"".join(blobs)
if 0 < pad > len(data):
    data += b"\x00" * (pad - len(data))
else:
    print("dtbo.img: konten melebihi DTBO_PAD — tanpa padding", file=sys.stderr)
open("dtbo.img", "wb").write(data)
print(f"dtbo.img: {len(files)} entry, konten {total} byte, file {len(data)} byte")
PYEOF

# --- restore config (trap juga mengembalikan bila gagal di tengah) ---
restore_config
trap - EXIT INT TERM
rm -f "$LOG" "$TMPDTS"

echo "dtb.img  dibuat: $(stat -c%s dtb.img) byte"
echo "dtbo.img dibuat: $(stat -c%s dtbo.img) byte"
sha256sum dtb.img dtbo.img

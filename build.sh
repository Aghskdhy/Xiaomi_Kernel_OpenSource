#!/usr/bin/env bash
# Build kernel surya-perf + pack zip AnyKernel3.
#
# Usage:
#   ./build.sh [suffix]        # contoh: ./build.sh v27  ->  ...-v27.zip
#   ./build.sh --defconfig v27 # paksa regenerate out/.config dari defconfig
#   ./build.sh --clean v27     # clean build (hapus out/ dulu)
#   ./build.sh --help
#
# Kebutuhan di host Linux:
#   - Proton Clang 20210522 (env PROTON_CLANG, atau di ~/proton-clang,
#     ./toolchain/proton-clang, /tmp/proton-clang)
#   - bc, zip, unzip, gcc (host)
#
# Override via env (opsional):
#   PROTON_CLANG, CROSS_COMPILE, CROSS_COMPILE_ARM32, HOSTCC, JOBS
set -euo pipefail
cd "$(dirname "$0")"

SUFFIX=""
FORCE_DEFCONFIG=0
CLEAN=0
for arg in "$@"; do
	case "$arg" in
	--defconfig) FORCE_DEFCONFIG=1 ;;
	--clean) CLEAN=1 ;;
	--help|-h)
		sed -n '2,20p' "$0"
		exit 0
		;;
	-*) echo "Opsi tidak dikenal: $arg" >&2; exit 2 ;;
	*) SUFFIX="$arg" ;;
	esac
done

JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

# --- Toolchain -------------------------------------------------------------
if [ -z "${PROTON_CLANG:-}" ]; then
	for d in "$HOME/proton-clang" "./toolchain/proton-clang" "/tmp/proton-clang"; do
		if [ -x "$d/bin/clang" ]; then
			PROTON_CLANG="$d"
			break
		fi
	done
fi
: "${PROTON_CLANG:?ERROR: set PROTON_CLANG ke direktori proton-clang (20210522)}"
BIN="$PROTON_CLANG/bin"
if [ ! -x "$BIN/clang" ]; then
	echo "ERROR: tidak ditemukan: $BIN/clang" >&2
	exit 1
fi

if [ -z "${CROSS_COMPILE:-}" ]; then
	if [ -x "$BIN/aarch64-linux-gnu-gcc" ]; then
		CROSS_COMPILE="$BIN/aarch64-linux-gnu-"
	else
		CROSS_COMPILE="aarch64-linux-gnu-" # dari PATH (paket gcc-aarch64-linux-gnu)
	fi
fi
CROSS_COMPILE_ARM32="${CROSS_COMPILE_ARM32:-$BIN/arm-linux-gnueabi-}"

for t in bc zip unzip gcc; do
	if ! command -v "$t" >/dev/null 2>&1; then
		echo "ERROR: '$t' tidak ditemukan di PATH. Install dulu (mis. apt install $t)." >&2
		exit 1
	fi
done

# HOSTCC dengan -fcommon: host tools kernel 4.14 gagal link di gcc >= 10
# (multiple definition of yylloc/dllock dsb.) tanpa flag ini.
if [ -z "${HOSTCC:-}" ]; then
	mkdir -p .build-tools
	cat > .build-tools/hostgcc <<'EOF'
#!/bin/sh
exec gcc -fcommon "$@"
EOF
	chmod +x .build-tools/hostgcc
	HOSTCC="$PWD/.build-tools/hostgcc"
fi

run_make() {
	make -j"$JOBS" O=out ARCH=arm64 \
		CROSS_COMPILE="$CROSS_COMPILE" \
		CROSS_COMPILE_ARM32="$CROSS_COMPILE_ARM32" \
		CC="$BIN/clang" \
		LD="$BIN/ld.lld" \
		AR="$BIN/llvm-ar" \
		NM="$BIN/llvm-nm" \
		OBJCOPY="$BIN/llvm-objcopy" \
		OBJDUMP="$BIN/llvm-objdump" \
		STRIP="$BIN/llvm-strip" \
		HOSTCC="$HOSTCC" \
		"$@"
}

# --- Config ----------------------------------------------------------------
if [ "$CLEAN" = 1 ]; then
	echo "==> Clean: rm -rf out"
	rm -rf out
fi

DEFCONFIG="arch/arm64/configs/vendor/surya-perf_defconfig"
if [ ! -f out/.config ] || [ "$FORCE_DEFCONFIG" = 1 ]; then
	echo "==> Generate out/.config dari $DEFCONFIG"
	mkdir -p out
	cp "$DEFCONFIG" out/.config
elif [ "$DEFCONFIG" -nt out/.config ]; then
	echo "PERINGATAN: $DEFCONFIG lebih baru dari out/.config." >&2
	echo "            Jalankan ulang dengan --defconfig bila perubahan defconfig memang mau diterapkan" >&2
	echo "            (olddefconfig saja tidak menerapkan simbol baru dari file defconfig)." >&2
fi

echo "==> olddefconfig"
run_make olddefconfig

# --- Build -----------------------------------------------------------------
echo "==> Build Image.gz-dtb (-j$JOBS)"
run_make Image.gz-dtb 2>&1 | tee build.log

# --- Pack ------------------------------------------------------------------
echo "==> Pack AnyKernel3 zip"
sh pack-anykernel.sh

REL="$(head -n 1 out/include/config/kernel.release)"
ZIP="AnyKernel3-surya-${REL}.zip"
if [ -n "$SUFFIX" ]; then
	mv "$ZIP" "AnyKernel3-surya-${REL}-${SUFFIX}.zip"
	ZIP="AnyKernel3-surya-${REL}-${SUFFIX}.zip"
fi

echo "==> Selesai: $ZIP"
sha256sum "$ZIP"

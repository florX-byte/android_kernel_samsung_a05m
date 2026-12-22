#!/bin/bash
set -e

SIGNAL_H="kernel-6.6/include/linux/signal.h"
PRAGMA_LINE='#pragma GCC diagnostic ignored "-Warray-bounds"'
if [ -f "${SIGNAL_H}" ] && ! grep -qF "${PRAGMA_LINE}" "${SIGNAL_H}"; then
  sed -i "1i ${PRAGMA_LINE}" "${SIGNAL_H}"
fi

PYTHON_BIN="$(command -v python3 || command -v python)"
if [ -z "${PYTHON_BIN}" ]; then
  echo "Error: python3/python not found in PATH" >&2
  exit 1
fi

cd kernel
"${PYTHON_BIN}" kernel_device_modules-6.6/scripts/gen_build_config.py \
  --kernel-defconfig mediatek-bazel_defconfig \
  --kernel-defconfig-overlays "mt6768_overlay.config S96818AA1.config S96818AA1_debug.config" \
  --kernel-build-config-overlays "" \
  -m user \
  -o ../out/target/product/a05m/obj/KERNEL_OBJ/build.config

export DEVICE_MODULES_DIR="kernel_device_modules-6.6"
export BUILD_CONFIG="../out/target/product/a05m/obj/KERNEL_OBJ/build.config"
export OUT_DIR="../out/target/product/a05m/obj/KLEAF_OBJ"
export DIST_DIR="../out/target/product/a05m/obj/KLEAF_OBJ/dist"
export DEFCONFIG_OVERLAYS="mt6768_overlay.config S96818AA1.config S96818AA1_debug.config"
export PROJECT="mgk_64_k66"
export MODE="user"

./kernel_device_modules-6.6/build.sh

cd ..

DIST_PATH="out/target/product/a05m/obj/KLEAF_OBJ/dist"
AK3_DIR="AnyKernel3"
ZIP_NAME="A05m-6.6-${KERNEL_NAME:-TragicHorizon}-$(date +%Y%m%d).zip"

echo "=== Daftar file hasil build di ${DIST_PATH} ==="
find "${DIST_PATH}" -maxdepth 2 -type f

# Bersihkan artefak lama agar tidak ikut ter-package jika build baru tidak menghasilkannya
rm -f "${AK3_DIR}/Image.gz" \
      "${AK3_DIR}/new_vendor_boot.img" \
      "${AK3_DIR}/new_system_dlkm.img" \
      "${AK3_DIR}/new_vendor_dlkm.img"

# Image.gz wajib ada
IMAGE_PATH="$(find "${DIST_PATH}" -name "Image.gz" | head -n 1)"
if [ -z "${IMAGE_PATH}" ]; then
  echo "Error: missing built artifact 'Image.gz' under '${DIST_PATH}'" >&2
  exit 1
fi
cp -f "${IMAGE_PATH}" "${AK3_DIR}/Image.gz"

# Kumpulkan semua modul .ko hasil build ke satu folder datar lalu strip debug symbol
MOD_POOL="out/ko_pool"
rm -rf "${MOD_POOL}" work_vboot work_vendor_dlkm work_system_dlkm
mkdir -p "${MOD_POOL}"
find "${DIST_PATH}" -name "*.ko" -exec cp -f {} "${MOD_POOL}/" \;
echo "Total .ko hasil compile: $(ls -1 "${MOD_POOL}" | wc -l)"
echo "Ukuran MOD_POOL sebelum strip: $(du -sh "${MOD_POOL}" | cut -f1)"

STRIP_BIN="$(find "${PWD}/kernel/prebuilts" "${PWD}/prebuilts" -maxdepth 11 -name "llvm-strip" \( -type f -o -type l \) 2>/dev/null | head -n 1)"
if [ -z "${STRIP_BIN}" ]; then
  STRIP_BIN="$(command -v llvm-strip || command -v aarch64-linux-gnu-strip || true)"
fi
if [ -z "${STRIP_BIN}" ]; then
  echo "Installing binutils-aarch64-linux-gnu sebagai fallback..."
  sudo apt-get update -qq && sudo apt-get install -y -qq binutils-aarch64-linux-gnu
  STRIP_BIN="$(command -v aarch64-linux-gnu-strip || true)"
fi
if [ -n "${STRIP_BIN}" ]; then
  echo "Stripping debug symbols dengan: ${STRIP_BIN}"
  "${STRIP_BIN}" --strip-debug "${MOD_POOL}"/*.ko
else
  echo "Error: binary strip untuk aarch64 tidak ditemukan!" >&2
  exit 1
fi

echo "Ukuran MOD_POOL sesudah strip: $(du -sh "${MOD_POOL}" | cut -f1)"

if [ -f "stock_imgs/stock_lkm.zip" ]; then
  echo "=== Mengekstrak stock_lkm.zip ==="
  unzip -o "stock_imgs/stock_lkm.zip" -d "stock_imgs/"
fi

# Extracting stock partition as reference
for part in vendor_boot vendor_dlkm system_dlkm; do
  found_img="$(find stock_imgs -iname "${part}*.img" | head -n 1)"
  if [ -n "${found_img}" ] && [ "${found_img}" != "stock_imgs/${part}.img" ]; then
    cp -f "${found_img}" "stock_imgs/${part}.img"
  fi
  if [ ! -f "stock_imgs/${part}.img" ]; then
    echo "Error: stock_imgs/${part}.img tidak ditemukan!" >&2
    exit 1
  fi
done

# 1. Repack vendor_boot.img -> AnyKernel3/new_vendor_boot.img
if [ -f "stock_imgs/vendor_boot.img" ]; then
  echo "=== Repacking vendor_boot.img ==="
  mkdir -p work_vboot/ramdisk
  cp -f "stock_imgs/vendor_boot.img" "work_vboot/vendor_boot.img"
  (
    cd work_vboot
    ORIG_SIZE="$(stat -c%s vendor_boot.img)"

    AVB_ORIG_SIZE="$("${PYTHON_BIN}" -c '
import struct
with open("vendor_boot.img", "rb") as f:
    f.seek(-64, 2)
    footer = f.read(64)
print(struct.unpack(">Q", footer[12:20])[0] if footer[:4] == b"AVBf" else 0)
')"
    if [ "${AVB_ORIG_SIZE}" -gt 0 ]; then
      truncate -s "${AVB_ORIG_SIZE}" vendor_boot.img
    fi

    UNPACK_LOG="$(../tools/magiskboot unpack -n vendor_boot.img 2>&1 || true)"
    echo "${UNPACK_LOG}"

    RAMDISK_SZ="$(echo "${UNPACK_LOG}" | awk '/^RAMDISK_SZ/{gsub(/[^0-9]/,"",$2); print $2}')"
    PAGESIZE="$(echo "${UNPACK_LOG}" | awk '/^PAGESIZE/{gsub(/[^0-9]/,"",$2); print $2}')"
    if [ -z "${RAMDISK_SZ}" ] || [ -z "${PAGESIZE}" ]; then
      echo "Error: gagal membaca RAMDISK_SZ atau PAGESIZE!" >&2
      exit 1
    fi

    if [ -f "vendor_ramdisk.cpio" ]; then
      CPIO_TARGET="$(pwd)/vendor_ramdisk.cpio"
    else
      CPIO_TARGET="$(find "$(pwd)/vendor_ramdisk" -maxdepth 2 -name "*.cpio" | head -n 1)"
    fi
    if [ -z "${CPIO_TARGET}" ] || [ ! -f "${CPIO_TARGET}" ]; then
      echo "Error: target ramdisk tidak ditemukan setelah unpack!" >&2
      ls -laR
      exit 1
    fi

    dd if=vendor_boot.img of=full_ramdisk.lz4 bs="${PAGESIZE}" skip=1 iflag=count_bytes count="${RAMDISK_SZ}"
    ../tools/magiskboot decompress full_ramdisk.lz4 raw_ramdisk.cpio

    cd ramdisk
    cpio -idm < ../raw_ramdisk.cpio
    REPLACED=0
    while IFS= read -r -d '' ko; do
      base="$(basename "$ko")"
      if [ -f "../../${MOD_POOL}/${base}" ]; then
        cp -f "../../${MOD_POOL}/${base}" "$ko"
        REPLACED=$((REPLACED + 1))
      fi
    done < <(find lib/modules -name "*.ko" -print0)
    echo "Total .ko vendor_boot yang diganti: ${REPLACED}"

    find . | cpio -H newc -o > ../new_raw_ramdisk.cpio
    cd ..

    ../tools/magiskboot compress=lz4_lg new_raw_ramdisk.cpio "${CPIO_TARGET}"
    ../tools/magiskboot repack -n vendor_boot.img "../${AK3_DIR}/new_vendor_boot.img"
    truncate -s "${ORIG_SIZE}" "../${AK3_DIR}/new_vendor_boot.img"
  )
fi

# 2. Repack vendor_dlkm.img & system_dlkm.img (EROFS)
for part in vendor_dlkm system_dlkm; do
  if [ -f "stock_imgs/${part}.img" ]; then
    echo "=== Repacking ${part}.img ==="
    mkdir -p "work_${part}"
    if file "stock_imgs/${part}.img" | grep -q "Android sparse image"; then
      simg2img "stock_imgs/${part}.img" "work_${part}/raw.img"
    else
      cp -f "stock_imgs/${part}.img" "work_${part}/raw.img"
    fi
    fsck.erofs --extract="work_${part}/dir" "work_${part}/raw.img"
    REPLACED=0
    while IFS= read -r -d '' ko; do
      base="$(basename "$ko")"
      if [ -f "${MOD_POOL}/${base}" ]; then
        cp -f "${MOD_POOL}/${base}" "$ko"
        REPLACED=$((REPLACED + 1))
      fi
    done < <(find "work_${part}/dir/lib/modules" -name "*.ko" -print0)
    echo "Total .ko ${part} yang diganti: ${REPLACED}"
    mkfs.erofs -zlz4hc --mount-point="/${part}" "${AK3_DIR}/new_${part}.img" "work_${part}/dir"
  fi
done

echo "=== Ukuran artefak final di ${AK3_DIR} ==="
ls -lh "${AK3_DIR}"/*.img "${AK3_DIR}/Image.gz"

(
  cd "${AK3_DIR}"
  zip -r9 "../${ZIP_NAME}" . -x ".git/*" ".git" "README.md"
)

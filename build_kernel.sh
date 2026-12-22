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

# Kumpulkan semua modul .ko hasil build ke satu folder datar
MOD_POOL="out/ko_pool"
rm -rf "${MOD_POOL}" work_vboot work_vendor_dlkm work_system_dlkm
mkdir -p "${MOD_POOL}"
find "${DIST_PATH}" -name "*.ko" -exec cp -f {} "${MOD_POOL}/" \;
echo "Total .ko hasil compile: $(ls -1 "${MOD_POOL}" | wc -l)"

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
    ../tools/magiskboot unpack vendor_boot.img

    if [ -f "vendor_ramdisk.cpio" ]; then
      CPIO_TARGET="$(pwd)/vendor_ramdisk.cpio"
    else
      CPIO_TARGET="$(find "$(pwd)/vendor_ramdisk" -maxdepth 2 -name "*.cpio" | head -n 1)"
    fi

    if [ -z "${CPIO_TARGET}" ] || [ ! -f "${CPIO_TARGET}" ]; then
      echo "Error: file cpio ramdisk tidak ditemukan setelah unpack!" >&2
      ls -laR
      exit 1
    fi

    cd ramdisk
    cpio -idm < "${CPIO_TARGET}"
    for ko in lib/modules/*.ko; do
      [ -f "$ko" ] || continue
      base="$(basename "$ko")"
      [ -f "../../${MOD_POOL}/${base}" ] && cp -f "../../${MOD_POOL}/${base}" "$ko"
    done
    find . | cpio -H newc -o > "${CPIO_TARGET}"
    cd ..
    ../tools/magiskboot repack vendor_boot.img "../${AK3_DIR}/new_vendor_boot.img"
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
    for ko in "work_${part}/dir/lib/modules/"*.ko; do
      [ -f "$ko" ] || continue
      base="$(basename "$ko")"
      [ -f "${MOD_POOL}/${base}" ] && cp -f "${MOD_POOL}/${base}" "$ko"
    done
    mkfs.erofs -zlz4hc --mount-point="/${part}" "${AK3_DIR}/new_${part}.img" "work_${part}/dir"
  fi
done

(
  cd "${AK3_DIR}"
  zip -r9 "../${ZIP_NAME}" . -x ".git/*" ".git" "README.md"
)

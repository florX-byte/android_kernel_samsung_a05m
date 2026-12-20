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

# Salin partisi LKM jika dihasilkan oleh build
for artifact_name in "vendor_boot.img" "system_dlkm.img" "vendor_dlkm.img"; do
  found_path="$(find "${DIST_PATH}" -name "${artifact_name}" | head -n 1)"
  if [ -n "${found_path}" ]; then
    case "${artifact_name}" in
      vendor_boot.img) dest_name="new_vendor_boot.img" ;;
      system_dlkm.img) dest_name="new_system_dlkm.img" ;;
      vendor_dlkm.img) dest_name="new_vendor_dlkm.img" ;;
    esac
    echo "Copying ${artifact_name} -> ${dest_name}"
    cp -f "${found_path}" "${AK3_DIR}/${dest_name}"
  else
    echo "Info: '${artifact_name}' tidak ditemukan di dist, dilewati."
  fi
done

(
  cd "${AK3_DIR}"
  zip -r9 "../${ZIP_NAME}" . -x ".git/*" ".git" "README.md"
)

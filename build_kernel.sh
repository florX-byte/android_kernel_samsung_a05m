#!/bin/bash
set -e

cd kernel
python kernel_device_modules-6.6/scripts/gen_build_config.py \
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
ZIP_NAME="A05m-6.6-${KERNEL_NAME:-PURE}-$(date +%Y%m%d).zip"

for artifact_name in "Image.gz" "vendor_boot.img" "system_dlkm.img" "vendor_dlkm.img"; do
  found_path="$(find "${DIST_PATH}" -name "${artifact_name}" | head -n 1)"
  if [ -z "${found_path}" ]; then
    echo "Error: missing built artifact '${artifact_name}' under '${DIST_PATH}'" >&2
    exit 1
  fi
  case "${artifact_name}" in
    Image.gz)        dest_name="Image.gz" ;;
    vendor_boot.img) dest_name="new_vendor_boot.img" ;;
    system_dlkm.img) dest_name="new_system_dlkm.img" ;;
    vendor_dlkm.img) dest_name="new_vendor_dlkm.img" ;;
  esac
  cp -f "${found_path}" "${AK3_DIR}/${dest_name}"
done

(
  cd "${AK3_DIR}"
  zip -r9 "../${ZIP_NAME}" . -x ".git/*" ".git" "README.md"
)

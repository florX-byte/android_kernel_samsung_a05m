#!/bin/bash
set -euo pipefail

# Konfigurasi build
TARGET_DEVICE="a05m"
KERNEL_NAME="${KERNEL_NAME:-TragicHorizon}"
DEFCONFIG_BASE="mediatek-bazel_defconfig"
DEFCONFIG_OVERLAYS="mt6768_overlay.config S96818AA1.config S96818AA1_debug.config"
PROJECT_NAME="mgk_64_k66"
BUILD_MODE="user"

ROOT_DIR="$(pwd)"
OUT_BASE="${ROOT_DIR}/out/target/product/${TARGET_DEVICE}/obj"
DIST_PATH="${OUT_BASE}/KLEAF_OBJ/dist"
AK3_DIR="${ROOT_DIR}/AnyKernel3"
STOCK_DIR="${ROOT_DIR}/stock_imgs"
TOOLS_DIR="${ROOT_DIR}/tools"
MOD_POOL="${ROOT_DIR}/out/ko_pool"
ZIP_NAME="A05m-6.6-${KERNEL_NAME}-$(date +%Y%m%d).zip"

cleanup() {
  rm -rf "${ROOT_DIR}/work_vboot" \
         "${ROOT_DIR}/work_vendor_dlkm" \
         "${ROOT_DIR}/work_system_dlkm" \
         "${ROOT_DIR}/modinfo.tmp"
}
trap cleanup EXIT

find_tool() {
  local name="$1"
  local found=""
  found="$(find "${ROOT_DIR}/kernel/prebuilts" "${ROOT_DIR}/prebuilts" \
    -maxdepth 11 -name "${name}" \( -type f -o -type l \) 2>/dev/null | head -n 1 || true)"
  if [ -z "${found}" ]; then
    found="$(command -v "${name}" || true)"
  fi
  printf '%s' "${found}"
}

# Terapkan pragma jika diperlukan sebelum kompilasi
SIGNAL_H="kernel-6.6/include/linux/signal.h"
PRAGMA_LINE='#pragma GCC diagnostic ignored "-Warray-bounds"'
if [ -f "${SIGNAL_H}" ] && ! grep -qF "${PRAGMA_LINE}" "${SIGNAL_H}"; then
  sed -i "1i ${PRAGMA_LINE}" "${SIGNAL_H}"
fi

PYTHON_BIN="$(command -v python3 || command -v python || true)"
if [ -z "${PYTHON_BIN}" ]; then
  echo "Error: python3/python not found in PATH" >&2
  exit 1
fi

mkdir -p "${OUT_BASE}/KERNEL_OBJ" "${OUT_BASE}/KLEAF_OBJ" "${MOD_POOL}"

# Inisiasi Kleaf build (pakai path relatif dari dalam kernel/ agar _setup_env.sh tidak dobel path)
(
  cd kernel
  "${PYTHON_BIN}" kernel_device_modules-6.6/scripts/gen_build_config.py \
    --kernel-defconfig "${DEFCONFIG_BASE}" \
    --kernel-defconfig-overlays "${DEFCONFIG_OVERLAYS}" \
    --kernel-build-config-overlays "" \
    -m "${BUILD_MODE}" \
    -o ../out/target/product/a05m/obj/KERNEL_OBJ/build.config

  export DEVICE_MODULES_DIR="kernel_device_modules-6.6"
  export BUILD_CONFIG="../out/target/product/a05m/obj/KERNEL_OBJ/build.config"
  export OUT_DIR="../out/target/product/a05m/obj/KLEAF_OBJ"
  export DIST_DIR="../out/target/product/a05m/obj/KLEAF_OBJ/dist"
  export DEFCONFIG_OVERLAYS
  export PROJECT="${PROJECT_NAME}"
  export MODE="${BUILD_MODE}"

  ./kernel_device_modules-6.6/build.sh
)

echo "=== Daftar file hasil build di ${DIST_PATH} ==="
find "${DIST_PATH}" -maxdepth 2 -type f | sort

# Bersihkan artefak lama agar tidak ikut ter-package jika build gagal
rm -f "${AK3_DIR}/Image.gz" \
      "${AK3_DIR}/new_vendor_boot.img" \
      "${AK3_DIR}/new_system_dlkm.img" \
      "${AK3_DIR}/new_vendor_dlkm.img"

# Image.gz wajib ada
IMAGE_PATH="$(find "${DIST_PATH}" -name "Image.gz" -type f | head -n 1 || true)"
if [ -z "${IMAGE_PATH}" ]; then
  echo "Error: missing built artifact 'Image.gz' under '${DIST_PATH}'" >&2
  exit 1
fi
cp -f "${IMAGE_PATH}" "${AK3_DIR}/Image.gz"

# Kumpulkan semua modul .ko hasil build ke satu folder datar lalu strip debug symbol
rm -rf "${MOD_POOL}"
cleanup
mkdir -p "${MOD_POOL}"
find "${DIST_PATH}" -name "*.ko" -type f -exec cp -f {} "${MOD_POOL}/" \;

KO_COUNT="$(find "${MOD_POOL}" -maxdepth 1 -type f -name "*.ko" | wc -l)"
if [ "${KO_COUNT}" -eq 0 ]; then
  echo "Error: tidak ada modul .ko hasil compile di '${DIST_PATH}'" >&2
  exit 1
fi
echo "Total .ko hasil compile: ${KO_COUNT}"
echo "Ukuran MOD_POOL sebelum strip: $(du -sh "${MOD_POOL}" | cut -f1)"

STRIP_BIN="$(find_tool "llvm-strip")"
[ -z "${STRIP_BIN}" ] && STRIP_BIN="$(find_tool "aarch64-linux-gnu-strip")"
if [ -z "${STRIP_BIN}" ]; then
  echo "Installing binutils-aarch64-linux-gnu sebagai fallback..."
  sudo apt-get update -qq && sudo apt-get install -y -qq binutils-aarch64-linux-gnu
  STRIP_BIN="$(command -v aarch64-linux-gnu-strip || true)"
fi
if [ -z "${STRIP_BIN}" ]; then
  echo "Error: binary strip untuk aarch64 tidak ditemukan!" >&2
  exit 1
fi

echo "Stripping debug symbols dengan: ${STRIP_BIN}"
"${STRIP_BIN}" --strip-debug "${MOD_POOL}"/*.ko
echo "Ukuran MOD_POOL sesudah strip: $(du -sh "${MOD_POOL}" | cut -f1)"

# Ekstrak & siapkan 3 partisi stok sebagai referensi
if [ -f "${STOCK_DIR}/stock_lkm.zip" ]; then
  echo "=== Mengekstrak stock_lkm.zip ==="
  unzip -o "${STOCK_DIR}/stock_lkm.zip" -d "${STOCK_DIR}/"
fi

for part in vendor_boot vendor_dlkm system_dlkm; do
  found_img="$(find "${STOCK_DIR}" -iname "${part}*.img" -type f | head -n 1 || true)"
  if [ -n "${found_img}" ] && [ "${found_img}" != "${STOCK_DIR}/${part}.img" ]; then
    cp -f "${found_img}" "${STOCK_DIR}/${part}.img"
  fi
  if [ ! -f "${STOCK_DIR}/${part}.img" ]; then
    echo "Error: ${STOCK_DIR}/${part}.img tidak ditemukan!" >&2
    exit 1
  fi
done

replace_matching_kos() {
  local target_dir="$1"
  local replaced=0
  local ko base

  [ -d "${target_dir}" ] || { echo "0"; return 0; }

  while IFS= read -r -d '' ko; do
    base="$(basename "${ko}")"
    if [ -f "${MOD_POOL}/${base}" ]; then
      cp -f "${MOD_POOL}/${base}" "${ko}"
      replaced=$((replaced + 1))
    fi
  done < <(find "${target_dir}" -type f -name "*.ko" -print0)

  printf '%s' "${replaced}"
}

# 1. Repack vendor_boot.img -> AnyKernel3/new_vendor_boot.img
echo "=== Repacking vendor_boot.img ==="
mkdir -p "${ROOT_DIR}/work_vboot/ramdisk"
cp -f "${STOCK_DIR}/vendor_boot.img" "${ROOT_DIR}/work_vboot/vendor_boot.img"
(
  cd "${ROOT_DIR}/work_vboot"
  orig_size="$(stat -c%s vendor_boot.img)"

  avb_orig_size="$("${PYTHON_BIN}" -c '
import struct
with open("vendor_boot.img", "rb") as f:
    f.seek(-64, 2)
    footer = f.read(64)
print(struct.unpack(">Q", footer[12:20])[0] if footer[:4] == b"AVBf" else 0)
')"
  if [ "${avb_orig_size}" -gt 0 ]; then
    truncate -s "${avb_orig_size}" vendor_boot.img
  fi

  unpack_log="$("${TOOLS_DIR}/magiskboot" unpack -n vendor_boot.img 2>&1 || true)"
  echo "${unpack_log}"

  ramdisk_sz="$(echo "${unpack_log}" | awk '/^RAMDISK_SZ/{gsub(/[^0-9]/,"",$2); print $2}')"
  pagesize="$(echo "${unpack_log}" | awk '/^PAGESIZE/{gsub(/[^0-9]/,"",$2); print $2}')"
  if [ -z "${ramdisk_sz}" ] || [ -z "${pagesize}" ]; then
    echo "Error: gagal membaca RAMDISK_SZ atau PAGESIZE!" >&2
    exit 1
  fi

  if [ -f "vendor_ramdisk.cpio" ]; then
    cpio_target="$(pwd)/vendor_ramdisk.cpio"
  else
    cpio_target="$(find "$(pwd)/vendor_ramdisk" -maxdepth 2 -name "*.cpio" | head -n 1 || true)"
  fi
  if [ -z "${cpio_target}" ] || [ ! -f "${cpio_target}" ]; then
    echo "Error: target ramdisk tidak ditemukan setelah unpack!" >&2
    ls -laR
    exit 1
  fi

  dd if=vendor_boot.img of=full_ramdisk.lz4 bs="${pagesize}" skip=1 iflag=count_bytes count="${ramdisk_sz}" status=none
  "${TOOLS_DIR}/magiskboot" decompress full_ramdisk.lz4 raw_ramdisk.cpio

  (
    cd ramdisk
    cpio -idm < ../raw_ramdisk.cpio
    replaced="$(replace_matching_kos "lib/modules")"
    echo "Total .ko vendor_boot yang diganti: ${replaced}"
    find . -mindepth 1 | cpio -H newc -o > ../new_raw_ramdisk.cpio
  )

  "${TOOLS_DIR}/magiskboot" compress=lz4_lg new_raw_ramdisk.cpio "${cpio_target}"
  "${TOOLS_DIR}/magiskboot" repack -n vendor_boot.img "${AK3_DIR}/new_vendor_boot.img"
  truncate -s "${orig_size}" "${AK3_DIR}/new_vendor_boot.img"
)

# 2. Repack vendor_dlkm.img & system_dlkm.img (EROFS)
OBJCOPY_BIN="$(find_tool "llvm-objcopy")"
[ -z "${OBJCOPY_BIN}" ] && OBJCOPY_BIN="$(find_tool "aarch64-linux-gnu-objcopy")"
SAMPLE_KO="$(find "${MOD_POOL}" -maxdepth 1 -type f -name "*.ko" | head -n 1)"
NEW_VERMAGIC="$(modinfo -F vermagic "${SAMPLE_KO}" 2>/dev/null || true)"
if [ -z "${NEW_VERMAGIC}" ]; then
  NEW_VERMAGIC="$("${PYTHON_BIN}" -c '
import sys
data = open(sys.argv[1], "rb").read()
s = data.find(b"vermagic=")
e = data.find(b"\x00", s)
print(data[s+9:e].decode(errors="replace") if s != -1 and e != -1 else "")
' "${SAMPLE_KO}")"
fi

for part in vendor_dlkm system_dlkm; do
  echo "=== Repacking ${part}.img ==="
  work_part="${ROOT_DIR}/work_${part}"
  raw_img="${work_part}/raw.img"
  extract_dir="${work_part}/dir"
  mkdir -p "${work_part}"

  if file "${STOCK_DIR}/${part}.img" | grep -q "Android sparse image"; then
    simg2img "${STOCK_DIR}/${part}.img" "${raw_img}"
  else
    cp -f "${STOCK_DIR}/${part}.img" "${raw_img}"
  fi

  fsck.erofs --extract="${extract_dir}" "${raw_img}"
  replaced="$(replace_matching_kos "${extract_dir}/lib/modules")"
  echo "Total .ko ${part} yang diganti: ${replaced}"

  if [ "${part}" = "vendor_dlkm" ] && [ -n "${NEW_VERMAGIC}" ] && [ -n "${OBJCOPY_BIN}" ]; then
    "${PYTHON_BIN}" - "${extract_dir}/lib/modules" "${OBJCOPY_BIN}" "${NEW_VERMAGIC}" "${ROOT_DIR}/modinfo.tmp" <<'PY'
import os, subprocess, sys

mod_dir, objcopy, new_vm_str, tmp_path = sys.argv[1:5]
new_vm = ("vermagic=" + new_vm_str).encode()

for root, _, files in os.walk(mod_dir):
    for name in sorted(files):
        if not name.endswith(".ko"):
            continue
        ko = os.path.join(root, name)
        with open(ko, "rb") as f:
            data = f.read()
        if b"vermagic=" not in data or new_vm in data:
            continue
        subprocess.run([objcopy, "--dump-section", f".modinfo={tmp_path}", ko], check=True)
        with open(tmp_path, "rb") as f:
            sec = f.read()
        start = sec.find(b"vermagic=")
        end = sec.find(b"\x00", start)
        if start == -1 or end == -1:
            continue
        sec_new = sec[:start] + new_vm + sec[end:]
        with open(tmp_path, "wb") as f:
            f.write(sec_new)
        subprocess.run([objcopy, "--update-section", f".modinfo={tmp_path}", ko], check=True)
        print(f"Patched vermagic proprietary module: {ko}")
PY
    rm -f "${ROOT_DIR}/modinfo.tmp"
  fi

  mkfs.erofs -zlz4hc --mount-point="/${part}" "${AK3_DIR}/new_${part}.img" "${extract_dir}"
done

for img in new_vendor_boot.img new_vendor_dlkm.img new_system_dlkm.img; do
  if [ ! -s "${AK3_DIR}/${img}" ]; then
    echo "Error: artefak '${AK3_DIR}/${img}' tidak valid atau kosong!" >&2
    exit 1
  fi
done

echo "=== Ukuran artefak final di ${AK3_DIR} ==="
ls -lh "${AK3_DIR}"/*.img "${AK3_DIR}/Image.gz"

(
  cd "${AK3_DIR}"
  zip -r9 "${ROOT_DIR}/${ZIP_NAME}" . -x ".git/*" ".git" "README.md"
)

echo "Selesai: ${ZIP_NAME}"

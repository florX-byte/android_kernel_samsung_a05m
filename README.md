# Custom Kernel For Samsung Galaxy A05 (SM-A055F/M)

Custom Linux `6.6` Kernel for **Samsung Galaxy A05 (A055F/M)** running **One UI 7 (Android 15)**.

## Key Features
- **KernelSU Next + SUSFS:** Built-in root solution with enhanced root-hiding capabilities for banking apps.
- **Automated CI/CD Build:** Ready to compile directly via GitHub Actions.

## Experimental / Testing Features
*(Currently under active testing on `6.6` base)*
- **Restored `ramoops` / `pstore` Console:** Force-binds `mblock-14-pstore` (`0x4d010000`) to bring back early boot & panic kernel logs (`console-ramoops-0`) on `6.6`.
- **USB-Free Recovery Combo (`Power + Vol Up`):** Hold **Power + Volume Up for 3 seconds** anywhere (even during a bootloop without a USB cable connected) to trigger a warm reboot straight into custom recovery (TWRP).

---

## Build Requirements
- Basic familiarity with Linux CLI and Git
- Ubuntu/Debian environment (or GitHub Actions runner) with at least 4 cores & 8 GB RAM recommended for Bazel/Kleaf builds

## How to Build (Local CLI)
1. Clone this repository:
   ```bash
   git clone --depth=1 https://github.com
   cd android_kernel_samsung_a05m
   ```
2. Download `toolchain.tar.gz` from [Samsung Open Source](https://samsung.com) or via [Google Drive Mirror](https://google.com).
3. Extract `toolchain.tar.gz` into the root directory of the kernel source:
   ```bash
   tar -xzf toolchain.tar.gz
   ```
4. Run the build script:
   ```bash
   bash build_kernel.sh
   ```
5. Once finished, the flashable AnyKernel3 archive (`a05m-6.6-kernel-*.zip`) will be generated automatically.

## How to Build (GitHub Actions)
1. Go to the **Actions** tab in this repository.
2. Select the **Build Kernel** workflow and click **Run workflow**.
3. Download the generated flashable `.zip` from the **Artifacts** section once the build completes.

---

## Installation
- Flash the resulting `.zip` file via Custom Recovery (TWRP / OrangeFox).
- **Note:** This kernel is strictly for **Android 15 (One UI 7) / `6.6` kernel base**. Do not flash on `4.19` firmware.

## Credits & Acknowledgments
- **Samsung Open Source** for the base `6.6` kernel source
- **[Theman-Fromfar](https://github.com/Theman-Fromfar)** for the base `a05m` `6.6` build structure
- **[rsuntk](https://github.com/rsuntk)** for KernelSU/RKSU references on `a05m`
- **KernelSU Next & SUSFS** teams

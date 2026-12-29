# GP108 / MX150 Bring-Up on MECHREVO S1 (`gp108-mx150` branch)

This branch adds a first **GP108 (Pascal SM 6.1, chipset `0x138`)** port of the driver for the
**MECHREVO S1** (i5-8250U / i7-8550U + UHD 620 `8086:5917` + GeForce MX150 2 GiB GDDR5,
muxless Optimus) target.  The MX350 (GP107 `10de:1c94`) path is preserved; every change is
selected at runtime from `NV_PMC_BOOT_0` / PCI ID, never from static assumptions.

> Status: **source-level bring-up, not hardware-verified yet.**  It compiles from the same
> sources but needs a macOS build + on-device validation (see "Bring-up checklist" below).
> Do not put this EFI on the internal disk before it boots from USB.

## 1. Hardware differences that matter

| Item | MX350 (GP107, reference) | MX150 (GP108, MECHREVO S1) |
| --- | --- | --- |
| Chipset / `PMC_BOOT_0[28:20]` | `0x137` | `0x138` |
| PCI IDs | `10de:1c94`, `10de:1c8d` | `10de:1d10`, `10de:1d12` (both matched) |
| Topology | 2 GPC, TPC `2 + 3` = 5 TPC, 6 SM | 1 GPC, 3 TPC, 3 SM |
| GR engine descriptor | `gp107_gr` (Nouveau) | **same** `gp107_gr` callbacks; only ACR bld is `v2` |
| GR firmware | `nvidia/gp107/gr/*` | **unique** `nvidia/gp108/gr/{fecs,gpccs}_{sig,inst,data}.bin`; `*_bl.bin` and `sw_*` are byte-identical to GP107/GP102 |
| FECS/GPCCS ACR bootloader descriptor | `flcn_bl_dmem_desc_v1` (76 B) | `flcn_bl_dmem_desc_v2` (84 B, `argc=argv=0`) |
| VRAM | 2 GiB GDDR5, 2502 MHz | 2 GiB GDDR5, 1502 MHz (6 Gbps, 64-bit) |
| TPC / ROP | 5 TPC / 16 ROP | 3 TPC / 16 ROP |
| iGPU | Comet Lake-U `8086:9b41` | Kaby Lake-R UHD 620 `8086:5917` |

The GR initialization chain itself is shared by GP107 and GP108 in Nouveau
(`gp108_gr_new()` loads `gp107_gr`), so `gr_sw_01.h`, `gr_mmio_01.h`, `gr_init_01.h`,
`gr_golden_01.h` and `gr_compute_01.h` are reused.  What differs is **firmware, the ACR
bootloader descriptor version, topology-dependent register values and context sizes**.

## 2. Changes in this branch

### PascalGPU.kext (0.47.0-mx150)

- `Info.plist`: matches `0x1c9410de 0x1c8d10de 0x1d1010de 0x1d1210de` (the `IONameMatch`
  restriction to `pci10de,1c94` was removed so the multi-ID match actually applies).
- `fw_table_01.h`: 6 new SHA-256 entries for `nvidia/gp108/gr/{fecs,gpccs}_{sig,inst,data}.bin`
  (`kFwCount` 31 -> 37).  `fFw[]` enlarged to 64 slots; `fwLoad()` now fills **every** table
  slot whose size+SHA-256 matches, because the GP108 `*_bl.bin` and `sw_*` blobs are identical
  to their GP107/GP102 entries and are accepted under either path.
- `grUniqueFw()` picks `gp108` vs `gp107` names for the six unique GR files; `wprLoad()`
  validates FECS/GPCCS signatures against the chip-correct `*_sig.bin`.
- Chip gate `chipArchIsSm61()` accepts `0x137` and `0x138` in `start()`, `resetGpu()`,
  `runCommand()` (previously hardcoded `== 0x137`).
- Model properties for `1d10`/`1d12`: `NVIDIA GeForce MX150`, `GP108`, 2 GiB.
- `grBuildTiles()` implements Nouveau `gf100_gr_oneinit_tiles()` for `gpc_nr` 1..2,
  `tpc_max=3`.  For GP107 it reproduces the old constants exactly (tile `[1,0,1,1,0]`,
  row offset 1, ZCULL `0x418980=0x00012100`, magic `0x0019999a`); for GP108 it yields
  tile `[0,0,0]`, row offset 2, ZCULL `0x418980=0x00000210`, magic `0x002aaaab`.
- `grInitTrace()` now loops over the **runtime** GPC count and per-GPC TPC counts, and the
  `gf117_gr_init_zcull()` register block is computed instead of hardcoded to 2 GPCs.
- `fecsTest()` validates topology per chip (GP107: 2 GPC 2+3; GP108: 1 GPC 3 TPC) and
  publishes `PS-gpc-count` / `PS-tpc-count` (consumed by the NVK patch).  For GP108 the
  FECS-reported CTX/ZCULL/PM sizes are stored in `fGrCtxSize` / `fGrZcullSize` / `fGrPmSize`
  and sanity-checked instead of being compared with the GP107 reference numbers.
- `goldenTest()` uses the same runtime topology for SM IDs, ROP/tile mapping, PPC
  floorsweep and the header check (`w0[2]==gpcNr`, `w0[9]==ZCULL size`, `w0[12]==PM size`).
  Context comparison is clamped to `fGrCtxSize`; the GP107 `kGoldenRef` comparison is not
  applied to GP108 (there is no GP107-independent reference dump for it).
- `grchTest()` context comparison is clamped to `fGrCtxSize`.
- **Clock / voltage safety defaults for GP108**:
  - the early-boot `pmu580MclkControl(2505, ...)` DRAMPLL plan (GP107 VBIOS timing) is
    **skipped** on GP108 (`PS-mclk-policy = "vbios-default (GP108)"`); the VBIOS/PMU POST
    memory clock (1502 MHz on MX150) is left untouched.  Opt-in: `-ppostmclk108`.
  - S3 wake does not run `pmu580NafllInit()` on GP108 unless `-ppostgp108nafll`; the
    580 VOLT/CLK board-object layout is tuned to the MX350 VBIOS PSV values.
- `grRecon()` no longer reads the GPC1 TPC register when GPC1 does not exist and publishes
  `PS-gpc-count` / `PS-tpc-count`.

### PG106Accel.kext (0.3.4)

- `Info.plist` adds `0x1d1010de 0x1d1210de` to `IOPCIPrimaryMatch`.

### NMIntelFB.kext (0.2.9) — Kaby Lake-R UHD 620

- `Info.plist` (`NMIntelFB` and `NMIntelFBClaim`) adds `0x59178086` (KBL-R UHD 620, i5-8250U /
  i7-8550U) and `0x59168086` (KBL-U HD 620).
- `display_ids.inc` adds `0x5917` / `0x5916` / `0x5912` / `0x591b` / `0x591e` as Gen9 (`9`).
- The Pipe B HDMI / GMBUS / DPLL code already states SKL/KBL/CFL/CML support; validate panel
  power, backlight PWM and HDMI EDID on the S1.

### Tools

- `tools/pmu580/pack_wpr_580.py`:
  - `--gp108` (or a GR firmware directory whose name contains `gp108`) switches FECS/GPCCS
    to `flcn_bl_dmem_desc_v2` (84-byte bootloader descriptor, `argc=argv=0`,
    `FALCON_DMAIDX_UCODE`, `code_dma_base = img + app_start + resident_code_offset`), keeps
    `LSF_FORCE_PRIV_LOAD` on GPCCS and leaves SEC2 v2 (`argc=1, argv=0x01000000`) unchanged.
  - GP107 output is unchanged (`v1`, 76-byte descriptor).
- `tools/pmu580/mx350-governor.c`: reads `PS-chipset`; refuses to run on anything other than
  `GP107` unless `MX350_GOVERNOR_ALLOW_GP108=1` is set (tier table is MX350-specific).
- `tools/pmu580/mx350-pmu580-nafll.sh`: skips the MX350 NAFLL board objects + 1442.812 MHz
  lock on non-GP107 chipsets (override marker `/var/db/mx350-pmu580-nafll-force`).

### User-space (already prepared upstream)

`patches/nvk-mesa263-pascal-adaptive-gp107-gp108.patch` already contains the MX150/MX250
SKU table (`0x1d10`, `0x1d12`, `0x1d52`, `0x1d13`, ...), reads `PS-vram-total-mb`,
`PS-gpc-count`, `PS-tpc-count` from PascalGPU and restricts the GP107-only ZCULL block to
`chipset == 0x137` (GP108 gets no ZCULL block until its parameters are verified).  The
NVMTL/NVK bundle still has to be rebuilt with that patch on macOS.

## 3. Bring-up checklist (on macOS, from a USB EFI)

1. **Build the kexts** (`PascalGPU`, `PG106Accel`, `NMIntelFB`) from this branch as Release
   `x86_64` (`minos 12.0`), copy into `EFI/OC/Kexts` and add them to `config.plist`
   (`PascalGPU` / `PG106Accel` / `NMIntelFB` + its `NMIntelFBClaim` / `NMIntelFBPanel` are
   separate personalities inside the same kext).
2. **Firmware files** (not in this repository) in a folder, e.g.
   `/usr/local/share/pascalgpu/fw580/`:
   - `linux-firmware`: `nvidia/gp108/gr/*.bin` (all 12 files), `nvidia/gp102/acr/*.bin`,
     `nvidia/gp102/sec2/*.bin` (the 580-version ones used by `mx350-prepare-vulkan`),
     `nvidia/gp102/nvdec/scrubber.bin`.
   - NVIDIA 580 blobs expected by the scripts: `pmu-gp102-{desc,image,sig}-580.196.bin`,
     `sec2-gp102-{desc,image,sig}-580.196.bin`, `ucode_load-1.bin`.
3. **Pack the GP108 WPR**:
   ```sh
   python3 tools/pmu580/pack_wpr_580.py <580_fw_dir> <linux-firmware>/nvidia/gp108/gr <out_dir> --gp108
   ```
   The script auto-detects `gp108` from the directory name; the output is `wpr_580_pmu.bin`
   with 84-byte FECS/GPCCS bld descriptors.  Upload with `pmu580ctl fw-upload` /
   `pmu580ctl wpr-upload` (or the `mx350-prepare-vulkan` staging path).
4. **Boot args** (start from the README set, without the optional experiments):
   ```
   -ppost darkwake=0 ps2kbdonly=1 -amfipassbeta -ppost pga_panel=1 pga_stage=3 amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0 pga_pcie3=1
   ```
   Keep `-ppostmclk108` and `-ppostgp108nafll` **off** until basic bring-up passes; set
   `SetApfsTrimTimeout = 0`.
5. **Check identification**:
   ```sh
   ioreg -r -c PascalGPU -l | grep -E 'PS-(chip-arch|chipset|pci-identity|gpc-count|tpc-count|mclk-policy|version|result)'
   ```
   Expected: `PS-chip-arch = 0x138`, `PS-chipset = GP108`, `PS-pci-identity = 10de:1d10`
   (or `1d12`), `PS-gpc-count = 1`, `PS-tpc-count = 3`.
6. **Run the staged tests** and collect properties:
   ```sh
   sudo pascalctl test acr
   sudo pascalctl test fecs      # PS-fecs-gpc-nr / tpc-nr0 / ctx-size / zcull-size / pm-size
   sudo pascalctl test golden    # PS-golden-sha256 / header-ok / diff-words
   sudo pascalctl test grch
   ```
   If `golden` reports `intestazione diversa` (header mismatch), the `w0[1]`, `w0[2]`,
   `w0[9]`, `w0[12]`, `w0[13]` values are in `PS-golden-*` / the diff list; the header rule
   in `goldenTest()` is the only place that needs adjusting with the real numbers.
7. **Only after `fecs`/`golden`/`grch` pass**, copy the EFI to the internal ESP and enable
   the user-space NVMTL/NVK bundle built with the GP108 patch.

## 4. Known limitations / what still needs hardware data

- **FECS context sizes for GP108 are unknown until measured**; the driver records them and
  clamps comparisons, but the exact `ctx/zcull/pm` values must be captured on the S1.
- **Golden header layout for GP108** (word positions `w0[1]`, `w0[13]`, ...) is inferred from
  GP107; adjust after the first `golden` run.
- **NAFLL/Vcore scaling** is intentionally not initialized on GP108: the 580 board-object
  tables embed MX350 VBIOS PSV values (700..1050 mV, 6250 uV step) and the governor tier
  table (810..2936 MHz GPC2CLK / 800..1025 mV).  MX150 boost is 1038 MHz GPCCLK; a GP108
  VBIOS/fuse dump is needed to build a safe table.
- **MCLK overclock** stays at the VBIOS default (1502 MHz); the 2505 MHz DRAMPLL plan is
  GP107-only.
- **Topology is assumed to be 1 GPC / 3 TPC** (all MX150 parts are GP108 with 3 TPC / 384
  CUDA cores); a 2 TPC part (MX230-style) would still pass the topology check (`t0` 1..3)
  but golden sizing/ROP mapping must be rechecked.
- **NMIntelFB** needs validation of KBL-R panel power sequencing, backlight PWM and HDMI
  on the S1's 1080p eDP panel.
- **AC 3168** Wi-Fi is unrelated to this driver (ForbiddenItlwm handles it).

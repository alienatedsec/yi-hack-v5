# HiSilicon MPP SDK (for hwsnap)

The `hwsnap` hardware snapshot tool links against the HiSilicon MPP
(Media Process Platform) API. The MPP SDK is **proprietary** and cannot
be redistributed, so this directory is gitignored.

To build `hwsnap` (and therefore enable the `SNAPSHOT=hw` mode), place
the MPP SDK under `mpp/` in this directory with the following layout:

```
src/hisdk/mpp/
├── include/
│   ├── hi_comm_venc.h
│   ├── mpi_venc.h
│   └── ...
└── lib/
    ├── libmpi.a
    ├── libupvqe.a
    ├── libdnvqe.a
    └── libVoiceEngine.a
```

Expected toolchain: `arm-hisiv300-linux-uclibcgnueabi` (armv5te /
arm926ej-s), matching the rest of yi-hack-v5 builds.

The SDK is the same one used to build the stock camera firmware
(rmm links MPP statically; the camera has no libmpi.so). The YI
cameras use the HiSilicon Hi3518EV200-family chips.

**Known working source** (verified 2026-11-22): the Hi3518E SDK
V1.0.4.0 referenced by this project's wiki
([Editing Project Setup Hints v5 → Install Tutorials for Hi SDK Setup](https://github.com/alienatedsec/yi-hack-v5/wiki/Editing-Project-Setup-Hints-v5#install-tutorials-for-hi-sdk-setup))
is a 1.01 GB `Hi3518E_SDK_V1.0.4.0.tgz` meta-archive (Google Drive,
link on that wiki page) containing, among other things:

```
Hi3518E_SDK_V1.0.4.0/
└── package/
    ├── mpp.tgz          <- MPP: headers + libraries (what we need)
    ├── osdrv.tgz        <- OS drivers; also bundles the
    │                        arm-hisiv300-linux uclibc toolchain
    ├── drv.tgz
    ├── rootfs_uclibc.tgz
    └── image_uclibc_{hi3516cv200,hi3518ev200,hi3518ev201}/  (board images)
```

On a Linux box with the cross toolchain in place:

```
tar -xzf Hi3518E_SDK_V1.0.4.0.tgz
cd Hi3518E_SDK_V1.0.4.0
source sdk.unpack            # unpacks the nested package/*.tgz
# then map the unpacked MPP tree onto this directory:
#   mpp/include -> <unpacked MPP>/include
#   mpp/lib     -> <unpacked MPP>/lib  (need the four .a files above)
```

Note: the stock SDK may ship MPP as shared objects; if `lib/*.a` are
absent, the prebuilt MPP object files can be re-archived
(`ar rcs libmpi.a <mpp objects>`) or the Makefile in `src/hwsnap`
adjusted to link the `.so`s.

If the SDK is missing, `compile.hwsnap` skips the build with a notice
and the rest of the package is unaffected: snapshots keep working in
the default legacy mode (`SNAPSHOT=yes`).

The tool was originally developed for yi-hack-v6 by Lino Barreca
(https://github.com/LinoBarreca/yi-hack-v6).

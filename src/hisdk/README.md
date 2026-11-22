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
(rmm links it statically; the camera has no libmpi.so). Obtain it from
the HiSilicon SDK archive for your chip (Hi3519 for YI cameras), or
extract it from a vendor SDK.

If the SDK is missing, `compile.hwsnap` skips the build with a notice
and the rest of the package is unaffected: snapshots keep working in
the default legacy mode (`SNAPSHOT=yes`).

The tool was originally developed for yi-hack-v6 by Lino Barreca
(https://github.com/LinoBarreca/yi-hack-v6).

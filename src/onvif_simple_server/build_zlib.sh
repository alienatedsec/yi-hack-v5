#!/bin/sh
# Build zlib 1.3.1 as a static library for arm-hisiv300-linux-uclibcgnueabi.
# zlib is absent from the sysroot; the upstream onvif_simple_server
# includes <zlib.h> unconditionally (utils.c).
set -e
CC=${CC:-arm-hisiv300-linux-uclibcgnueabi-gcc}
AR=${AR:-arm-hisiv300-linux-uclibcgnueabi-ar}
RANLIB=${RANLIB:-arm-hisiv300-linux-uclibcgnueabi-ranlib}
PREFIX=${PREFIX:-zlib-install}
SRC=zlib-1.3.1
TARBALL=https://www.zlib.net/zlib-1.3.1.tar.gz

if [ ! -d "$SRC" ]; then
    wget -q "$TARBALL" -O zlib.tar.gz
    tar xzf zlib.tar.gz
fi
cd "$SRC"
CC="$CC" AR="$AR" RANLIB="$RANLIB" ./configure --prefix="../$PREFIX" --static
make -j2
make install
echo "zlib built: ../$PREFIX/lib/libz.a"

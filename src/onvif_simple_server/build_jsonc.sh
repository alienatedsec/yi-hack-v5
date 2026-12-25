#!/bin/sh
# Build json-c 0.19 as a static library for arm-hisiv300-linux-uclibcgnueabi.
# json-c 0.19 ships CMake only and the VM has no cmake, so generate the
# three CMake-produced headers (config.h, json_config.h, json.h) from
# their templates and compile the library sources directly.
set -e
CC=${CC:-arm-hisiv300-linux-uclibcgnueabi-gcc}
AR=${AR:-arm-hisiv300-linux-uclibcgnueabi-ar}
PREFIX=${PREFIX:-json-c-install}
SRC=json-c-json-c-0.19-20260627
TARBALL=https://github.com/json-c/json-c/archive/refs/tags/json-c-0.19-20260627.tar.gz

if [ ! -d "$SRC" ]; then
    wget -q "$TARBALL" -O json-c.tar.gz
    tar xzf json-c.tar.gz
fi
cd "$SRC"
mkdir -p build
# Generate config.h / json_config.h from cmake/*.in: define everything
# except features uClibc ARM lacks (threading, getrandom, arc4random,
# vasprintf, xlocale, sys/cdefs, decl checks, __thread).
for tmpl in cmake/config.h.in cmake/json_config.h.in; do
    out=build/$(basename "$tmpl" .in)
    python3 - "$tmpl" "$out" <<'PYEOF'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
DROP = {
    "ENABLE_RDRAND", "OVERRIDE_GET_RANDOM_SEED", "ENABLE_THREADING",
    "HAS_GNU_WARNING_LONG", "HAVE_ARC4RANDOM", "HAVE_VASPRINTF",
    "HAVE_XLOCALE_H", "HAVE_BSD_STDLIB_H", "HAVE_GETRANDOM",
    "HAVE_SYS_RANDOM_H", "HAVE_SYS_CDEFS_H", "HAVE_SYS_PARAM_H",
    "HAVE_DOPRNT", "HAVE___THREAD", "NEWLOCALE_NEEDS_FREELOCALE",
    "size_t", "const",
    "HAVE_USELOCALE", "HAVE_DUPLOCALE", "HAVE_SETLOCALE",
}
VALUES = {
    "SIZEOF_INT": 4, "SIZEOF_INT64_T": 8, "SIZEOF_LONG": 4,
    "SIZEOF_LONG_LONG": 8, "SIZEOF_SIZE_T": 4, "SIZEOF_SSIZE_T": 4,
    "PACKAGE": '"json-c"', "PACKAGE_NAME": '"json-c"',
    "PACKAGE_TARNAME": '"json-c"', "PACKAGE_BUGREPORT": '"json-c"',
    "PACKAGE_VERSION": '"0.19"', "PACKAGE_STRING": '"json-c 0.19"',
    "VERSION": '"0.19"',
}
out = []
for line in open(src):
    m = re.match(r"^#cmakedefine\s+(\w+)(?:\s+@\w+@)?\s*$", line)
    if m:
        name = m.group(1)
        if name in DROP or name.startswith("HAVE_DECL_"):
            continue
        if name in VALUES:
            out.append("#define %s %s\n" % (name, VALUES[name]))
        else:
            out.append("#define %s 1\n" % name)
    elif "#cmakedefine" in line or "@" in line:
        continue  # drop strtoll/strtoull fallback blocks and other @VAR@ lines
    else:
        out.append(line)
open(dst, "w").writelines(out)
PYEOF
done
# json.h from json.h.cmakein
sed -e 's|@JSON_H_JSON_POINTER@|#include "json_pointer.h"|' \
    -e 's|@JSON_H_JSON_PATCH@|#include "json_patch.h"|' \
    json.h.cmakein > build/json.h

SRCS="arraylist.c debug.c json_c_version.c json_object.c json_object_iterator.c \
json_tokener.c json_util.c json_visit.c linkhash.c printbuf.c random_seed.c \
strerror_override.c json_pointer.c json_patch.c"
OBJS=""
for f in $SRCS; do
    o="build/${f%.c}.o"
    $CC -I. -Ibuild -Os -c "$f" -o "$o"
    OBJS="$OBJS $o"
done
mkdir -p "../$PREFIX/lib" "../$PREFIX/include/json-c"
$AR rcs "../$PREFIX/lib/libjson-c.a" $OBJS
cp build/json.h build/json_config.h build/config.h arraylist.h debug.h \
   json_c_version.h json_inttypes.h json_object.h json_object_iterator.h \
   json_pointer.h json_patch.h json_tokener.h json_types.h json_util.h \
   json_visit.h linkhash.h printbuf.h "../$PREFIX/include/json-c/"
echo "json-c built: ../$PREFIX/lib/libjson-c.a"

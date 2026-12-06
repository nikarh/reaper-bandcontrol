#!/usr/bin/env bash
# Builds the Linux extension for an architecture with zig against glibc 2.28, so that it loads on every distribution
# with glibc 2.28 or newer (Debian 10, Ubuntu 18.10, Fedora 29, RHEL/Alma/Rocky 8 and newer), and checks it without
# running it, so that it works for an architecture the machine can't run: the architecture, that it needs only glibc's
# own libraries and no glibc newer than 2.28, and that it exports what REAPER calls. aarch64 is cross-compiled. Run it
# through `mise run build:linux`, which provides zig and cargo-zigbuild.
#
#   scripts/build-linux.sh <x86_64|aarch64> [output directory, default dist]
set -euo pipefail
cd "$(dirname "$0")/.."
arch=$1 out=${2:-dist}
case "${arch}" in
  x86_64) machine='Advanced Micro Devices X86-64' loader=ld-linux-x86-64.so.2 ;;
  aarch64) machine=AArch64 loader=ld-linux-aarch64.so.1 ;;
  *) echo "unknown architecture: ${arch}" >&2 && exit 2 ;;
esac
glibc=2.28
# glibc's libraries a binary linked against glibc 2.28 may need: libpthread, libdl and librt were merged into libc
# only in 2.34.
libraries=(libc.so.6 libm.so.6 libpthread.so.0 libdl.so.2 librt.so.1 "${loader}")
export LC_ALL=C

cargo zigbuild --release --locked -p reaper-bandcontrol --lib --target "${arch}-unknown-linux-gnu.${glibc}"
mkdir -p "${out}"
file=${out}/reaper_bandcontrol-linux-${arch}.so
cp "target/${arch}-unknown-linux-gnu/release/libreaper_bandcontrol.so" "${file}"

fail() {
  echo "${file}: $1" >&2
  exit 1
}
[[ $(readelf -hW "${file}" | sed -n 's/^ *Machine: *//p') == "${machine}" ]] || fail "not an ${arch} library"
mapfile -t needed < <(readelf -dW "${file}" | sed -n 's/.*(NEEDED).*\[\(.*\)\]$/\1/p')
printf '%s\n' "${needed[@]}" | grep -qxF libc.so.6 || fail "not linked against glibc"
for lib in "${needed[@]}"; do
  printf '%s\n' "${libraries[@]}" | grep -qxF "${lib}" || fail "needs ${lib}, which isn't part of glibc"
done
newest=$(readelf -VW "${file}" | grep -o 'GLIBC_[0-9.]*' | sed 's/GLIBC_//' | sort -uV | tail -n 1)
[[ $(printf '%s\n' "${newest}" "${glibc}" | sort -V | tail -n 1) == "${glibc}" ]] \
  || fail "needs glibc ${newest}, newer than ${glibc}"
# REAPER calls ReaperPluginEntry, and on Linux first SWELL_dllMain to hand over its SWELL functions.
exports=$(readelf -W --dyn-syms "${file}" | awk '$5 == "GLOBAL" && $7 != "UND" { print $8 }')
for symbol in ReaperPluginEntry SWELL_dllMain; do
  grep -qxF "${symbol}" <<< "${exports}" || fail "doesn't export ${symbol}"
done
echo "${file}: ${arch}, ${needed[*]}, glibc ${newest}, exports ${exports//$'\n'/ }"

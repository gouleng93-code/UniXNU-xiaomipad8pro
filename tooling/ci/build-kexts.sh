#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Our native kexts for the 27.3 line on a machine that has run tooling/ci/k27-kernel.sh (the k27 tree with its native kernel and the
# kernel's object recipes, which every kext compiles with): inside tooling/ci/with-kernelcache.sh (the kernelcache member only, deleted
# afterwards) the 27.3 clone of the tree is prepared and its kernel relinked at the collection's addresses
# (tooling/k273/prepare-k27-tree.sh), then tooling/k27/build-native-image.sh builds the kexts of configs/k27-native-kexts.txt and
# stops there (PIANO_STOP_AFTER=kexts): no kernel collection, ADT or image is made (those are built on the user's side).
#
#   tooling/ci/build-kexts.sh      -> $OUT/piano-kexts.tar.gz (out/native-kexts: our objects only), $OUT/kernel-k273-native.macho, *.sha256
#   Environment: WORK, OUT, K27_DIR, K27_TREE_TOP as tooling/ci/k27-kernel.sh.
set -euo pipefail
set -x
D=$(cd "$(dirname "$0")/../.." && pwd); cd "$D"
WORK=${WORK:-$PWD/out/ci}; OUT=${OUT:-$WORK/out}; M=${K27_DIR:-$WORK/k27-tree}; TOP=${K27_TREE_TOP:-0066}
[ -f "$M/out/k27/kernel-k27-$TOP-native.macho" ] || { echo "no $M/out/k27/kernel-k27-$TOP-native.macho: tooling/ci/k27-kernel.sh first" >&2; exit 1; }
mkdir -p "$OUT" out/k27 out/k273
# kext sources include <IOKit/storage/...>; the fakeroot's Kernel.framework headers only carry IOKitUser for those,
# so merge the KDK's Kernel.framework headers into the fakeroot (adds IOKit/storage, IOKit/..., keeps existing files).
FRH=$M/out/x12377/fakeroot/System/Library/Frameworks/Kernel.framework/Versions/A/Headers
KDKH=$M/out/k27/kdk-notb/System/Library/Frameworks/Kernel.framework/Headers
if [ -d "$FRH" ] && [ -d "$KDKH" ]; then
  echo "merging KDK Kernel.framework headers into the fakeroot"
  rsync -a --ignore-existing "$KDKH/" "$FRH/"
fi
# and put the KDK Kernel headers on the compiler search path for every kext TU
# (no CPATH: the KDK headers are merged into the k273 tree's fakeroot after prepare)
echo "DIAG sdk=$(xcrun --show-sdk-path 2>/dev/null || echo none)"
echo "DIAG xcode-select=$(xcode-select -p 2>/dev/null || echo none)"
for d in "$M/out/k27/kdk-notb" "/Library/Developer/KDKs"; do
  echo "DIAG dir $d:"; ls "$d" 2>&1 | head -5
done
echo "DIAG find header:"; find "$M" -name 'IOBlockStorageDevice.h' 2>/dev/null | head -5
find /Library/Developer/KDKs -name 'IOBlockStorageDevice.h' 2>/dev/null | head -5
find "$(xcrun --show-sdk-path 2>/dev/null)" -name 'IOBlockStorageDevice.h' 2>/dev/null | head -5
find /Applications -maxdepth 6 -name 'IOBlockStorageDevice.h' 2>/dev/null | head -5
export WORK OUT M TOP
bash tooling/ci/with-kernelcache.sh bash -c '
  set -euo pipefail
  T=$WORK/k273-tree
  set +e
  PREP=$(K273_TREE=$T PIANO_K27_TREE=$M bash tooling/k273/prepare-k27-tree.sh "$TOP" 2>&1)
  prc=$?
  set -e
  if [ $prc -ne 0 ]; then echo "prepare-k27-tree failed rc=$prc"; echo "$PREP" | tail -40; exit 1; fi
  K=$(echo "$PREP" | tail -1)
  echo "prepare-k27-tree: $K"
  FW=$T/out/x12377/fakeroot/System/Library/Frameworks
  SDKFW=$(xcrun --show-sdk-path 2>/dev/null)/System/Library/Frameworks
  for fw in Kernel IOKit; do
    for dst in "$FW/$fw.framework/Headers" "$FW/$fw.framework/Versions/A/Headers"; do
      [ -d "$dst" ] || continue
      if [ -d "$SDKFW/$fw.framework/Versions/A/Headers" ]; then
        echo "merging SDK $fw headers into $dst"
        rsync -a --ignore-existing "$SDKFW/$fw.framework/Versions/A/Headers/" "$dst/"
      fi
      if [ -d "$M/out/k27/kdk-notb/System/Library/Frameworks/$fw.framework/Headers" ]; then
        echo "merging KDK $fw headers into $dst"
        rsync -a --ignore-existing "$M/out/k27/kdk-notb/System/Library/Frameworks/$fw.framework/Headers/" "$dst/"
      fi
    done
  done
  # TargetConditionals.h and friends live in the SDK's usr/include
  SDKINC=$(xcrun --show-sdk-path 2>/dev/null)/usr/include
  FRINC=$T/out/x12377/fakeroot/usr/include
  if [ -d "$SDKINC" ] && [ -d "$FRINC" ]; then
    for h in TargetConditionals.h Availability.h AvailabilityInternal.h AvailabilityVersions.h; do
      [ -f "$SDKINC/$h" ] && [ ! -e "$FRINC/$h" ] && cp "$SDKINC/$h" "$FRINC/$h" && echo "copied $h"
    done
  fi
  [ -f "$K" ] || { echo "prepare-k27-tree.sh gave no kernel" >&2; exit 1; }
  cp "$K" "$OUT/kernel-k273-native.macho"
  PIANO_K27_TREE=$T K27_KERNEL=$K KC_BASE=$K273_KC KC_BUILDER=k27/kc-build273-piano.py PIANO_ADT_IDENTITY=configs/k273-adt.toml \
    PIANO_STOP_AFTER=kexts bash tooling/k27/build-native-image.sh
' 2>&1 | tee "$OUT/kexts-build.log"
rc=${PIPESTATUS[0]}
[ "$rc" -eq 0 ] || { echo "kexts build failed rc=$rc"; tail -80 "$OUT/kexts-build.log"; exit "$rc"; }
# our objects only (out/native-kexts/NAME/*.o, no generated headers or host-test outputs) and the descriptors; nothing of the
# kernelcache is in there
( cd out && find native-kexts -type f -name '*.o' | sort > "$WORK/kext-objects.txt" )
[ -s "$WORK/kext-objects.txt" ] || { echo "no kext objects under out/native-kexts" >&2; exit 1; }
tar -C out -czf "$OUT/piano-kexts.tar.gz" -T "$WORK/kext-objects.txt" -C "$D" tooling/k27/kext
( cd "$OUT" && shasum -a 256 piano-kexts.tar.gz kernel-k273-native.macho > kexts.sha256 && cat kexts.sha256 )

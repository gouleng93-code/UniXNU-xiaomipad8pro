#!/bin/bash
# Inner steps of tooling/ci/build-kexts.sh, run inside tooling/ci/with-kernelcache.sh.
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
SDKINC=$(xcrun --show-sdk-path 2>/dev/null)/usr/include
FRINC=$T/out/x12377/fakeroot/usr/include
if [ -d "$SDKINC" ] && [ -d "$FRINC" ]; then
  for h in TargetConditionals.h Availability.h AvailabilityInternal.h AvailabilityVersions.h; do
    if [ -f "$SDKINC/$h" ] && [ ! -e "$FRINC/$h" ]; then cp "$SDKINC/$h" "$FRINC/$h"; echo "copied $h"; fi
  done
fi
[ -f "$K" ] || { echo "prepare-k27-tree.sh gave no kernel" >&2; exit 1; }
cp "$K" "$OUT/kernel-k273-native.macho"
PIANO_K27_TREE=$T K27_KERNEL=$K KC_BASE=$K273_KC KC_BUILDER=k27/kc-build273-piano.py PIANO_ADT_IDENTITY=configs/k273-adt.toml \
  PIANO_STOP_AFTER=kexts bash tooling/k27/build-native-image.sh

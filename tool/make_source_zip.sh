#!/bin/bash
# Usage: tool/make_source_zip.sh <out.zip>   (run from anywhere)
# Zips the NeonDL source without build outputs, caches, APKs, screenshots,
# reference images or signing secrets.
set -e
out=${1:?out.zip}
cd "$(dirname "$0")/../.."
rm -f "$out"
zip -qr "$out" neondl \
  -x 'neondl/build/*' 'neondl/.dart_tool/*' 'neondl/android/.gradle/*' 'neondl/android/.kotlin/*' \
     'neondl/*.apk' 'neondl/screenshots/*' 'neondl/ref/*' \
     'neondl/android/app/*.jks' 'neondl/android/app/*.keystore' 'neondl/*.jks' \
     'neondl/android/app/key.properties' 'neondl/android/key.properties' 'neondl/android/local.properties' \
     'neondl/android/app/build/*' 'neondl/packages/*/.dart_tool/*' 'neondl/packages/*/build/*'
echo "$out: $(stat -c %s "$out") bytes"

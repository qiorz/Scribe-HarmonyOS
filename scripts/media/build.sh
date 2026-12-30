#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/bin:$PATH
cd "$(dirname "$0")/../.."
dest=entry/src/main/cpp/media/ffmpeg
mkdir -p .cache/media/tmp "$dest"
cd .cache/media
export TMPDIR="$PWD/tmp" TEMP="$PWD/tmp" TMP="$PWD/tmp"
archive=ffmpeg-8.0.2.tar.bz2
if [[ ! -f $archive ]]; then
  if [[ -n ${FFMPEG_ARCHIVE:-} ]]; then
    cp "$FFMPEG_ARCHIVE" "$archive"
  else
    curl -fSL --proto "=https" --proto-redir "=https" "https://ffmpeg.org/releases/$archive" -o "$archive"
  fi
fi
echo "2a8b8840c0bc78f5ed1576f98eba7df00c05f87fd6d07fad16efcd9333016edf  $archive" | sha256sum -c -
ndk=${OHOS_NATIVE:-D:/ohosndk}
bin=$ndk/llvm/bin
[[ -x "$bin/clang.exe" && $ndk != *" "* ]] || { echo "Set OHOS_NATIVE to a space-free Windows native SDK path with forward slashes" >&2; exit 1; }
work=$(mktemp -d build.XXXXXXXX)
tar -xjf "$archive" -C "$work" --strip-components=1
cd "$work"
prefix=../../../$dest
audio=$(awk '/audio codecs/{a=1} /subtitles/{a=0} a && /^extern .* ff_.*_decoder;/ {sub(/.* ff_/, ""); sub(/_decoder;.*/, ""); print}' libavcodec/allcodecs.c | paste -sd, -)
[[ $audio == *opus* && $audio == *aac* ]]
./configure --prefix="$prefix" --target-os=linux --arch=aarch64 --cpu=armv8-a \
  --enable-cross-compile --host-cc=gcc --cc="$bin/clang.exe" --cxx="$bin/clang++.exe" \
  --ar="$bin/llvm-ar.exe" --nm="$bin/llvm-nm.exe" --ranlib="$bin/llvm-ranlib.exe" --strip="$bin/llvm-strip.exe" \
  --extra-cflags="--target=aarch64-linux-ohos --sysroot=$ndk/sysroot -D__MUSL__ -O2 -fPIC" \
  --extra-ldflags="--target=aarch64-linux-ohos --sysroot=$ndk/sysroot" \
  --enable-static --disable-shared --enable-pic --disable-debug --disable-programs --disable-doc \
  --disable-gpl --disable-version3 --disable-nonfree --disable-network --disable-autodetect \
  --disable-avdevice --disable-avfilter --disable-swscale --disable-encoders --disable-muxers \
  --disable-protocols --disable-hwaccels --disable-decoders --enable-decoder="$audio" \
  --enable-pthreads --enable-zlib
for flag in NETWORK NONFREE GPL VERSION3; do
  grep -qx "#define CONFIG_${flag} 0" config.h
done
if grep -Eq "^#define CONFIG_.*_PROTOCOL 1$" config_components.h; then
  echo "Unexpected input protocol" >&2; exit 1
fi
for flag in MATROSKA_DEMUXER OPUS_DECODER AAC_DECODER PCM_S16LE_DECODER; do
  grep -qx "#define CONFIG_${flag} 1" config_components.h
done
make -j"${JOBS:-8}"
make install-libs install-headers
cp COPYING.LGPLv2.1 LICENSE.md "$prefix/"

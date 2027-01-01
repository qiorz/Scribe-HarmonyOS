#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/bin:$PATH
cd "$(dirname "$0")/../.."
cd .cache/media
mkdir -p tmp
export TMPDIR="$PWD/tmp" TEMP="$PWD/tmp" TMP="$PWD/tmp"
archive=ffmpeg-8.0.2.tar.bz2
echo "2a8b8840c0bc78f5ed1576f98eba7df00c05f87fd6d07fad16efcd9333016edf  $archive" | sha256sum -c -
if [[ ! -f host/libavformat/libavformat.a || ! -f host/libavutil/libavutil.a ]] || ! grep -qx '#define CONFIG_FLAC_DECODER 1' host/config_components.h; then
  mkdir -p host; cd host
  tar -xjf "../$archive" --strip-components=1
  ./configure --target-os=cygwin --disable-x86asm --disable-doc --disable-programs --disable-swscale --disable-avdevice --disable-avfilter --disable-network --disable-autodetect --disable-everything --enable-demuxer=matroska,wav,mov,ogg,flac --enable-decoder=opus,pcm_s16le,aac,flac --enable-parser=opus,aac,flac --disable-debug --disable-optimizations
  make -j"${JOBS:-4}"
  cd ..
fi
cpp=../../entry/src/main/cpp
g++ -std=gnu++17 -O2 -Wall -Wextra -I "$cpp" -idirafter host \
  "$cpp/media/audio.cpp" "$cpp/media/cache.cpp" ../../scripts/media/smoke.cpp \
  host/libavformat/libavformat.a host/libavcodec/libavcodec.a \
  host/libswresample/libswresample.a host/libavutil/libavutil.a -lm -pthread -lbcrypt -o smoke.exe
./smoke.exe

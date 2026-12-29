#!/bin/sh
# Builds the water library for Android arm64 with plain clang + lld (no NDK, no godot-cpp, no libc).
cd "$(dirname "$0")"
mkdir -p ../bin
clang++ --target=aarch64-linux-android29 -std=c++17 -O3 -ffast-math -fno-math-errno \
  -ffreestanding -fno-builtin -fno-exceptions -fno-rtti -fno-threadsafe-statics -fno-stack-protector \
  -fPIC -fvisibility=hidden -Wall -Wextra -Wno-unused-parameter \
  -nostdlib -shared -fuse-ld=lld -Wl,-z,max-page-size=16384 -Wl,--no-undefined \
  -Wl,-soname,librs_water.android.arm64.so -Wl,--strip-all \
  -o ../bin/librs_water.android.arm64.so rs_water_ext.cpp

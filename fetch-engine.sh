#!/bin/bash
set -euo pipefail
cd Vendor/idevice
curl -fsSL --retry 3 https://raw.githubusercontent.com/ChrisMack32/Locus/bd0c1c39509ddc76ffe2c295624df903132b556f/Vendor/idevice/libidevice_ffi.a -o libidevice_ffi.a
echo "05e6f58f082ee9f866a60763debe9b016e003005d424ac227b8d459686a2b575  libidevice_ffi.a" | shasum -a 256 -c -
lipo libidevice_ffi.a -verify_arch arm64

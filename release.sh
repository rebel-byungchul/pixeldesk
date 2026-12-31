#!/bin/bash
# 내려받아 바로 쓸 수 있는 파일을 만든다: build/PixelDesk.zip (Apple 칩과 인텔 모두)
set -euo pipefail
cd "$(dirname "$0")"
./build.sh universal
rm -f build/PixelDesk.zip
ditto -c -k --keepParent build/PixelDesk.app build/PixelDesk.zip
(cd build && shasum -a 256 PixelDesk.zip | tee PixelDesk.zip.sha256)

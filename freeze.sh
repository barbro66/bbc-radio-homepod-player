#!/bin/sh
# Freezes the Python helper into .pyibuild/dist/RadioHelper (a folder, so it starts
# at once: a single-file helper unpacks itself on every start) and adds FFmpeg.
set -eu
cd "$(dirname "$0")"
mkdir -p .pyibuild
export PYINSTALLER_CONFIG_DIR="$PWD/.pyibuild/cache"
.packaging/bin/python -m PyInstaller --noconfirm --onedir --name RadioHelper \
 --distpath .pyibuild/dist --workpath .pyibuild/work --specpath .pyibuild \
 --collect-data pyhap --collect-submodules pyatv --collect-data pyatv \
 --hidden-import PIL.PngImagePlugin --hidden-import qrcode.image.pil \
 --add-data "$PWD/stations.json:." sender.py
cp .packaging/lib/python3.13/site-packages/imageio_ffmpeg/binaries/ffmpeg-macos-aarch64-* .pyibuild/dist/RadioHelper/ffmpeg
chmod +x .pyibuild/dist/RadioHelper/ffmpeg
.pyibuild/dist/RadioHelper/RadioHelper --self-test

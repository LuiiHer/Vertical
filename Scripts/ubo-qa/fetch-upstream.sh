#!/bin/bash
set -euo pipefail
destination=${1:?Expected a new destination directory}
mkdir "$destination"
cd "$destination"
version=1.76.0
archive="uBlock0_${version}.chromium.zip"
curl -fLSs "https://github.com/gorhill/uBlock/releases/download/$version/$archive" -o "$archive"
printf '%s  %s\n' e76a1912426caa7b8679ad11dd140d1529c23db22ddbe892b6f901e9b7763456 "$archive" | shasum -a 256 -c -
unzip -q "$archive"

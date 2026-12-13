#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK path}"
: "${JAVA_HOME:?Set JAVA_HOME to JDK 21}"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/build-tools/36.0.0:$PATH"
sdk="$ANDROID_HOME/platforms/android-36/android.jar"
version="$(node -p "require('./package.json').version")"
out="$PWD/dist/Poryadok-$version-Android.apk"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
mkdir -p "$temp/res/drawable-nodpi" "$temp/classes"
cp dist/icon.png "$temp/res/drawable-nodpi/icon.png"
cp android/bell.xml "$temp/res/drawable-nodpi/"
aapt2 compile --dir "$temp/res" -o "$temp/res.zip"
aapt2 link -I "$sdk" --manifest android/AndroidManifest.xml --min-sdk-version 30 --target-sdk-version 36 \
  --version-code 10300 --version-name "$version" -A dist/www --java "$temp" "$temp/res.zip" -o "$temp/base.apk"
javac --release 11 -encoding UTF-8 -classpath "$sdk" -d "$temp/classes" android/*.java "$temp/io/github/kerysfel/poryadok/R.java"
jar cf "$temp/classes.jar" -C "$temp/classes" .
d8 --release --min-api 30 --lib "$sdk" --output "$temp" "$temp/classes.jar"
(cd "$temp" && zip -q base.apk classes.dex)
zipalign -f -p 4 "$temp/base.apk" "$temp/aligned.apk"
if [[ -f .env ]]; then source .env; fi
: "${KEYSTORE:?Set KEYSTORE to a local PKCS12 keystore}"
: "${STORE_PASSWORD:?Set STORE_PASSWORD in .env or the environment}"
export STORE_PASSWORD
apksigner sign --ks "$KEYSTORE" --ks-pass env:STORE_PASSWORD --ks-key-alias poryadok --out "$out" "$temp/aligned.apk"
apksigner verify --verbose --print-certs "$out"
echo "$out"

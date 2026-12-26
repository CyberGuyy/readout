#!/bin/zsh
# ./build.sh        builds Readout and installs it in ~/Applications
# ./build.sh test   runs the checks
set -e
cd "${0:A:h}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p build
if [[ ! -d vendor/FluidAudio ]]; then
  git clone -q --depth 1 --branch v0.18.8 https://github.com/FluidInference/FluidAudio.git vendor/FluidAudio
fi

if [[ $1 == test ]]; then
  READOUT_TESTS=1 xcrun swift build -j 4 --scratch-path build/test && exec build/test/debug/Readout
fi

xcrun swift build -c release -j 4 --scratch-path build/release
app=build/Readout.app
rm -rf $app; mkdir -p $app/Contents/{MacOS,Resources}
cp build/release/release/Readout $app/Contents/MacOS/
cp -R build/release/release/*.bundle $app/Contents/Resources/
if [[ ! -f build/AppIcon.icns ]]; then
  xcrun swiftc icon.swift -o build/icon && build/icon build/icon.png
  mkdir -p build/AppIcon.iconset
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x$s.png >/dev/null
    sips -z $((s*2)) $((s*2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x$s@2x.png >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns $app/Contents/Resources/
cat > $app/Contents/Info.plist <<'E'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Readout</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.readout.app</string>
<key>CFBundleName</key><string>Readout</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
E

# macOS ties the Accessibility permission to the signature. Signing every build with the same
# home-made certificate, kept in its own keychain here, means the permission survives rebuilds.
chain="$PWD/signing/readout.keychain-db"
if [[ ! -f $chain ]]; then
  mkdir -p signing; chmod 700 signing
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=Readout Local Signing" -keyout signing/k.pem -out signing/c.pem \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
  openssl pkcs12 -export -legacy -inkey signing/k.pem -in signing/c.pem -out signing/i.p12 -passout pass:readout 2>/dev/null \
    || openssl pkcs12 -export -inkey signing/k.pem -in signing/c.pem -out signing/i.p12 -passout pass:readout
  security create-keychain -p readout $chain
  security import signing/i.p12 -k $chain -P readout -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k readout $chain >/dev/null
  rm signing/k.pem signing/i.p12
fi
security unlock-keychain -p readout $chain
id=$(security find-identity -p codesigning $chain | awk '/Readout Local Signing/{print $2; exit}')
codesign --force --keychain $chain --sign $id --identifier local.readout.app $app

mkdir -p ~/Applications
pkill -x Readout 2>/dev/null || true
rm -rf ~/Applications/Readout.app
cp -R $app ~/Applications/
~/Applications/Readout.app/Contents/MacOS/Readout --warm >/dev/null 2>&1 || true
echo "Installed ~/Applications/Readout.app"

#!/bin/zsh
# ./build.sh [readout|radio]        builds and installs in ~/Applications (both apps if none is named)
# ./build.sh test [readout|radio]   runs the checks, silently, in about a minute
set -e
cd "${0:A:h}"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
if [[ ! -d vendor/FluidAudio ]]; then
  git clone -q --depth 1 --branch v0.18.8 https://github.com/FluidInference/FluidAudio.git vendor/FluidAudio
  rm -rf vendor/FluidAudio/.git
fi

test=; [[ $1 == test ]] && { test=1; shift }
case ${1:-both} in both) apps=(Readout DiveRadio) ;; readout) apps=(Readout) ;; radio) apps=(DiveRadio) ;; *) echo "No app called $1. Use readout or radio."; exit 1 ;; esac

if [[ -n $test ]]; then
  CHECKS=1 xcrun swift build -q -j 4 --scratch-path .build/checks
  # Side by side: the parts don't depend on each other. Each prints when it's done.
  jobs=()
  for a in $apps; do
    parts=(all); [[ $a == Readout ]] && parts=(words sound early voices controls aim app)
    for part in $parts; do
      # Settings are kept under the program's name, so each part gets a name, and settings, of its own.
      log=.build/checks/$a-$part.log me=.build/checks/debug/$a-$part
      ln -f .build/checks/debug/$a $me; defaults delete $a-$part >/dev/null 2>&1 || true
      ( $me $part >$log 2>&1 && ok=0 || ok=$?; echo "== $a $part: $(tail -1 $log)"; { grep ^skipped $log || true }; { grep -A2 ^FAIL $log || true }; defaults delete $a-$part >/dev/null 2>&1 || true; exit $ok ) & jobs+=($!)
    done
  done
  bad=0; for j in $jobs; do wait $j || bad=1; done
  echo "Full output in .build/checks/*.log"; exit $bad
fi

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

version=$(<VERSION); number=$(git rev-list --count HEAD 2>/dev/null || echo 1)
xcrun swift build -q -c release -j 4 --scratch-path .build/release

for a in $apps; do
  case $a in Readout) name="Readout" bundle=local.readout.app art=readout ;; DiveRadio) name="Dive Radio" bundle=local.diveradio.app art=dive-radio ;; esac
  app=".build/$name.app"
  rm -rf $app; mkdir -p $app/Contents/{MacOS,Resources}
  cp .build/release/release/$a $app/Contents/MacOS/
  cp -R .build/release/release/*.bundle $app/Contents/Resources/
  if [[ ! -f .build/$art.icns || assets/$art.swift -nt .build/$art.icns ]]; then
    xcrun swiftc assets/$art.swift -o .build/$art && .build/$art assets/$art.png
    set=.build/$art.iconset; mkdir -p $set
    for s in 16 32 128 256 512; do
      sips -z $s $s assets/$art.png --out $set/icon_${s}x$s.png >/dev/null
      sips -z $((s*2)) $((s*2)) assets/$art.png --out $set/icon_${s}x$s@2x.png >/dev/null
    done
    iconutil -c icns $set -o .build/$art.icns
  fi
  cp .build/$art.icns $app/Contents/Resources/AppIcon.icns
  cat > $app/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$a</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$number</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
  codesign --force --keychain $chain --sign $id --identifier $bundle $app

  mkdir -p ~/Applications
  running=; pkill -x $a 2>/dev/null && running=1
  rm -rf ~/Applications/"$name.app"
  cp -R $app ~/Applications/
  # macOS prepares the voice for each new build, about a minute. Better now than on the first sentence.
  [[ $a == Readout ]] && { ~/Applications/Readout.app/Contents/MacOS/Readout --warm >/dev/null 2>&1 || true }
  [[ -n $running ]] && open ~/Applications/"$name.app"
  echo "Installed ~/Applications/$name.app $version ($number)"
done

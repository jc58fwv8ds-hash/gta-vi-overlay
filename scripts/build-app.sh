#!/bin/zsh
set -euo pipefail

cd "${0:A:h}/.."
swift build -c release

app_root=".build/FreeCapture.app"
mkdir -p "$app_root/Contents/MacOS"
cp .build/release/GTAOverlay "$app_root/Contents/MacOS/GTAOverlay"
if [ -f Assets/AppIcon.icns ]; then
  mkdir -p "$app_root/Contents/Resources"
  cp Assets/AppIcon.icns "$app_root/Contents/Resources/AppIcon.icns"
fi
cat > "$app_root/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>GTAOverlay</string>
  <key>CFBundleIdentifier</key><string>local.gtaoverlay.phasea</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>FreeCapture</string>
  <key>CFBundleDisplayName</key><string>FreeCapture</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.0</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCameraUsageDescription</key><string>Read video from a connected capture board for subtitle translation.</string>
  <key>NSMicrophoneUsageDescription</key><string>Play and record game audio from the connected capture board.</string>
</dict></plist>
PLIST

# Sign the assembled bundle. Without any signature, LaunchServices can
# kill the app at launch (SIGKILL, Code Signature Invalid) once the bundle
# gains resources such as the icon, even though the bare binary runs fine
# from a terminal.
#
# Prefer the stable local signing identity (the same one Local Factory
# uses): TCC keys camera/microphone grants to the certificate-based
# designated requirement, so permissions survive rebuilds. Ad-hoc signing
# has no certificate, so TCC falls back to the per-build CDHash and every
# rebuild resets the grants to notDetermined — that is why this is only a
# fallback for machines without the identity.
SIGN_IDENTITY="Local Factory Local Signing"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$SIGN_IDENTITY"; then
  codesign --force --sign "$SIGN_IDENTITY" "$app_root"
else
  echo "warning: '$SIGN_IDENTITY' identity not found; falling back to ad-hoc signing (TCC grants will reset on rebuild)" >&2
  codesign --force --sign - "$app_root"
fi

echo "Built $app_root"

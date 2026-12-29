#!/bin/bash
# Compila la app en build.noindex/. No necesita Xcode, solo las herramientas de línea de comandos.
# La carpeta termina en .noindex para que Spotlight no muestre esta copia junto a la instalada.
set -euo pipefail
cd "$(dirname "$0")"

APP="build.noindex/Monitor de Procesos.app"
BIN="MonitorProcesos"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Recursos/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/$BIN"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.monitor-procesos</string>
  <key>CFBundleName</key><string>Monitor de Procesos</string>
  <key>CFBundleDisplayName</key><string>Monitor de Procesos</string>
  <key>CFBundleExecutable</key><string>$BIN</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Firma local (sin cuenta de desarrollador). macOS la pide para correr en Apple Silicon.
codesign --force --sign - "$APP" >/dev/null 2>&1

echo "Compilado: $APP"

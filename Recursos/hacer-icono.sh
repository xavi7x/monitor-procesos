#!/bin/bash
# Vuelve a generar Recursos/AppIcon.icns a partir del dibujo en dibujar-icono.swift.
# Solo hace falta si cambias el dibujo; compilar.sh usa el .icns ya guardado.
set -euo pipefail
cd "$(dirname "$0")"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

swiftc -O dibujar-icono.swift -o "$TMP/dibujar"
"$TMP/dibujar" "$TMP/icono.png"

SET="$TMP/AppIcon.iconset"
mkdir "$SET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$TMP/icono.png" --out "$SET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$TMP/icono.png" --out "$SET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o AppIcon.icns

echo "Listo: Recursos/AppIcon.icns. Corre ./instalar.sh para verlo en la app."

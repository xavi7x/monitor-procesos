#!/bin/bash
# Compila, copia la app a ~/Applications y la abre. No pide administrador.
set -euo pipefail
cd "$(dirname "$0")"

./compilar.sh

DEST="$HOME/Applications/Monitor de Procesos.app"
mkdir -p "$HOME/Applications"

# Cierra la copia que esté corriendo (solo el monitor) antes de reemplazarla.
pkill -x MonitorProcesos 2>/dev/null || true
sleep 0.5

rm -rf "$DEST"
cp -R "build.noindex/Monitor de Procesos.app" "$DEST"
open "$DEST"

echo "Instalado y abierto: $DEST"
echo "Búscalo en la barra de menú, arriba a la derecha."

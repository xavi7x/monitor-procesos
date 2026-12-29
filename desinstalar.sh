#!/bin/bash
# Quita el monitor por completo: inicio automático, app y preferencias. No pide administrador.
set -uo pipefail

DEST="$HOME/Applications/Monitor de Procesos.app"
BIN="$DEST/Contents/MacOS/MonitorProcesos"
AGENT="$HOME/Library/LaunchAgents/local.monitor-procesos.plist"

# 1. Apaga el inicio automático.
[ -x "$BIN" ] && "$BIN" --login-off || true
if [ -f "$AGENT" ]; then
  launchctl bootout "gui/$(id -u)" "$AGENT" 2>/dev/null || true
  rm -f "$AGENT"
fi

# 2. Cierra la app y la borra.
pkill -x MonitorProcesos 2>/dev/null || true
sleep 0.5
rm -rf "$DEST"

# 3. Borra sus preferencias, si las hay.
defaults delete local.monitor-procesos 2>/dev/null || true

echo "Monitor de Procesos desinstalado."
echo "La carpeta del código (esta) queda intacta; bórrala a mano si tampoco la quieres."

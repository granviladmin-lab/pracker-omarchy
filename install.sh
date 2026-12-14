#!/usr/bin/env bash
# Copies the plugin into Omarchy and enables it.
set -euo pipefail
src=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
id=granviladmin.pracker
dest="$HOME/.config/omarchy/plugins/$id"
omarchy plugin validate "$src"
mkdir -p "$dest"
for f in manifest.json BarWidget.qml Pracker.qml BoardView.qml pracker-engine pracker-window README.md; do
  install -m "$([[ -x $src/$f ]] && echo 755 || echo 644)" "$src/$f" "$dest/$f"
done
omarchy-shell shell rescanPlugins >/dev/null
for _ in {1..40}; do
  omarchy plugin list --json | jq -e --arg id "$id" 'any(.[]; .id == $id)' >/dev/null && break
  sleep 0.1
done
if omarchy plugin list --json | jq -e --arg id "$id" 'any(.[]; .id == $id and (.enabled // (.state == "enabled")))' >/dev/null; then
  echo "Updated. Run 'omarchy restart shell' if the old version is still showing."
else
  omarchy plugin enable "$id"
fi

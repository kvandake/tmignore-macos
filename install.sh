#!/bin/zsh
# First-time setup. Never replace an active installation.
set -eu
umask 077
cd "${0:A:h}"
app="$HOME/Applications/TMIgnore.app"
bin="$HOME/.local/bin/tmignore"
plist="$HOME/Library/LaunchAgents/dev.puskai.tmignore.plist"
for file in "$app" "$bin" "$plist"; do
  if [[ -e "$file" || -L "$file" ]]; then
    echo "Уже существует $file" >&2
    exit 1
  fi
done
codesign --verify --strict .build/TMIgnore.app
mkdir -p "$HOME/Applications" "$HOME/.local/bin" "$HOME/Library/Logs"
if [[ ! -e "$HOME/.tmignore" && ! -L "$HOME/.tmignore" ]]; then
  install -m 600 .tmignore "$HOME/.tmignore"
fi
ditto .build/TMIgnore.app "$app"
ln -s "$app/Contents/MacOS/TMIgnore" "$bin"
open "$app"
"$bin" --preview
echo "Ежедневную проверку можно включить в окне TMIgnore."

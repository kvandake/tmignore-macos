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
mkdir -p "$HOME/Applications" "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
if [[ ! -e "$HOME/.tmignore" && ! -L "$HOME/.tmignore" ]]; then
  install -m 600 .tmignore "$HOME/.tmignore"
fi
ditto .build/TMIgnore.app "$app"
ln -s "$app/Contents/MacOS/TMIgnore" "$bin"
install -m 600 dev.puskai.tmignore.plist.in "$plist"
/usr/libexec/PlistBuddy -c "Set :ProgramArguments:0 $app/Contents/MacOS/TMIgnore" "$plist"
/usr/libexec/PlistBuddy -c "Set :StandardErrorPath $HOME/Library/Logs/tmignore-error.log" "$plist"
plutil -lint "$plist"
open "$app"
"$bin" --preview
echo "Проверьте список перед подключением launchd по инструкции в README."

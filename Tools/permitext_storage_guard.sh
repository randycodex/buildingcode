#!/bin/zsh
set -eu
readonly root="${0:A:h:h}"
[[ "$root" == "$HOME/Documents/X_CODING/Building Code" && -d "$root/NYC CC APP/NYC CC APP.xcodeproj" && -e "$root/.git" ]] || {
  print -u2 "Storage guard repository validation failed."
  exit 3
}
exec /usr/bin/python3 -I "$root/Tools/storage_guard.py" "${@}"

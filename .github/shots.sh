set -x
clang -framework ApplicationServices .github/click.c -o /tmp/click
mkdir -p /tmp/media
shoot() { # name mode
  defaults write local.parachute.camera Preview.Mac.mode -int $2
  defaults write local.parachute.camera Preview.iPhone.mode -int 0
  ./Parachute.app/Contents/MacOS/Parachute & pid=$!
  sleep 5
  read x y w h < <(/tmp/click)
  sleep 1.5
  screencapture -x -R $((x+w+6-600)),$((y+h+6-440)),600,440 /tmp/media/$1.png
  kill $pid; sleep 2
}
shoot card 1
shoot icon 2
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
shoot card-dark 1
for f in /tmp/media/*.png; do echo "BEGIN $(basename $f)"; base64 -i $f; echo "END"; done

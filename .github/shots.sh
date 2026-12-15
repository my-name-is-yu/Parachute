set -x
clang -framework ApplicationServices .github/click.c -o /tmp/click
git fetch -q origin claude/project-thread-dcj4uy
git worktree add -q /tmp/base FETCH_HEAD && make -C /tmp/base >/dev/null
mkdir -p /tmp/media
shoot() { # name mode app [hover]
  defaults write local.parachute.camera PreviewMode.Mac -int $2
  defaults write local.parachute.camera PreviewMode.iPhone -int 0
  $3/Contents/MacOS/Parachute & pid=$!
  sleep 5
  read x y w h < <(/tmp/click $4)
  sleep 1.5
  screencapture -x -R $((x+w+6-600)),$((y+h+6-440)),600,440 /tmp/media/$1.png
  kill $pid; sleep 2
}
shoot before-card 1 /tmp/base/Parachute.app
shoot after-card 1 ./Parachute.app
shoot after-icon 2 ./Parachute.app
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'
shoot after-card-dark 1 ./Parachute.app
for f in /tmp/media/*.png; do echo "BEGIN $(basename $f)"; base64 -i $f; echo "END"; done

# Parachute

A macOS menu bar app that shows the built-in Mac camera and an iPhone Continuity Camera on separate virtual displays. A small floating preview can be shown on your main screen when you need it.

## Launch

Run on a Mac with the Xcode Command Line Tools installed.

```sh
make && open Parachute.app
```

On launch, the app creates two 1280×720 extended displays, "Parachute Mac" and "Parachute iPhone". Cameras start off and previews start hidden. macOS asks for permission the first time a camera is used.

## Connecting and stopping

- Choose a camera from 🪂 → **Mac** or **iPhone**. If the iPhone is not detected, make Continuity Camera available and then reopen the menu.
- **Start Both Cameras** connects both cameras at once without changing preview visibility. If there are several candidates, choose each camera individually.
- When video is received, the menu bar shows 🟢 and the number of active cameras. If a camera disconnects, only its video is cleared.
- **Stop Camera** in each submenu, or **Stop Both Cameras**, clears the video. **Quit Parachute** stops the cameras and removes the virtual displays.

## Previews

**Show Both Previews** and **Hide Both Previews** toggle both previews at once. Each preview can also be changed from the Mac and iPhone submenus.

Drag the center of a preview to move it, and drag its corners to resize it. "−" collapses it to an icon; click the icon to restore its size. "×" hides the preview. Preview positions and sizes are kept only while the app is running.

**Hiding a preview does not stop video on the virtual display.** During screen sharing, others may still see it. Stop the camera if you want the video to stop.

## Display layout and cursor

On launch, the virtual displays are placed so they do not share an edge with any other display. They still appear in macOS Displays settings.
After the cursor stops moving for half a second, checks slow from every 25 ms to every 200 ms. When the cursor enters a camera display, it is moved back to its last working position. If that position is unavailable, it is moved to the center of the built-in display. In an emergency, **Control + Option + Command + R** also moves it back to the center.

## Development

Built with C++17, Objective-C++, and standard macOS frameworks. Virtual display creation depends on a private CoreGraphics API, so it may stop working after an OS update.

Quit the app, then run the following to check virtual display creation, camera candidate enumeration, composite frame rendering, and preview move, resize, collapse, and show/hide-all behavior. No real camera is started.

```sh
make && ./Parachute.app/Contents/MacOS/Parachute --self-test
```

### Keep permissions across local rebuilds

In Keychain Access, choose **Certificate Assistant → Create a Certificate**, name it
**Parachute Local Development**, and choose **Self Signed Root** and **Code Signing**.
Keep the identity in your login keychain and trust it for Code Signing on this Mac.
Quit Parachute, then install and launch the local build:

```sh
make install-local
open "$HOME/Applications/Parachute.app"
```

Grant Accessibility and Screen Recording to that copy in System Settings. Reuse the
same certificate and path on every rebuild; do not grant permissions to the ad hoc
build in the repository instead. This identity is for local builds only.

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

**Show Both Previews**, **Collapse Both Previews**, and **Hide Both Previews** change both previews at once. Each preview can also be changed from the Mac and iPhone submenus.

Drag, throw, or swipe a preview to move it. When you let go, it glides into the corner it was heading for; a short swipe is enough to send it to the next corner, stacking next to the other preview if that corner is taken. Hold Command while letting go to leave it exactly where it is. On a trackpad, two fingers move a preview without clicking, and pinching resizes it, settling on the small or large size.

Drag its edges or corners to resize it at 16:9, or double-click it to switch between small and large. "−" collapses it to an icon, and so does pushing it past the left or right edge of the screen. Collapsed previews always gather in one pile, wherever they were collapsed: the newest icon in front and the other peeking out behind it. Dragging the pile moves both, and when the front one opens, the one behind takes its place. An icon has a red ring while its camera is live; hover it to see the camera name and a close mark. Click an icon, or pull it toward the middle of the screen, to open it again. "×" hides the preview. Each preview's position, size, and whether it is shown, collapsed, or hidden are remembered across launches.

**Hiding a preview does not stop video on the virtual display.** During screen sharing, others may still see it. Stop the camera if you want the video to stop.

## Display layout and cursor

On launch, the virtual displays are placed so they do not share an edge with any other display. They still appear in macOS Displays settings.
After the cursor stops moving for half a second, checks slow from every 25 ms to every 200 ms. When the cursor enters a camera display, it is moved back to its last working position. If that position is unavailable, it is moved to the center of the built-in display. In an emergency, **Control + Option + Command + R** also moves it back to the center.

## Development

Built with C++17, Objective-C++, and standard macOS frameworks. Virtual display creation depends on a private CoreGraphics API, so it may stop working after an OS update.

Quit the app, then run the following to check virtual display creation, camera candidate enumeration, composite frame rendering, and preview move, throw, resize, pinch, collapse, and show/collapse/hide-all behavior. No real camera is started.

```sh
make && ./Parachute.app/Contents/MacOS/Parachute --self-test
```

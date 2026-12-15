# Parachute

Parachute is a macOS menu bar app that puts your Mac camera and your iPhone (through Continuity Camera) on two separate virtual displays. Either camera can then be shared like any other screen, and a small floating preview shows what is on each display.

## Requirements

- macOS 14 or later
- Xcode Command Line Tools (`xcode-select --install`)
- An iPhone set up for Continuity Camera, if you want to use it

## Build and run

```sh
make run
```

This builds `Parachute.app` in the repository folder, signs it for local use, and opens it. The app has no Dock icon; it lives in the menu bar.

## Usage

On launch, Parachute adds two 1280 × 720 displays named "Parachute Mac" and "Parachute iPhone". Both cameras start off and both previews start hidden. macOS asks for camera access the first time a camera starts.

### Cameras

Open the menu bar item and choose **Mac** or **iPhone** to pick a camera. **Start Both Cameras** starts each camera when there is exactly one candidate for it. **Stop Camera** in a submenu, or **Stop Both Cameras**, clears the video on that display. If the iPhone is not listed, make sure Continuity Camera is available and open the menu again.

### Previews

**Show Both Previews**, **Collapse Both Previews**, and **Hide Both Previews** change both previews at once; each submenu also has its own controls.

Drag or throw a preview to move it. When you let go, it glides into the corner it was heading for, next to the other preview if that corner is taken. Drag an edge or corner to resize it, or double-click it to switch between small and large.

Hover over a preview to show its controls: "−" collapses it to an icon and "×" hides it. Collapsed previews always gather in one pile; point at the pile to spread it so the icon behind can be clicked, and click an icon to open it again. An icon has a red ring while its camera is live. Positions, sizes, and whether each preview is shown, collapsed, or hidden are kept across launches.

- Hold Command while letting go to leave a preview exactly where it is.
- On a trackpad, rest the pointer on a preview, then swipe with two fingers to move it. Pinch to resize it; pinch past the small size to collapse it, and spread an icon to open it.
- Push a preview past the left or right edge to collapse it, and push an icon past the edge to hide it. Pull an icon toward the middle to open it.

Hiding a preview does not stop the camera. The virtual display keeps showing video, so anyone you are sharing it with can still see it. Stop the camera to stop the video.

### Cursor

The virtual displays are placed so that they do not touch any real display. If the cursor still ends up on one, Parachute moves it back to where it was. Press **Control-Option-Command-R** at any time to move the cursor to the center of the built-in display.

### Quit

**Quit Parachute** stops both cameras and removes the virtual displays.

## Privacy

Parachute has no network code. Camera frames are drawn only on its two virtual displays and its previews; whether anyone else sees them depends on what you choose to share in your meeting app.

## Development

The app is written in Objective-C++ (C++17) against AppKit, AVFoundation and CoreGraphics, and is built with a plain Makefile.

Run the self-test after quitting the app:

```sh
make test
```

It creates the virtual displays, lists camera candidates, renders a synthetic frame, and exercises the preview controls. It does not start a real camera. The same check runs on every push in GitHub Actions.

### Known limitations

- Virtual displays are created with `CGVirtualDisplay`, a private CoreGraphics API. A macOS update may break it.
- The displays still appear in System Settings > Displays.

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

The menu has one row per camera, such as "Mac — Off" or "iPhone — Live". Click a row to start that camera and click it again to stop it. A submenu to choose a device appears only when there are two or more candidates, and the camera used last is remembered. Cameras are detected from launch, so an available iPhone is already listed when you open the menu. **Start Both Cameras** starts both and becomes **Stop Both Cameras** while one is running. **Quit Parachute** (⌘Q) stops the cameras and removes the displays.

### Previews

**Show Preview** shows or hides both previews at once, and **Collapse Previews** collapses both to small icons. Drag a preview to move it and drag a corner to resize it. Hover over a preview to show its controls: collapse it to a small icon, or hide it. Click the icon to restore the preview. Positions are kept until the app quits.

Hiding a preview does not stop the camera. The virtual display keeps showing video, so anyone you are sharing it with can still see it. Stop the camera to stop the video.

### Cursor

The virtual displays are placed so that they do not touch any real display. If the cursor still ends up on one, Parachute moves it back to where it was. Press **Control-Option-Command-R** at any time to move the cursor to the center of the built-in display.

### Launch at Login

**Launch at Login** opens Parachute when you log in. It registers the app at its current location, so turn it on after placing Parachute.app where it will stay, such as Applications. If macOS needs your approval, Login Items settings opens. You can also turn it off there.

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

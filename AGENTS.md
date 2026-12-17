# Working on Parachute

Rules for anyone changing this repository, people and coding agents alike. Each rule carries its reason so you can tell when it does not apply. If a rule gets in the way of a better result, change the rule in the same PR and say why.

## Build and check

- `make && ./Parachute.app/Contents/MacOS/Parachute --self-test`. macOS 14 or later only; nothing builds on Linux.
- The GitHub Actions `macos-15` runner can build, run the self-test and take window screenshots. Use it when you have no Mac.
- `CGVirtualDisplay` is private API. Treat any change near it as something that can break on the next macOS update, and say so in the PR.

## Language

- Code, UI strings, README, commits and PR text are in English.
- No emoji anywhere: UI, README, commits, PRs, code comments. Emoji is the fastest way to make a small Mac app look generated.

## Interaction

The user should get what they meant even when they touch things carelessly.

- Hover only reveals: buttons, names, tooltips, a toast that stays while the pointer is on it, a stack that spreads slightly. Hover never changes state.
- Click does the one main action of the thing clicked. Video and status indicators do nothing when clicked.
- Drag and two-finger gestures move things. Direction and speed pick the corner; holding Command while releasing keeps the exact spot.
- Swiping outward puts something away one step (card, then icon, then hidden). Pulling inward brings it back one step.
- Size is one scale: icon, small (320), large (560). Pinch and double-click move along it.
- Stopping a camera always goes through something with a label: the menu, the right-click menu, the Stop Camera button that appears on hover over a live preview, or Control-Option-Command-P. The shortcut only stops; it never starts. The Live badge and the red ring are indicators, not buttons, because a stop must never happen by accident.
- Every action has three routes: direct manipulation, right-click (which VoiceOver also reaches), and the menu bar.
- Collapsed icons stack in one place instead of spreading out.

## Words

- Camera states use these words only: Off, Starting…, Live, Reconnecting…, Not Found, Couldn't Start.
- Menu items and buttons are Title Case (the macOS convention). Messages are sentence case.
- No "Please", no exclamation marks. Use "Couldn't", not "Failed to".
- An ellipsis only on items that open another window and on states in progress.
- The only separator in labels is "Name — State". Avoid em dashes in prose; use a period or a comma.
- The shared screen (the virtual display) shows the camera name and state, nothing else: no error reasons, no buttons, no instructions. Text there is 28 pt or larger on 1280x720. Other people in the meeting see it.

## Look

- Icons are drawn in code with NSBezierPath, in `Glyphs.h` only, as template images: 18x18 pt grid, 1.3 pt outlines, 1 pt details, round caps and joins, filled when on. No SF Symbols and no drawn sparkles. One place means one style.
- Colors are system semantic colors. Red (`systemRed`) means live and appears nowhere else; orange means starting or a problem; gray means off. The one exception is controls on top of video: a 45% black disc with a white glyph, defined once in `Glyphs.h`, because system colors are unreadable over arbitrary video.
- Corner radius has a reason per element. Nested shapes are concentric (inner radius = outer radius minus inset). Do not use one large radius everywhere.
- Shadows and materials are the system's own (window shadow, NSVisualEffectView menu and HUD materials). No glows, colored shadows or custom glass.
- Smallest text 11 pt. Clickable targets at least 18 pt.
- Transient notices use one component: HUD material, follows the appearance, corner radius half its height, 12–13 pt text, stays while hovered, excluded from screen sharing.

## Motion

Motion only shows a change of state. Frequent actions get none.

- Appear 0.15 s. Disappear and move 0.2 s. Springs: response 0.3, damping 0.92. No overshoot, no looping animations.
- Animations never block input. A new gesture interrupts the old one from where it is.
- With Reduce Motion on, position and size change instantly and only opacity animates.
- Never carry information by motion alone.

## States

When you add UI, build and screenshot every state it can be in: off, starting, live, failed, permission denied, disconnected, a long camera name. Light and dark.

## Mac conventions

- Clicking the menu bar icon opens a menu. Quit is Command-Q.
- Opening the app from Finder while it is running shows something, so the app works even when the menu bar icon is hidden behind the notch.
- More than four settings go into a Settings window opened with Command-Comma.
- Check with Increase Contrast, Reduce Transparency and a non-blue accent color.
- Custom clickable views set an accessibility role and a short label ("Stop Mac Camera"). The state goes in the value, not the label.

## Code

- Search main and the open PRs before adding a concept. Camera state lives in one type in `Camera`. Fitting things on screen goes through `layout::fit`.
- Comments say why, never what. main runs at about one comment per hundred lines; keep it there.
- Constants are camelCase without prefixes. UserDefaults keys are `<Area>.<Camera>.<name>`.
- No branches or warning suppressions for macOS older than 14.
- No debug `NSLog` left in. Self-test failure messages are fine.
- Self-test helpers over about 100 lines go into their own file instead of the main classes.

## Tests

- Write the expected value independently; never compute it with the function under test.
- Drive the check through the UI path (menu item, button), not by setting internal variables.
- When you can, revert the change once and confirm the new check fails. Say so in the PR.

## Commits

- One logical change per commit. Imperative subject. The body says why in one to three sentences.
- Screenshots, recordings and temporary CI workflows go on a separate media branch, never on the PR branch. No "wip" or "Temporary" commits on a PR branch.
- The repository squash-merges with all commit messages concatenated. Rewrite the squash message to the why plus the attribution lines.

## Pull requests

- One improvement per PR, so each can be taken or left on its own.
- Open with one to three sentences: what is wrong now and what is different after. No heading above them.
- Then only the sections you need: Before and after (one to three images or a short video whenever the UI changes, linked from the media branch), Testing (what you checked, what you could not, and steps to check on a Mac), Notes (conflicts with other PRs, options you rejected, open questions).
- Leave out file lists, where things are implemented, restatements of these rules, CI boilerplate and lists of new self-test checks. The diff and the images already show them.
- Length follows the diff: around 1,000 characters for under 100 changed lines. Put long detail in `<details>`.
- No bold at the start of list items, at most one bold warning per body. No mood words: seamless, polished, deliberate, calm, robust.
- Keep the attribution lines the tooling adds.

## README

- Small additions per PR; rewrite it in one pass once a batch of PRs has landed.
- State limitations plainly (the private API, what is untested). No badges, no boilerplate sections, no file tables that go stale.

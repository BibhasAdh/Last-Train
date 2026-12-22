# LAST TRAIN

A brutalist midnight monorail track-switching arcade game for iOS 17+, with short narrative postcards.
It's pure Swift, SwiftUI and SceneKit. There are no dependencies, and every model, texture, icon and sound is generated in code.

## Files

| File | Role |
| --- | --- |
| `LastTrainApp.swift` | App entry point. Forces dark mode and locks the app to portrait. |
| `GameModels.swift` | Route types, spline track graph, trains, the 15-card `PostcardLibrary`, `SaveStore` persistence |
| `IconShapes.swift` | Route emblems, animated `YSwitchGlyph`, HUD buttons, button style |
| `AppIconGeneratorView.swift` | Canvas-drawn app icon in Standard, Dark and Tinted variants, plus a 1024×1024 PNG exporter |
| `HapticAudioManager.swift` | `AVAudioSourceNode` synth for the drone, wind, chimes, clacks and crunch, plus `CHHapticEngine` patterns |
| `TrackSceneBuilder.swift` | Procedural SceneKit diorama, orthographic auto-framing camera, particles, and the SwiftUI `SCNView` bridge |
| `GameEngine.swift` | `@Observable` main-actor simulation driven by `CADisplayLink`: movement, switching, combo, spawning, postcards |
| `PostcardViews.swift` | Canvas postcard illustrations, the in-game toast, the Dispatch Log gallery and the detail sheet |
| `ContentView.swift` | Title screen (live attract mode), HUD, pause screen, shift summary, screen flashes |

## Setup (Xcode 15 or later)

1. In Xcode, choose **File ▸ New ▸ Project ▸ iOS ▸ App**. Name it `LastTrain`, set Interface to **SwiftUI** and Language to **Swift**, and leave Storage as **None**.
2. Set the deployment target to **iOS 17.0**: open the target, then **General ▸ Minimum Deployments**.
3. Delete the template files `ContentView.swift` and `LastTrainApp.swift` (Move to Trash).
4. Drag every `.swift` file from the `LastTrain/` folder into the project navigator. Tick **Copy items if needed** and make sure the app target is checked.
5. Optional: under **General ▸ Deployment Info**, set iPhone orientation to **Portrait** only. The app delegate already locks portrait at runtime.
6. Choose an iPhone simulator, such as iPhone 15 Pro, and press **⌘R**.

Haptics only work on a real device. On the simulator, every haptic call is silently skipped.

### Alternative: generate the project with XcodeGen

```sh
brew install xcodegen
xcodegen generate      # creates LastTrain.xcodeproj from project.yml
open LastTrain.xcodeproj
```

Change `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml` to your own before you sign for a device.

## Continuous integration

`.github/workflows/ios.yml` runs on every push to `main`, on every pull request, and when started by hand from the Actions tab. On a `macos-15` runner it:

1. generates `LastTrain.xcodeproj` from `project.yml` with XcodeGen
2. builds the app for iPhone in the Release configuration, without signing
3. packages it as **`LastTrain-unsigned.ipa`** and uploads it as the run's only artifact. If the build fails, it uploads the `xcodebuild` log instead.

The IPA is unsigned, so iOS won't install it as-is. A sideloading tool such as AltStore or Sideloadly re-signs it with your Apple ID when it installs.

The workflow needs no signing certificates or secrets.

## Exporting the app icon

1. Run a **Debug** build. On the title screen, tap the `app.badge` button, which only appears in DEBUG builds.
2. Tap **EXPORT 1024×1024 PNGS**. Three PNGs are written to the app's Documents folder, and a **Share PNG** link appears under each preview. Use it for AirDrop or Save to Files.
   - On the simulator, you can also get the files from the Documents folder. Run `xcrun simctl get_app_container booted <bundle-id> data` and look inside `Documents/`.
3. In Xcode, open `Assets.xcassets ▸ AppIcon`.
   - **Xcode 16 or later:** set the icon to *Single Size* with Appearances *Any, Dark, Tinted*. Drop in `LastTrain-AppIcon-standard-1024.png`, `-dark-1024.png` and `-tinted-1024.png`.
   - **Xcode 15:** drop `LastTrain-AppIcon-standard-1024.png` into the single 1024 slot.

## How to play

- Trains come out of the tunnel at the top. Each nose is lit in its destination color, with an emblem above it:
  - **A**: amber diamond
  - **B**: cyan double chevron
  - **C**: red ring
- Tap anywhere near a junction (J1 or J2) to throw its switch. You can also use the J1 and J2 chips at the bottom of the screen.
- Every correct arrival scores `+100 × multiplier`. Every 5 in a row raises the multiplier: 1× → 2× → 4× → 8×. At 8× the game enters **OVERDRIVE**.
- Throw a switch less than 0.5 s before a train reaches it for a **LAST-SECOND** bonus of +50.
- From Shift 2 on, Express trains appear. They move at double speed and are worth +250. From Shift 3 on, Ghost cars appear. They show no color until halfway down the trunk.
- A single misrouted train ends the shift.
- Postcards unlock when you:
  - correctly route an Express
  - correctly route a train after a LAST-SECOND switch
  - reach 10, 25 or 50 trains saved in one shift
  - hit OVERDRIVE for the first time in a shift

  You can browse them in the **Dispatch Log** on the title screen.

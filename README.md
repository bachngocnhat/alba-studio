# Alba Studio

A native app for tethered shooting on the Mac and the iPad, with an iPhone version for editing finished photos. Photos appear as you shoot, get an automatic correction and your preset, and can be shown full screen on a second display.

## Features

- **Tethering:** Sony cameras over USB, plus watching any folder for new photos.
- **RAW editing:** automatic light and color, tone and color sliders, grain, blur, noise reduction, horizon leveling and cropping.
- **Subject and background:** the subject is separated automatically, with its own brightness slider and one for the background. When a photo has several, click each person, animal or thing to choose which ones are lit.
- **Brush:** paint over any part of a photo and change only its light, color and sharpness, with up to 8 areas. The brush can follow the color under it so paint stays on the object.
- **Presets:** 50 looks (concept portrait, Japanese countryside, compact-camera film, fair pink skin, Fujifilm style, Ricoh GR style, film stocks, vintage), plus 6 basic ones. Imports Camera Raw `.xmp` and `.dng` presets and `.cube` LUTs, builds a preset from sample photos you like, and pins your favorites to the top. Five presets are suggested for each photo from its colors, light and skin tone.
- **Frames:** plain border, Polaroid, film frames with worn edges and stains (including a thin rough white scan border), a white "Shot on" frame with the camera name and shooting data, and your own transparent PNG frames.
- **Collage:** put 2 to 4 photos in one picture, as a magazine page or a film strip, with your own title, in Instagram sizes up to 3240 pixels wide.
- **Batch work:** copy edits across photos, match brightness and skin tone across a set, and export many at once as JPEG or 16-bit TIFF, with optional `.xmp` files for Camera Raw.
- **Studio tools:** external display output, histogram, clipping warnings, free panning in every direction, zoom up to 1600%, before/after comparison and a second copy of the originals.
- **Languages:** English and Vietnamese. Change it from the appearance menu in the toolbar.

## Requirements

- macOS 14 or later, or iPadOS or iOS 17 or later
- Xcode, to build from source

## Build and run

```bash
./scripts/build-app.sh
```

```bash
open "build/Alba Studio.app"
```

Run the tests with `swift test`.

## iPad version

The iPad version has the same tools and the same layout as the Mac version, in landscape only.

1. Open `iPad/AlbaStudio.xcodeproj` in Xcode.
2. Choose your own team under Signing & Capabilities of the `AlbaStudioPad` target, and change the bundle identifier if Xcode asks for it.
3. Connect the iPad, choose it as the destination and press Run.

| Gesture | Action |
|---|---|
| Pinch, or double tap | Zoom |
| Drag with one finger while zoomed in, or with two fingers | Move the photo |
| Swipe left or right | Next / previous photo in the list |
| Hold the eye button | Show the original |
| Double tap the name of a slider | Set it back |
| Select, then tap photos | Choose several photos |

The brush works with a finger or Apple Pencil. The shortcuts below also work with a keyboard.

- Photos come from the photo library, the Files app, a memory card or a camera. They are copied into the session, so the originals stay where they are.
- Sessions and exports are in the Files app under On My iPad → Alba Studio. Exports can also go to the photo library or be shared. The app opens the last session again.
- When you leave the app, an export waits and goes on when you come back.
- Tethering, an external display and Apple Pencil have not been tried on a real iPad yet.

The interface tests need a folder of photos with the names used in `iPad/UITests/PadTests.swift`:

```bash
TEST_RUNNER_ALBA_SAMPLES=<folder> xcodebuild test -project iPad/AlbaStudio.xcodeproj -scheme "Alba Studio iPad" -configuration Debug -destination "platform=iOS Simulator,name=iPad Pro 11-inch (M5)"
```

## iPhone version

The iPhone version is made for photos the phone took and for JPG files, held upright. It is the same Xcode project: connect the iPhone, choose it as the destination and press Run.

- **All photos** is the first screen. Add photos from the photo library or the Files app and tap one to edit it. There are no sessions.
- **One photo** has its tools at the bottom: presets as pictures of the photo itself, light, effects, crop and frame. Tap the open tool again to fold it away, and swipe the photo for the next one.
- **Select** several photos to edit them together, paste edits, make a collage, save or remove them.
- **Save** puts a finished copy in the photo library or shares it. The original in the library stays as it is.
- A JPG or HEIC opens unchanged, with automatic light and color off, and presets start at 75%, because the phone has already processed it. RAW files start as on the Mac.
- Colors are shown and saved in Display P3. The extra brightness of HDR photos is not kept in the saved copy.
- Tethering, watching a folder, backups, an external display and `.xmp` export are not in this version.
- It has only been tried in the simulator so far.

The interface tests need a folder with the names used in `iPad/UITests/PhoneTests.swift`, and an iPhone simulator as the destination.

## Connecting a Sony ZV-E10

1. On the camera, open Menu → Network/USB → USB Connection Mode → PC Remote.
2. If the camera offers a save destination for PC Remote, choose both the camera and the computer.
3. Connect a USB cable that carries data and open the app. Shoot with the camera, or press ⌘T.

USB tethering has been tried with a real camera. The first RAW from a Sony model can take macOS about five seconds to open after each launch, so the app prepares for it when the camera connects.

## Shortcuts

| Keys | Action |
|---|---|
| 1 to 7 | Camera, Light, Preset, Effects, Crop, Frame, Info |
| W | Eyedropper, press again to stop |
| ⇧W | Auto white balance, press again to undo |
| S | Spot removal, press again to stop |
| B | Brush, press again to stop. Hold ⌥ to erase |
| [ / ] | Smaller / larger circle while painting or removing spots |
| Esc | Leave the brush, eyedropper, spot removal or subject choice |
| ⌘A | Select all photos |
| ⌘T | Shoot |
| ⌘O | Add photos |
| ⌘E | Export |
| ⌘1 / ⌘0 | Zoom to 100% / fit |
| ⌘= / ⌘- | Zoom in / out |
| ⌘ + scroll, or pinch | Zoom at the pointer |
| Scroll, or ⇧ + scroll | Move the photo up and down, or sideways |
| Hold Space and drag | Move the photo with any tool |
| ⌘B | Show the original |
| Hold `\` | Show the original until released |
| ⌘\ / ⇧⌘\ | Compare in a split view / side by side |
| ⌘J | Clipping warning |
| ⇧⌘C / ⇧⌘V | Copy / paste edits |
| ⇧⌘G | Collage of the 2 to 4 selected photos |
| ⇧⌘M | Match the selected photos to the one you are viewing |
| ← ↑ ↓ → (or ⌘← / ⌘→) | Go to the photo that lies that way in the list or grid |
| ⇧ + arrow key, ⇧-click, ⌘-click, ⌘A | Select several photos |
| Delete | Remove the selected photos from the session, after asking |
| ↑ / ↓ in the Preset panel | Previous / next preset; after a click on a photo in the list, previous / next photo |

## Where files are stored

- Sessions: `~/Pictures/Alba Studio/<session name>`, with originals in `Originals` and exports in `Exports`. The app starts with an empty session; reopen earlier ones from the session menu. Adding a photo you edited before brings its latest edits back, as in Camera Raw.
- Presets and frames: `~/Library/Application Support/Alba Studio`.
- Photos added from a folder stay where they are. The app never changes your original photos.

## File name patterns

Use `{session}`, `{date}`, `{time}`, `{number}` and `{original}`. The Vietnamese names `{phien}`, `{ngay}`, `{gio}`, `{so}` and `{goc}` also work.

## Source layout

- `Sources/AlbaCore`: image processing, presets, frames, Sony protocol and export.
- `Sources/AlbaStudio`: interface, USB connection and external display, shared by all versions. `iPad` inside it has what the iPad needs, most of which the iPhone uses too, and `iPhone` has the screens of the iPhone.
- `iPad`: Xcode project, icon and interface tests of the iPad and iPhone versions.

## About the film looks

The looks are original recipes inspired by the general character of each film or camera. They are not official profiles and do not contain manufacturer data. Alba Studio is not affiliated with or endorsed by Fujifilm, Ricoh, Kodak, CineStill, Ilford, Polaroid, Lomography, Sony or Adobe. Product names belong to their owners.

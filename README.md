# Booth

A photo booth for the Mac, built to replace Photo Booth. It takes photos, four-shot strips and videos from any camera,
uses an iPhone through Continuity Camera, and keeps its shots in the Photos app.

Needs macOS 26 or later.

## Build and run

```bash
./scripts/build.sh
```

That builds `build/Booth.app`. To put it in `/Applications` and open it:

```bash
./scripts/build.sh --install
```

Run the tests:

```bash
xcodebuild -project Booth.xcodeproj -scheme Booth -destination 'platform=macOS' test
```

The Xcode project is generated from `project.yml` by `xcodegen generate`, and is not checked in.

## What it does

**Cameras.** The button at the top left names the live camera and opens the picker. Automatic uses whichever camera
macOS prefers, so an iPhone brought close takes over and hands back when it leaves. Picking a camera yourself pins it,
and tells macOS so other apps remember it. If a pinned camera goes away, Booth uses another one and says so, then
returns to yours when it is back. The picker also has the microphone, Mirror, Center Stage where the camera supports
it, and a button for the system's Video Effects panel (Portrait, Studio Light).

**Three modes.** Photo takes one picture. Strip takes four and lays them on one sheet: a column (1 × 4), a row
(4 × 1) or a grid (2 × 2), picked with the layout button that appears next to the timer. Video records with sound. Space or Return presses the shutter, and the keys 1, 2 and 3 pick Photo, Video and Strip.

**Timer and flash.** The timer counts down 3, 5 or 10 seconds. The screen flash turns the whole display white for
each photo, which lights your face in a dark room.

**Shape.** The button next to the timer shows the shape of the picture, 16:9 from an iPhone. Its menu cuts shots to
4:3, 1:1 or 4:5 instead, and a camera that is not 16:9 is offered 16:9 as well. The cut is taken from the middle of
the camera's picture, so the other shapes have fewer pixels: from an iPhone's 1920×1080, 4:3 is 1440×1080, 1:1 is
1080×1080 and 4:5 is 864×1080. The preview takes the same shape, and photos, strips and videos are saved in it. The
shape cannot be changed during a countdown, a strip or a recording.

**Zoom.** The steps on the bottom edge of the live picture zoom in to 1.5×, 2× or 3×. The = and - keys step in and
out, 0 goes back to the whole picture, and a pinch on the trackpad sets any zoom in between. This is Booth's own zoom:
macOS publishes no way for a Mac app to move an iPhone's lens, so Booth enlarges the middle of the picture. It adds no detail. At 2× a
shot holds a quarter of the camera's pixels, stretched back to the full size, so what is saved keeps the size it
would have had. There is no zooming out, because Booth has no picture beyond the edge of what the camera sends.
(For a wider view from an iPhone, the video menu in the Mac's menu bar has the system's own framing controls.) Zoom can change
during a countdown or a recording.

**An iPhone turned upright.** An iPhone standing upright sends a closer picture than one lying on its side, and it
can keep sending the closer one after it is turned back. Camera › Restart Camera (Shift-Command-R) lets go of the
camera and takes it again, as quitting and reopening Booth does, which brings the wide picture back.

**Effects.** The effects button swaps the filmstrip for a shelf of 24 effects, each a small live picture. The one
you pick is applied to the preview, to photos and to recorded video.

**Photos sync.** With Photos connected, Booth saves each shot into a Booth album in your Photos library, and the
filmstrip is that album. There is one copy of each shot. Favorite, edit or delete a shot in either app and the other
one follows. A deleted shot goes to Recently Deleted in Photos. Without Photos, shots are files in
`~/Pictures/Booth`, and deleting moves the file to the Trash. If Photos is connected later, the Photos button offers
to move those files into the album.

**Looking at shots.** Click a shot in the filmstrip to see it large. The toolbar then has Favorite, Share, Show in
Photos and Delete. The arrow keys step through shots, and Escape or the shutter goes back to the camera. F marks the
open shot as a favorite, or takes the mark off (the period key does the same, as in Photos). While a shot
is open the filmstrip keeps it in the middle, so with more shots than fit, its neighbors on both sides stay in view.
Shots can be dragged out of the filmstrip into other apps.

**All shots.** The grid button at the top right, or the G key, swaps the camera for a grid of every shot. There
are no albums or groups, only the shots in date order: oldest at the top, newest at the bottom, as in Photos. The
grid opens at the bottom, and the dates on screen show as the window's title. Each shot keeps its own shape, so a strip shows whole. Click a shot to see it large; Escape goes back to the
grid, and Escape again (or the shutter, or G) goes back to the camera. The arrow keys move a ring from shot to shot
and Space opens the ringed one. The slider at the bottom right sets how large the shots are drawn, and so do a pinch
on the trackpad and Command-plus and Command-minus. With a shot ringed, the toolbar buttons, F, Command-C and Delete
act on it.

**Right-click.** Right-click the large picture, or any shot in the filmstrip or the grid, for Copy, Favorite, Share,
Show in Photos and Delete. Copy (also Command-C) puts a photo on the clipboard as its file and as a picture, so it pastes
into apps that take files, such as Finder and Messages, and into apps that only take pictures. A video is copied
as its file.

## How photos are taken

A photo is the frame the preview is showing, with the same shape, zoom, mirroring and effect. The shot is exactly
what you saw.

An iPhone used as a Continuity Camera gives a Mac app a live picture of 1920×1080 in the format Booth uses, and
stills of that same size. Those stills add no detail, and they come back framed differently from the preview: about
5% more height, squeezed into the same size. So Booth does not use them.

Some cameras offer a still larger than their live picture. With "Larger stills when the camera has them" on in
Settings, Booth takes that still instead and applies the same shape, zoom, mirroring and effect to it. It keeps to the preview
frame while Center Stage, Portrait or Studio Light is on, so the shot shows the effect you saw.

Booth logs the sizes it sees and which of the two it saved:

```bash
/usr/bin/log show --last 10m --info --predicate 'subsystem == "com.pats.booth"'
```

## Layout of the code

| Folder | What is in it |
| --- | --- |
| `Booth/App` | The app, its menus, and `AppModel`, which runs the countdown and each kind of capture. |
| `Booth/Camera` | `CameraModel` (which cameras exist, which is live), `CaptureEngine` (the capture session, stills, recording), `FrameSurface` (the Metal preview). |
| `Booth/Core` | Effects, the strip layout, the shapes shots are cut to, the zoom, the layout of the grid of all shots, file naming and what Copy puts on the clipboard. No camera or UI, and covered by the tests. |
| `Booth/Library` | `Library`, which keeps shots in the Photos album or in the folder. |
| `Booth/UI` | The SwiftUI views. |

Every frame goes through one path: the camera hands it to `CaptureEngine`, which cuts it to the chosen shape, zooms
it, mirrors it, applies the effect, and puts it in `FrameHub`. The preview, the blurred backdrop, the effect thumbnails and the movie recorder all read from
there.

## Demo mode

```bash
open build/Booth.app --args --demo
```

This runs Booth with a made-up moving picture and a made-up camera list. It asks for no permissions, keeps its
settings apart, and saves to a temporary folder (or to the folder named in `BOOTH_DEMO_FOLDER`). It is for looking at
the interface.

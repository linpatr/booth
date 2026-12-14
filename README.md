# Booth

A photo booth for the Mac, built to replace Photo Booth. It takes photos, four-shot strips and videos from any camera,
uses an iPhone through Continuity Camera, and keeps its shots in the Photos app.

![Booth's window: the live picture with its zoom steps, the filmstrip of recent shots, and the capture controls](docs/screenshots/camera.png)

| | |
|:-:|:-:|
| ![The effects shelf under the live picture, each effect shown live](docs/screenshots/effects.png) | ![The camera picker: Automatic, three cameras, the microphone, Mirror and Center Stage](docs/screenshots/camera-picker.png) |
| Effects, each shown live | The camera picker |
| ![A four-shot strip in a two by two layout, opened from the filmstrip](docs/screenshots/strip.png) | ![The grid of all shots, with photos in several shapes, two strips and a video](docs/screenshots/all-shots.png) |
| A four-shot strip | All shots |

The pictures are from [demo mode](#demo-mode), which draws a stand-in picture in place of a camera.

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

**Burst.** In Photo mode, the burst button to the left of the shape button makes one press of the shutter take 3, 5
or 10 photos in a row, about three a second. Each photo is saved as its own shot, so you can keep the best one and
delete the rest. A strip also takes several shots on one press, but it pauses before each and puts all four on one
sheet. The dots at the top of the picture fill as the photos are taken. With the timer on, it counts down once,
before the first photo. Capture › Burst has the same choices.

**Photo coach.** The coach button at the top right, or the C key, turns on a coach for the live picture. A card in
its top left corner grades three things, Light, Angle and Framing, with a green check, a yellow "!" or a red warning
sign, and says the one thing that would most improve the shot: "The light is behind you. Turn to face it.", "The
camera is below your face. Raise it to eye level.", "Move closer to the camera." It looks at the largest face, marks
it with four corners, and with the head too high or too low draws a line where the eyes should be. The light comes
first, because it makes or spoils a portrait and is the hardest to fix afterward, then the camera's angle and height,
then the framing.

It judges:

- Light: a bright background behind the face (backlight), a dark face in a dim room, a face so bright it loses
  detail, and one half of the face much darker than the other. A dim face in a bright room is not called dark, since
  skin itself can be dark.
- Angle: the camera below the face, which looks up the nose (Vision's pitch, the chin raised), looking down, the face
  turned away, and the head tilted. A camera a little above the eyes is allowed, as it is flattering.
- Framing: the face too small or too large, the head at the top edge or too low, the face far off center, and in a
  group, another face cut off by the edge.

A tip must hold for a moment before it shows, and once shown stays at least two seconds, so it does not flicker. The
figure button on the card, or the P key, gives a pose idea, the next one each time. With the coach on, a strip gives
each of its four shots its own pose idea, shown by the countdown. The coach runs on the Mac with Apple's Vision
framework, four times a second on a small copy of the picture. Nothing is saved or sent. It is hidden while a shot is
taken, and it is never in the shots. Camera › Photo Coach and Camera › Pose Idea do the same.

**Timer and flash.** The timer counts down 3, 5 or 10 seconds. The screen flash turns the whole display white for
each photo, which lights your face in a dark room. During a burst it stays white from the first photo to the last.

**Shape.** The button next to the timer shows the shape of the picture, 16:9 from an iPhone. Its menu cuts shots to
4:3, 1:1 or 4:5 instead, and a camera that is not 16:9 is offered 16:9 as well. The cut is taken from the middle of
the camera's picture, so the other shapes have fewer pixels: from an iPhone's 1920×1080, 4:3 is 1440×1080, 1:1 is
1080×1080 and 4:5 is 864×1080. The preview takes the same shape, and photos, strips and videos are saved in it. The
shape cannot be changed during a countdown, a strip or a recording.

**Zoom.** The steps on the bottom edge of the live picture set the zoom. The = and - keys step in and out, 0 goes
back to 1×, and a pinch on the trackpad sets any zoom in between. Zoom can change during a countdown or a recording.

With an iPhone, Booth asks the phone to zoom with its own lenses, so the picture stays sharp. The steps are 0.5×, 1×,
2× and 3×. 0.5× is the phone's ultra wide lens, which shows more than the usual picture. The lens and the zoom belong
to the camera, not to Booth: other apps that use the phone as a camera get the same picture, the video menu in the
Mac's menu bar shows the same setting, and it stays as it was left. macOS does not publish these controls for Mac
apps, so Booth calls them by name (`Booth/Camera/LensBridge.m`), and a macOS update could take them away. Booth would
then zoom an iPhone the way it zooms any other camera. It also does that while Center Stage is on, because Center Stage
frames the picture itself.

With any other camera the steps are 1×, 1.5×, 2× and 3×, and the zoom is Booth's own: it enlarges the middle of the
picture. That adds no detail. At 2× a shot holds a quarter of the camera's pixels, stretched back to the full size, so
what is saved keeps the size it would have had. There is no zooming out, because Booth has no picture beyond the edge
of what the camera sends.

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
grid always opens at the bottom, on the newest shots, also when it is opened while a shot is being looked at. The dates on screen show as the window's title. Each shot keeps its own shape, so a strip shows whole. Click a shot to see it large; Escape goes back to the
grid, and Escape again (or the shutter, or G) goes back to the camera. The arrow keys move a ring from shot to shot
and Space opens the ringed one. The slider at the bottom right sets how large the shots are drawn, and so do a pinch
on the trackpad and Command-plus and Command-minus. With a shot ringed, the toolbar buttons, F, Command-C and Delete
act on it.

**Favorites.** The heart button next to the size slider shows only the favorites in the grid, and shows every shot
again when clicked again. Shots › Favorites Only does the same, and from the camera it opens the grid showing only
favorites. The arrow keys move through the favorites, and so do they in a shot opened from there. A shot taken out of
Favorites leaves the grid at once. Favorites are kept in Photos, so a heart added in either app shows in both. The
filter stays as it was left while Booth runs, and starts off at each launch, so a filter left on never hides shots.

**Right-click.** Right-click the large picture, or any shot in the filmstrip or the grid, for Copy, Favorite, Share,
Show in Photos and Delete. Copy (also Command-C) puts a photo on the clipboard as its file and as a picture, so it pastes
into apps that take files, such as Finder and Messages, and into apps that only take pictures. A video is copied
as its file.

## How photos are taken

A photo is the frame the preview is showing, with the same shape, zoom, mirroring and effect. The shot is exactly
what you saw.

An iPhone used as a Continuity Camera gives a Mac app a live picture of 1920×1080 in the format Booth uses, and
lists stills of that same size only. Those stills add no detail, and they come back framed differently from the
preview: about 5% more height, squeezed into the same size. So Booth does not use them.

Apple's 2022 talk on Continuity Camera says a Mac app can still get the iPhone's photos at up to 12 megapixels, by
turning on "high resolution capture", an older switch the iPhone does not list. With "Larger stills when the camera
has them" on, Booth turns it on for an iPhone and asks for one with every photo. A full-size photo may be framed
differently from the video: 4:3 where the video is 16:9, without the phone's zoom, or squeezed. So Booth looks for the
live picture in it, by comparing the two small and in grey at many sizes and positions. It saves that part of the
photo, which has far more pixels than the video. If the photo does not come or does not show the live picture (taken through another lens, say), Booth saves the frame from the press instead. And if the first
full-size photo is no larger than the video, Booth stops asking until it is opened again. The log says what came
back and what was saved.

With an iPhone 14 on macOS 27, the full-size photo is 4032×2268: the 16:9 part of the 12-megapixel sensor. The video
shows about 98% of its width and 95% of its height, stretched to 16:9, so Booth saves a 3972×2234 photo shaped like
the preview. That is about four times the pixels of the video.

Zooming an iPhone 14 past 1× uses only the middle of its sensor, since it has no zoom lens: at 2× half the width and
half the height, a quarter of the detail, and at 3× a ninth. A zoomed photo is saved with the detail it holds, about
2.2 MP at 2× and 1 MP at 3×, and never enlarged. It is still the phone's photo, which is cleaner than a frame of the
compressed video. 0.5× is the phone's separate ultra wide camera. Bursts, strips and videos always use the live
video: a full-size photo takes about a second to arrive, and a strip's photos are 1200 pixels wide.

**Sizes.** A label at the top left of the preview shows the live picture's size and what the next shot will be saved
at, then what shapes the picture: which of the iPhone's cameras is in use, at what zoom, and the video effects that
are on, with their sliders, as in "Live 2.1 MP | Photo 2.1 MP | Main 1× | Portrait f/3 | Studio Light 50%". Center
Stage, Portrait, Studio Light and Background change only the video, so while one is on a photo is a frame of the
video. Edge Light is real light, so it does not. When the photo will be a frame for another reason, the label says
why. Before the first photo at a zoom, the photo's size is a guess and says "about". Booth remembers what each lens's full-size photos turned out to be. The tooltip explains each
number. Camera › Show Sizes hides the label.

The viewer has the same label for a saved shot: its size, where the picture came from ("Full-size photo" or "Video
frame"), and the lens and effects it was taken with. Booth writes that last part into each photo's EXIF user comment,
as "Booth | Full-size photo | Main 1x | Portrait f/3", so it stays with the photo in Photos too. Shots from before
this, and videos, show their size only.

Some cameras offer a still larger than their live picture. With "Larger stills when the camera has them" on in
Settings, Booth takes that still instead and applies the same shape, zoom, mirroring and effect to it. It keeps to the preview
frame while Center Stage, Portrait or Studio Light is on, so the shot shows the effect you saw.

The photos of a burst always come from the preview frames, because a camera's larger still takes too long to arrive
to get three a second. Two photos of a burst are never the same frame.

Booth logs the sizes it sees and which of the two it saved, and each tip the coach gives with the numbers behind it:

```bash
/usr/bin/log show --last 10m --info --predicate 'subsystem == "com.pats.booth"'
```

## Layout of the code

| Folder | What is in it |
| --- | --- |
| `Booth/App` | The app, its menus, `AppModel`, which runs the countdown and each kind of capture, and `CoachModel`, which runs the photo coach. |
| `Booth/Camera` | `CameraModel` (which cameras exist, which is live), `CaptureEngine` (the capture session, stills, recording), `FrameSurface` (the Metal preview), `CoachAnalyzer` (the coach's measurements: the face, its angles and the light on it). |
| `Booth/Core` | Effects, the strip layout, the burst choices, the photo coach's rules (`PhotoCoach`), the shapes shots are cut to, the zoom, the layout of the grid of all shots, file naming and what Copy puts on the clipboard. No camera or UI, and covered by the tests. |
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
the interface. Its shots are files, which have nowhere to keep a favorite mark, so the demo keeps its favorites in its
own settings, by file name, to let Favorites be tried without Photos.

To try the photo coach without a camera, name a picture with a face in `BOOTH_DEMO_IMAGE`. The demo shows it in
place of the moving picture, drifting a little, and reads it again when the file changes, so pictures can be swapped
while it runs:

```bash
BOOTH_DEMO_IMAGE=~/Desktop/face.png build/Booth.app/Contents/MacOS/Booth --demo
```

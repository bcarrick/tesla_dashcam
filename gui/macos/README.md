# Tesla Dashcam — Mac app

A small native macOS front end for the `tesla_dashcam` command-line tool.
Pick your input folders, set the options with menus and switches, and click
**Create Video**. The app shows the exact command it runs (with a Copy
button) and streams the program's output into a log pane. Your settings are
remembered between launches.

## Build

Requires the Xcode command line tools (`swiftc`).

```bash
./build.sh            # builds gui/macos/build/Tesla Dashcam.app
./build.sh --install  # also copies it into /Applications
```

## Use

1. Under **Advanced**, choose how to run tesla_dashcam:
   - **From source code** (default when no binary is installed): runs this
     repo with `.venv/bin/python -m tesla_dashcam`. Click **Set Up** once to
     create `.venv` and install `requirements.txt`. This needs a Homebrew
     ffmpeg; for the timestamp overlay it must be `ffmpeg-full`
     (`brew install ffmpeg-full`), because the plain `ffmpeg` formula has no
     `drawtext` filter. The app uses `ffmpeg-full` automatically when present.
   - **Installed program**: a built `tesla_dashcam` binary (it bundles its
     own ffmpeg), default `/Applications/tesla_dashcam`.
2. Add input folders with **Add Folder…**, or use **Add TeslaCam Folder**
   to pick SavedClips / SentryClips / RecentClips from a plugged-in drive.
3. Choose options and check the **Preview** tab, then click
   **Create Video** (⌘↩). **Stop** (⌘.) cancels.

Anything the form doesn't cover can go in **Extra arguments**
(e.g. `--fps 30 --loglevel DEBUG`). The input folders always come after a
`--` in the command, so list-valued options such as `--scale` can't swallow
them.

## Output folder

Videos are saved to **Save to** (default
`/Volumes/Extreme SSD/TeslaCam/processed`), in a subfolder named after the
first input folder, e.g. `…/processed/SavedClips/`. Create Video is disabled
while the drive in that path isn't connected.

## Preview

The Preview tab is rendered by tesla_dashcam itself, so it can't drift from
what Create Video makes:

1. It picks the first event (in tesla_dashcam's own order) and that event's
   earliest clip with the most cameras.
2. It makes a 2-second sample starting 3 seconds into the clip (past the
   cameras' green colour warm-up when the car wakes). Each camera is
   re-encoded nearly losslessly from exactly that moment, and its
   `creation_time` and file name move forward 3 seconds, so the timestamp
   drawn matches the real video. Clips shorter than ~5.5 s are stream-copied
   from the start instead. Samples are cached in
   `~/Library/Caches/local.tesla-dashcam.gui/preview`.
3. It runs tesla_dashcam on the sample with the same look settings and extra
   arguments (minus merging, time ranges/offsets and other run-only options)
   and shows its first frame of footage (after the 3-second map title screen,
   when that's on).

It re-renders on its own, about half a second after you change anything that
affects the picture, and pauses while a video is being created.

Checked against full runs on real footage: without the offset the preview
matched the real video's first frame pixel for pixel (SSIM 1.000) across all
layouts, mirror/swap, camera exclusion, timestamp, font, background, scale and
camera-position options. With the offset it matches the real video at that
moment at SSIM 0.97–0.99 (near-lossless re-encode, within a frame).

When launched from Finder, the app adds Homebrew's `ffmpeg-full` and
`bin` folders to `PATH` so ffmpeg is found.

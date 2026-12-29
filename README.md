<p align="center"><img src="docs/icon.png" width="128" alt="VHS Recorder icon"></p>

<h1 align="center">VHS Recorder</h1>

<p align="center"><b>A free helper tool for rescuing family videos from VHS and Video8 tapes on a Mac.</b></p>

<h2 align="center"><a href="https://github.com/Denn4ce/vhs-recorder/releases/latest/download/VHS.Recorder.zip">⬇️&nbsp; Download VHS Recorder (free)</a></h2>

## What it does

- Records your tape while you watch the picture and sound level.
- Stops by itself when the tape ends.
- Cuts the recording into separate videos, one for each time the camera recorded.
- Files them by year, month and day, using the date shown in the picture.
- Makes quiet tapes louder, and can move everything to an external drive.

## What you need

- A Mac with macOS 12.7 (Monterey) or newer, Apple Silicon or Intel
- A VCR or camcorder
- A USB video capture card (the small stick with the red, white and yellow plugs)

You do **not** need a GitHub account, and nothing else has to be installed.

## Getting started

1. Click **Download VHS Recorder** above.
2. Open your Downloads folder and double-click `VHS.Recorder.zip`.
3. Drag **VHS Recorder** into your **Applications** folder and open it.
4. The first time, your Mac will say it cannot check the app. Close that message, open
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
   On macOS 12 it is **System Preferences → Security & Privacy → General → Open Anyway**.
5. Allow the camera and microphone when asked. (That is your capture card, not your webcam.)
6. Plug in the capture card, press **Record**, then press play on the tape.

If the card is not found, pick it under **Settings → Video device** and **Sound device**.

## Good to know

- One hour of tape takes about 4 GB, and the separate videos about as much again.
- The date must be visible in the picture, written as day, month, year with the time below it,
  in the lower right corner. Videos without it are still saved, in a folder called `undated`.
- The app is not notarised by Apple, which is why step 4 is needed.
- Tested on a recent Apple Silicon Mac. Older macOS versions and Intel Macs are not yet tested
  on real hardware.

<details>
<summary>For developers</summary>

Build with Homebrew instead (installs ffmpeg and Python):

```bash
brew tap denn4ce/vhs-recorder https://github.com/Denn4ce/vhs-recorder.git
brew install denn4ce/vhs-recorder/vhs-recorder
vhs-recorder-install
```

Run the tests with `python3 -m unittest -q`, build with `sh app/build.sh`, and make the
downloadable app with `sh app/standalone.sh` (needs `vendor/`, see the script).
Bundled software is listed in [THIRD-PARTY.md](THIRD-PARTY.md).

</details>

# VHS Recorder

A Mac app that records VHS and Video8 tapes from a USB capture card and splits them into one clip
per camcorder recording, filed as `VHS captures/year/Month/day/`, using the date stamp in the picture.

- Live preview with an input level meter, separate recording and listening volume
- Stops by itself after 2 minutes of blue or black screen
- One loudness adjustment per tape
- Optional move to an external drive, with every copy verified
- Split existing videos by dropping them on the window

## Requirements

macOS 14 or later, Homebrew, Apple's Command Line Tools (`xcode-select --install`) and a USB capture
card. The app looks for a card called "USB Video"; choose any other one in Settings.
Homebrew installs ffmpeg and Python for you.

## Install

```bash
brew tap denn4ce/vhs-recorder https://github.com/Denn4ce/vhs-recorder.git
brew install denn4ce/vhs-recorder/vhs-recorder
vhs-recorder-install
```

macOS asks for Camera and Microphone access on first launch.

Update with `brew update && brew upgrade vhs-recorder && vhs-recorder-install`.

## Development

```bash
python3 -m unittest -q
sh app/build.sh
```

Stamps are read as day, month, year plus a 24-hour time in the lower right corner.

#!/usr/bin/env python3
"""Change the volume of a finished recording in place; the picture is copied untouched.

Usage: python3 gain.py RECORDING DB
"""
import sys
from pathlib import Path

import split

source = Path(sys.argv[1])
options = split.sound_options(float(sys.argv[2]))
if options:
    part = source.with_name(f".{source.stem}.part{source.suffix}")
    split.ffmpeg("-y", "-i", source, "-map", "0", "-c:v", "copy", *options,
                 "-c:a", "aac", "-b:a", "192k", part)
    part.replace(source)
    print(f"Recording volume changed by {float(sys.argv[2]):+} dB")

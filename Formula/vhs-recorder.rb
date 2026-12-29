class VhsRecorder < Formula
  desc "Record VHS and Video8 tapes on a Mac and split them into dated clips"
  homepage "https://github.com/Denn4ce/vhs-recorder"
  url "https://github.com/Denn4ce/vhs-recorder.git", tag: "v1.1.0"
  head "https://github.com/Denn4ce/vhs-recorder.git", branch: "release"

  depends_on "ffmpeg"
  depends_on :macos
  depends_on "python@3.14"

  def install
    system "sh", "app/build.sh", "--no-install"
    prefix.install "app/build/VHS Recorder.app"
    (bin/"vhs-recorder-install").write <<~SH
      #!/bin/sh
      # Copy the app to /Applications (run again after an upgrade).
      set -e
      if pgrep -x VHSRecorder >/dev/null; then echo "Quit VHS Recorder first."; exit 1; fi
      ditto "#{opt_prefix}/VHS Recorder.app" "/Applications/VHS Recorder.app"
      open "/Applications/VHS Recorder.app"
    SH
  end

  def caveats
    <<~EOS
      To put VHS Recorder in Applications, run:
        vhs-recorder-install
    EOS
  end

  test do
    assert_match "self-test passed", shell_output("'#{prefix}/VHS Recorder.app/Contents/MacOS/VHSRecorder' --self-test")
  end
end

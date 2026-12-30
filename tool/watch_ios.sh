#!/bin/bash
# Runs the self-running build on an iPhone and an iPad simulator, takes pictures and fails on any error.
id=com.pennora.handwritingnotes.pdfeditor
mkdir -p shots
for kind in iPhone iPad; do
  sim=$(xcrun simctl list devices available | grep "$kind" | head -1 | grep -oE '[0-9A-F-]{36}')
  xcrun simctl boot $sim && xcrun simctl bootstatus $sim > /dev/null
  xcrun simctl install $sim build/ios/iphonesimulator/Runner.app || exit 1
  xcrun simctl privacy $sim grant microphone $id
  xcrun simctl launch $sim $id
  log=$(xcrun simctl get_app_container $sim $id data)/tmp/autoplay.txt
  for n in $(seq 60); do
    sleep 3
    xcrun simctl io $sim screenshot --type=jpeg shots/$kind-$(printf %02d $n).jpg 2> /dev/null
    grep -q 'AUTOPLAY done' "$log" 2> /dev/null && break
  done
  cp "$log" shots/$kind.txt; cat shots/$kind.txt
  xcrun simctl shutdown $sim
done
grep -q 'AUTOPLAY done' shots/iPhone.txt && grep -q 'AUTOPLAY done' shots/iPad.txt && ! grep -h ERROR shots/iPhone.txt shots/iPad.txt

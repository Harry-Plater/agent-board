#!/bin/sh
# Runs the tests. With only Apple's command-line tools (no Xcode), the test
# framework lives outside the default search path, so point at it.
set -e
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [ -d "$F" ]; then
  L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
  exec swift test -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L
fi
exec swift test

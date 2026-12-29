#!/bin/bash
# Run on a Mac with Xcode installed
set -e
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=14.0 -fobjc-arc -dynamiclib \
-framework UIKit -framework AVFoundation -framework WebKit -framework CoreMedia -framework Foundation -framework CoreGraphics -framework QuartzCore \
  -install_name @executable_path/Frameworks/MFL7Skip.dylib \
  -o MFL7Skip.dylib MFL7Skip.m
echo "built MFL7Skip.dylib"

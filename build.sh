#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="CodexTool"
BUILD_DIR="$DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DESKTOP_APP="$HOME/Desktop/$APP_NAME.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Generate native macOS .icns icon
cat > "$BUILD_DIR/make_icon.m" << 'ICONEOF'
#import <Cocoa/Cocoa.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) return 1;
        NSString *outDir = [NSString stringWithUTF8String:argv[1]];
        NSArray *sizes = @[@16, @32, @64, @128, @256, @512, @1024];
        for (NSNumber *num in sizes) {
            int s = num.intValue;
            NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
                initWithBitmapDataPlanes:NULL
                              pixelsWide:s
                              pixelsHigh:s
                           bitsPerSample:8
                         samplesPerPixel:4
                                hasAlpha:YES
                                isPlanar:NO
                          colorSpaceName:NSDeviceRGBColorSpace
                             bytesPerRow:0
                            bitsPerPixel:0];
            [NSGraphicsContext saveGraphicsState];
            [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];

            CGFloat pad = s * 0.08;
            NSRect rect = NSMakeRect(pad, pad, s - pad * 2, s - pad * 2);
            CGFloat radius = rect.size.width * 0.22;

            NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
            NSGradient *grad = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithCalibratedRed:0.09 green:0.10 blue:0.13 alpha:1.0]
                                                             endingColor:[NSColor colorWithCalibratedRed:0.03 green:0.03 blue:0.05 alpha:1.0]];
            [grad drawInBezierPath:bg angle:-90.0];

            [[NSColor colorWithWhite:1.0 alpha:0.16] setStroke];
            bg.lineWidth = MAX(1.0, s * 0.015);
            [bg stroke];

            NSPoint center = NSMakePoint(s * 0.5, s * 0.5);
            CGFloat ringR = s * 0.26;
            CGFloat lw = MAX(1.5, s * 0.055);

            NSBezierPath *track = [NSBezierPath bezierPath];
            [track appendBezierPathWithArcWithCenter:center radius:ringR startAngle:0 endAngle:360];
            [[NSColor colorWithWhite:1.0 alpha:0.14] setStroke];
            track.lineWidth = lw;
            [track stroke];

            NSBezierPath *arc = [NSBezierPath bezierPath];
            [arc appendBezierPathWithArcWithCenter:center radius:ringR startAngle:90 endAngle:-170 clockwise:YES];
            [[NSColor colorWithCalibratedRed:0.20 green:0.85 blue:0.95 alpha:1.0] setStroke];
            arc.lineWidth = lw;
            arc.lineCapStyle = NSLineCapStyleRound;
            [arc stroke];

            CGFloat dotR = s * 0.065;
            NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - dotR, center.y - dotR, dotR * 2, dotR * 2)];
            [[NSColor colorWithCalibratedRed:0.25 green:0.92 blue:0.55 alpha:1.0] setFill];
            [dot fill];

            NSBezierPath *needle = [NSBezierPath bezierPath];
            [needle moveToPoint:center];
            [needle lineToPoint:NSMakePoint(center.x + ringR * 0.58, center.y + ringR * 0.48)];
            [[NSColor colorWithCalibratedRed:0.25 green:0.92 blue:0.55 alpha:1.0] setStroke];
            needle.lineWidth = MAX(1.2, s * 0.038);
            needle.lineCapStyle = NSLineCapStyleRound;
            [needle stroke];

            [NSGraphicsContext restoreGraphicsState];

            NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            NSString *fileName = nil;
            if (s == 16) fileName = @"icon_16x16.png";
            else if (s == 32) {
                [png writeToFile:[outDir stringByAppendingPathComponent:@"icon_16x16@2x.png"] atomically:YES];
                fileName = @"icon_32x32.png";
            } else if (s == 64) fileName = @"icon_32x32@2x.png";
            else if (s == 128) fileName = @"icon_128x128.png";
            else if (s == 256) {
                [png writeToFile:[outDir stringByAppendingPathComponent:@"icon_128x128@2x.png"] atomically:YES];
                fileName = @"icon_256x256.png";
            } else if (s == 512) {
                [png writeToFile:[outDir stringByAppendingPathComponent:@"icon_256x256@2x.png"] atomically:YES];
                fileName = @"icon_512x512.png";
            } else if (s == 1024) fileName = @"icon_512x512@2x.png";
            if (fileName) {
                [png writeToFile:[outDir stringByAppendingPathComponent:fileName] atomically:YES];
            }
        }
    }
    return 0;
}
ICONEOF

ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
clang -O2 -fobjc-arc -framework Cocoa "$BUILD_DIR/make_icon.m" -o "$BUILD_DIR/make_icon"
"$BUILD_DIR/make_icon" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET" "$BUILD_DIR/make_icon" "$BUILD_DIR/make_icon.m"

# Compile Universal binary (Apple Silicon + Intel) if supported, otherwise native arch
if clang -O2 -fobjc-arc \
  -arch arm64 -arch x86_64 \
  -framework Cocoa \
  -framework Foundation \
  -framework QuartzCore \
  "$DIR/src/CodexMenuBar.m" \
  -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME" 2>/dev/null; then
  echo "Compiled Universal binary (arm64 + x86_64)"
else
  clang -O2 -fobjc-arc \
    -framework Cocoa \
    -framework Foundation \
    -framework QuartzCore \
    "$DIR/src/CodexMenuBar.m" \
    -o "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
  echo "Compiled native architecture binary"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>CodexTool</string>
  <key>CFBundleIdentifier</key>
  <string>com.codextool.CodexTool</string>
  <key>CFBundleName</key>
  <string>CodexTool</string>
  <key>CFBundleDisplayName</key>
  <string>CodexTool</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleVersion</key>
  <string>1.0.0</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
</dict>
</plist>
EOF

# Deploy copy to Desktop
rm -rf "$DESKTOP_APP"
cp -R "$APP_BUNDLE" "$DESKTOP_APP"

echo "Built and deployed to Desktop: $DESKTOP_APP"

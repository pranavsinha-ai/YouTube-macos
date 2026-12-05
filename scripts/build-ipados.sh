#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET_PLATFORM="${1:-simulator}" # simulator | device
BUILD_CONFIG="${2:-Release}"
PROJECT_PATH="${ROOT_DIR}/YouTube.xcodeproj"
SCHEME_NAME="YouTube iPadOS"
DERIVED_DATA="${TMPDIR:-/tmp}/YouTube-iPadOS-DerivedData"
ICON_OUTPUT="${ROOT_DIR}/Resources/iPadOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
OUT_DIR="${ROOT_DIR}/build/iPadOS"

echo "▸ Generating Full-Bleed 1024x1024 Dark Liquid Glass iPadOS AppIcon..."
ICON_SWIFT="/tmp/gen_yt_ipados_icon.swift"
cat << 'EOF' > "${ICON_SWIFT}"
import AppKit
import CoreGraphics

let size = 1024
let s = CGFloat(size)
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
), let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else {
    fatalError("Failed to create graphics context")
}

let colorSpace = CGColorSpaceCreateDeviceRGB()
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

let fullRect = CGRect(x: 0, y: 0, width: s, height: s)
let baseColors = [
    NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.17, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.06, green: 0.065, blue: 0.085, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.03, green: 0.035, blue: 0.05, alpha: 1.0).cgColor
] as CFArray
if let grad = CGGradient(colorsSpace: colorSpace, colors: baseColors, locations: [0.0, 0.52, 1.0]) {
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: fullRect.minX, y: fullRect.maxY),
        end: CGPoint(x: fullRect.maxX, y: fullRect.minY),
        options: []
    )
}

let glowColors = [
    NSColor(calibratedRed: 0.95, green: 0.08, blue: 0.18, alpha: 0.30).cgColor,
    NSColor(calibratedRed: 0.95, green: 0.08, blue: 0.18, alpha: 0.0).cgColor
] as CFArray
if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    ctx.drawRadialGradient(glow, startCenter: center, startRadius: s * 0.05, endCenter: center, endRadius: s * 0.48, options: [])
}

let sheenPath = CGMutablePath()
sheenPath.addEllipse(in: CGRect(x: -s * 0.1, y: s * 0.54, width: s * 1.2, height: s * 0.72))
ctx.saveGState()
ctx.addPath(sheenPath)
ctx.clip()
let sheenColors = [
    NSColor.white.withAlphaComponent(0.20).cgColor,
    NSColor.white.withAlphaComponent(0.04).cgColor,
    NSColor.white.withAlphaComponent(0.0).cgColor
] as CFArray
if let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 0.65, 1.0]) {
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: s * 0.5, y: s),
        end: CGPoint(x: s * 0.5, y: s * 0.5),
        options: []
    )
}
ctx.restoreGState()

let badgeW = s * 0.60
let badgeH = s * 0.42
let badgeRect = CGRect(x: (s - badgeW) * 0.5, y: (s - badgeH) * 0.5, width: badgeW, height: badgeH)
let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: badgeH * 0.27, cornerHeight: badgeH * 0.27, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.032, color: NSColor.black.withAlphaComponent(0.5).cgColor)
ctx.addPath(badgePath)
ctx.setFillColor(NSColor(calibratedRed: 0.92, green: 0.08, blue: 0.16, alpha: 1.0).cgColor)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(badgePath)
ctx.clip()
let badgeColors = [
    NSColor(calibratedRed: 1.0, green: 0.18, blue: 0.24, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.85, green: 0.05, blue: 0.14, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.68, green: 0.02, blue: 0.10, alpha: 1.0).cgColor
] as CFArray
if let badgeGrad = CGGradient(colorsSpace: colorSpace, colors: badgeColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        badgeGrad,
        start: CGPoint(x: badgeRect.midX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.midX, y: badgeRect.minY),
        options: []
    )
}
let pillSheen = [
    NSColor.white.withAlphaComponent(0.32).cgColor,
    NSColor.white.withAlphaComponent(0.0).cgColor
] as CFArray
if let ps = CGGradient(colorsSpace: colorSpace, colors: pillSheen, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        ps,
        start: CGPoint(x: badgeRect.midX, y: badgeRect.maxY),
        end: CGPoint(x: badgeRect.midX, y: badgeRect.midY),
        options: []
    )
}
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(badgePath)
ctx.setLineWidth(max(1.5, s * 0.004))
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
ctx.strokePath()
ctx.restoreGState()

let triW = badgeW * 0.28
let triH = badgeH * 0.44
let cx = s * 0.515
let cy = s * 0.5
let triPath = CGMutablePath()
triPath.move(to: CGPoint(x: cx - triW * 0.46, y: cy + triH * 0.5))
triPath.addLine(to: CGPoint(x: cx + triW * 0.56, y: cy))
triPath.addLine(to: CGPoint(x: cx - triW * 0.46, y: cy - triH * 0.5))
triPath.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.006), blur: s * 0.015, color: NSColor.black.withAlphaComponent(0.3).cgColor)
ctx.addPath(triPath)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillPath()
ctx.restoreGState()

if let pngData = rep.representation(using: .png, properties: [:]) {
    try pngData.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
EOF

mkdir -p "$(dirname "${ICON_OUTPUT}")" "${OUT_DIR}" /tmp/clang-cache
export TMPDIR="${TMPDIR:-/tmp}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-cache}"

swift "${ICON_SWIFT}" "${ICON_OUTPUT}"
rm -f "${ICON_SWIFT}"

if [ "${TARGET_PLATFORM}" = "device" ]; then
    DESTINATION="generic/platform=iOS"
    SDK_SUBDIR="Release-iphoneos"
    EXTRA_SIGN_FLAGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")
    if [ "${BUILD_CONFIG}" = "Debug" ]; then
        SDK_SUBDIR="Debug-iphoneos"
    fi
else
    DESTINATION="generic/platform=iOS Simulator"
    SDK_SUBDIR="Release-iphonesimulator"
    EXTRA_SIGN_FLAGS=()
    if [ "${BUILD_CONFIG}" = "Debug" ]; then
        SDK_SUBDIR="Debug-iphonesimulator"
    fi
fi

echo "▸ Building ${SCHEME_NAME} (${TARGET_PLATFORM} / ${BUILD_CONFIG})..."
cd "${ROOT_DIR}"
xcodebuild \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME_NAME}" \
    -configuration "${BUILD_CONFIG}" \
    -destination "${DESTINATION}" \
    -derivedDataPath "${DERIVED_DATA}" \
    ${EXTRA_SIGN_FLAGS[@]+"${EXTRA_SIGN_FLAGS[@]}"} \
    build

BUILT_APP="${DERIVED_DATA}/Build/Products/${SDK_SUBDIR}/YouTube.app"
DEST_APP="${OUT_DIR}/YouTube-iPadOS-${TARGET_PLATFORM}.app"
if [ -d "${BUILT_APP}" ]; then
    rm -rf "${DEST_APP}"
    cp -R "${BUILT_APP}" "${DEST_APP}"
    echo "✅ Built ${DEST_APP}"
else
    echo "⚠️ Build succeeded, product at ${DERIVED_DATA}/Build/Products"
fi

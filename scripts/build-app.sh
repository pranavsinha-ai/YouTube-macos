#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="${1:-release}"
EXECUTABLE_NAME="TubePad"
APP_DISPLAY_NAME="YouTube"
APP_BUNDLE="${ROOT_DIR}/build/${APP_DISPLAY_NAME}.app"
LEGACY_BUNDLE="${ROOT_DIR}/build/${EXECUTABLE_NAME}.app"

echo "▸ Building ${EXECUTABLE_NAME} (${BUILD_CONFIG})..."
cd "${ROOT_DIR}"
mkdir -p /tmp/clang-cache
export TMPDIR="${TMPDIR:-/tmp}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-cache}"
swift build --disable-sandbox -c "${BUILD_CONFIG}"

BIN_PATH="$(swift build --disable-sandbox -c "${BUILD_CONFIG}" --show-bin-path)"
EXECUTABLE="${BIN_PATH}/${EXECUTABLE_NAME}"
RESOURCE_BUNDLE="${BIN_PATH}/${EXECUTABLE_NAME}_TubePadCore.bundle"

echo "▸ Generating Dark Liquid Glass YouTube AppIcon..."
ICON_SWIFT="/tmp/gen_yt_icon.swift"
ICON_PNG_1024="/tmp/yt_icon_1024.png"
ICON_PNG_512="/tmp/yt_icon_512.png"
ICON_PNG_256="/tmp/yt_icon_256.png"

cat << 'EOF' > "${ICON_SWIFT}"
import AppKit
import CoreGraphics

func renderIcon(size: Int, outputPath: String) {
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

    // Outer macOS squircle inset
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Drop shadow behind dark glass tile
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.02), blur: s * 0.045, color: NSColor.black.withAlphaComponent(0.55).cgColor)
    ctx.addPath(squircle)
    ctx.setFillColor(NSColor(calibratedRed: 0.06, green: 0.065, blue: 0.085, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Dark obsidian glass gradient fill
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let baseColors = [
        NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.17, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.065, blue: 0.085, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.03, green: 0.035, blue: 0.05, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: baseColors, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Subtle crimson ambient glow behind YouTube badge
    let glowColors = [
        NSColor(calibratedRed: 0.95, green: 0.08, blue: 0.18, alpha: 0.28).cgColor,
        NSColor(calibratedRed: 0.95, green: 0.08, blue: 0.18, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        let center = CGPoint(x: s * 0.5, y: s * 0.5)
        ctx.drawRadialGradient(glow, startCenter: center, startRadius: s * 0.04, endCenter: center, endRadius: s * 0.44, options: [])
    }

    // Liquid Glass upper specular reflection dome
    let sheenPath = CGMutablePath()
    sheenPath.addEllipse(in: CGRect(x: rect.minX - rect.width * 0.1, y: rect.midY + rect.height * 0.06, width: rect.width * 1.2, height: rect.height * 0.72))
    ctx.saveGState()
    ctx.addPath(sheenPath)
    ctx.clip()
    let sheenColors = [
        NSColor.white.withAlphaComponent(0.22).cgColor,
        NSColor.white.withAlphaComponent(0.04).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor
    ] as CFArray
    if let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 0.65, 1.0]) {
        ctx.drawLinearGradient(
            sheenGrad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.midY),
            options: []
        )
    }
    ctx.restoreGState()
    ctx.restoreGState()

    // Specular Liquid Glass rim stroke around squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setLineWidth(max(1.5, s * 0.008))
    let rimColors = [
        NSColor.white.withAlphaComponent(0.55).cgColor,
        NSColor.white.withAlphaComponent(0.14).cgColor,
        NSColor.white.withAlphaComponent(0.28).cgColor
    ] as CFArray
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let rimGrad = CGGradient(colorsSpace: colorSpace, colors: rimColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            rimGrad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Center glossy YouTube rounded pill
    let badgeW = s * 0.56
    let badgeH = s * 0.39
    let badgeRect = CGRect(x: (s - badgeW) * 0.5, y: (s - badgeH) * 0.5, width: badgeW, height: badgeH)
    let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: badgeH * 0.27, cornerHeight: badgeH * 0.27, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.5).cgColor)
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
    // Glass sheen across top half of YouTube badge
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

    // Crisp rim around the YouTube badge
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
    ctx.strokePath()
    ctx.restoreGState()

    // White Play triangle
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
        try? pngData.write(to: URL(fileURLWithPath: outputPath))
    }
}

renderIcon(size: 1024, outputPath: "/tmp/yt_icon_1024.png")
renderIcon(size: 512, outputPath: "/tmp/yt_icon_512.png")
renderIcon(size: 256, outputPath: "/tmp/yt_icon_256.png")
EOF

swift "${ICON_SWIFT}"
python3 - <<PY
import struct

entries = [
    (b"ic08", "${ICON_PNG_256}"),
    (b"ic09", "${ICON_PNG_512}"),
    (b"ic10", "${ICON_PNG_1024}"),
]
chunks = bytearray()
for ostype, path in entries:
    with open(path, "rb") as f:
        data = f.read()
    chunks += ostype + struct.pack(">I", len(data) + 8) + data

total_len = 8 + len(chunks)
icns_bytes = b"icns" + struct.pack(">I", total_len) + chunks
with open("${ROOT_DIR}/Resources/AppIcon.icns", "wb") as out:
    out.write(icns_bytes)
PY
rm -f "${ICON_SWIFT}" "${ICON_PNG_512}" "${ICON_PNG_256}"

echo "▸ Packaging ${APP_BUNDLE}..."
rm -rf "${LEGACY_BUNDLE}" "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${EXECUTABLE}" "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "${ROOT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

if [ -d "${RESOURCE_BUNDLE}" ]; then
  cp -R "${RESOURCE_BUNDLE}" "${APP_BUNDLE}/Contents/Resources/"
fi

echo "▸ Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

echo "✅ Built ${APP_BUNDLE}"

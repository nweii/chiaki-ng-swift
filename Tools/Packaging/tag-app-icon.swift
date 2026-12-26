import AppKit
import CoreText

// Copies an Icon Composer document and adds a label pill under the artwork, for builds made with a version tag.
// The label is cut out of the pill, so it stays readable however the system colours the icon.

let arguments = CommandLine.arguments
guard arguments.count == 4, !arguments[3].isEmpty else {
    FileHandle.standardError.write(Data("usage: tag-app-icon.swift <source.icon> <output.icon> <tag>\n".utf8))
    exit(1)
}
let source = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2])
let label = arguments[3].uppercased()

let canvas: CGFloat = 1024
let pillHeight: CGFloat = 190
let pillCentre: CGFloat = 825
let pillPadding: CGFloat = 66
let tightestPadding: CGFloat = 44
let widestPill: CGFloat = 912
let artworkScale = 0.78
let artworkOffset = -100.0

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

func labelPath() -> CGPath {
    let text = NSAttributedString(string: label, attributes: [
        .font: NSFont.systemFont(ofSize: 129, weight: .heavy),
        .kern: 7,
    ])
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(CTLineCreateWithAttributedString(text)) as! [CTRun] {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        let font = attributes[kCTFontAttributeName] as! CTFont
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &positions)
        for (glyph, position) in zip(glyphs, positions) {
            if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                path.addPath(outline, transform: CGAffineTransform(translationX: position.x, y: position.y))
            }
        }
    }
    return path
}

func svgData(_ path: CGPath) -> String {
    func text(_ point: CGPoint) -> String {
        String(format: "%.2f %.2f", point.x, point.y)
    }
    var data = ""
    path.applyWithBlock { pointer in
        let points = pointer.pointee.points
        switch pointer.pointee.type {
        case .moveToPoint: data += "M\(text(points[0]))"
        case .addLineToPoint: data += "L\(text(points[0]))"
        case .addQuadCurveToPoint: data += "Q\(text(points[0])) \(text(points[1]))"
        case .addCurveToPoint: data += "C\(text(points[0])) \(text(points[1])) \(text(points[2]))"
        case .closeSubpath: data += "Z"
        @unknown default: fail("Unknown path element in the label")
        }
    }
    return data
}

let outline = labelPath()
let bounds = outline.boundingBoxOfPath
// A long label gives up its side padding before it gets smaller.
let shrink = min(1, (widestPill - 2 * tightestPadding) / bounds.width)
var placement = CGAffineTransform(translationX: canvas / 2, y: pillCentre)
    .scaledBy(x: shrink, y: -shrink)
    .translatedBy(x: -bounds.midX, y: -bounds.midY)
guard let letters = outline.copy(using: &placement) else {
    fail("Could not place the label")
}
let pillWidth = min(widestPill, max(pillHeight, bounds.width * shrink + 2 * pillPadding))
let pill = CGPath(
    roundedRect: CGRect(
        x: (canvas - pillWidth) / 2,
        y: pillCentre - pillHeight / 2,
        width: pillWidth,
        height: pillHeight
    ),
    cornerWidth: pillHeight / 2,
    cornerHeight: pillHeight / 2,
    transform: nil
)
let badge = """
<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <path fill="#C8E034" fill-rule="evenodd" d="\(svgData(pill.subtracting(letters)))"/>
</svg>

"""

let document = source.appendingPathComponent("icon.json")
guard var icon = try JSONSerialization.jsonObject(with: Data(contentsOf: document)) as? [String: Any],
      var groups = icon["groups"] as? [[String: Any]], !groups.isEmpty
else {
    fail("No groups in \(document.path)")
}
for group in groups.indices {
    guard var layers = groups[group]["layers"] as? [[String: Any]] else {
        fail("A group in \(document.path) has no layers")
    }
    for layer in layers.indices {
        let position = layers[layer]["position"] as? [String: Any]
        let scale = (position?["scale"] as? NSNumber)?.doubleValue ?? 1
        let offset = (position?["translation-in-points"] as? [NSNumber])?.map(\.doubleValue) ?? [0, 0]
        layers[layer]["position"] = [
            "scale": scale * artworkScale,
            "translation-in-points": [offset[0] * artworkScale, offset[1] * artworkScale + artworkOffset],
        ] as [String: Any]
    }
    groups[group]["layers"] = layers
}
// The system lights each group as one piece of glass, so the pill needs its own to leave the artwork's shading alone.
// An icon can have four groups. The back two, the cross and the square, share a row and don't overlap, so they can
// share one.
if groups.count == 4 {
    let back = groups.removeLast()
    groups[2]["layers"] = (groups[2]["layers"] as? [[String: Any]] ?? []) + (back["layers"] as? [[String: Any]] ?? [])
}
var badgeGroup = groups[0]
badgeGroup["name"] = "Badge"
badgeGroup["translucency"] = ["enabled": false, "value": 0.4] as [String: Any]
badgeGroup["layers"] = [[
    "name": "badge",
    "image-name": "badge.svg",
    "fill-specializations": [["appearance": "tinted", "value": "system-light"]],
] as [String: Any]]
groups.insert(badgeGroup, at: 0)
icon["groups"] = groups

try? FileManager.default.removeItem(at: output)
try FileManager.default.copyItem(at: source, to: output)
try JSONSerialization.data(withJSONObject: icon, options: [.prettyPrinted, .sortedKeys])
    .write(to: output.appendingPathComponent("icon.json"))
try Data(badge.utf8).write(to: output.appendingPathComponent("Assets/badge.svg"))

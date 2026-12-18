import AppKit
import CoreGraphics
import CoreImage
import ImageIO

/// Resolves the clean desktop wallpaper and menu-bar surface treatment for a display so
/// `DisplayFrameOverlay` paints a seamless continuation of the menu bar with zero window shadows
/// bleeding into the blur or margins.
enum DisplayFrameBackdrop {
    /// The resolved fill for one display's frame overlay.
    enum Fill {
        case solid(NSColor)
        case gradient(top: NSColor, bottom: NSColor)
        case image(CGImage)
    }

    /// How macOS currently draws the menu bar surface.
    enum SurfaceMode: Equatable {
        /// Reduce Transparency is on: solid opaque menu-bar fill (`Mica: MenuBar-Opaque.caar`).
        case opaque(isDark: Bool)
        /// "Show menu bar background" (`SLSMenuBarUseBlurredAppearance`) is on: blurred wallpaper
        /// with macOS's `MenuBarLight` / `MenuBarDark` frosted glass wash.
        case blurred(isDark: Bool)
        /// macOS 27 default transparent menu bar: raw wallpaper behind menu items.
        case transparent
    }

    private enum RawWallpaper {
        case solid(NSColor)
        case gradient(top: NSColor, bottom: NSColor)
        case image(CGImage, placement: WallpaperPlacement, background: NSColor)
    }

    /// Cache for the `/System/Library/Desktop Pictures/Solid Colors/*.png` normalized-name map.
    private static let solidColorFiles: [String: URL] = {
        let dir = URL(fileURLWithPath: "/System/Library/Desktop Pictures/Solid Colors", isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [:] }
        var map: [String: URL] = [:]
        for url in urls where url.pathExtension.lowercased() == "png" {
            let key = DisplayFrameGeometry.normalizedColorKey(url.deletingPathExtension().lastPathComponent)
            if !key.isEmpty { map[key] = url }
        }
        return map
    }()

    private static let sharedCIContext = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        .useSoftwareRenderer: false,
    ])

    /// Path to the macOS wallpaper store directory (monitored for live wallpaper changes).
    static var wallpaperStoreDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store", isDirectory: true)
    }

    /// Current menu-bar surface mode for a display whose bar appearance is `barIsDark`.
    static func surfaceMode(barIsDark: Bool) -> SurfaceMode {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            return .opaque(isDark: barIsDark)
        }
        if isMenuBarBlurred {
            return .blurred(isDark: barIsDark)
        }
        return .transparent
    }

    /// Whether macOS's "Show menu bar background" / blurred menu bar appearance is enabled.
    static var isMenuBarBlurred: Bool {
        if let raw = CFPreferencesCopyAppValue("SLSMenuBarUseBlurredAppearance" as CFString,
                                               kCFPreferencesAnyApplication) {
            if let boolVal = raw as? Bool { return boolVal }
            if let numVal = raw as? NSNumber { return numVal.boolValue }
        }
        if let raw = CFPreferencesCopyAppValue("showOpaqueMenuBar" as CFString,
                                               "com.apple.desktopsettings.menubar" as CFString) {
            if let boolVal = raw as? Bool { return boolVal }
            if let numVal = raw as? NSNumber { return numVal.boolValue }
        }
        return false
    }

    /// Resolves the final frame fill for `screen` matching its menu bar's surface mode.
    static func resolve(for screen: NSScreen,
                        displayKey: String,
                        geometry: DisplayFrameGeometry,
                        barIsDark: Bool) -> Fill {
        let mode = surfaceMode(barIsDark: barIsDark)
        if case .opaque(let isDark) = mode {
            return .solid(opaqueMenuBarColor(isDark: isDark))
        }

        guard let raw = loadRawWallpaper(for: screen, displayKey: displayKey, isDark: barIsDark) else {
            return .solid(fallbackMenuBarColor(isDark: barIsDark))
        }

        switch mode {
        case .opaque(let isDark):
            return .solid(opaqueMenuBarColor(isDark: isDark))

        case .transparent:
            switch raw {
            case .solid(let color):
                return .solid(color)
            case .gradient(let top, let bottom):
                return .gradient(top: top, bottom: bottom)
            case .image(let cgImage, let placement, let bg):
                if let rendered = renderWallpaperImage(cgImage,
                                                       placement: placement,
                                                       background: bg,
                                                       geometry: geometry,
                                                       scale: screen.backingScaleFactor,
                                                       blurMode: nil) {
                    return .image(rendered)
                }
                return .solid(bg)
            }

        case .blurred(let isDark):
            switch raw {
            case .solid(let color):
                return .solid(applyMenuBarWash(to: color, isDark: isDark))
            case .gradient(let top, let bottom):
                return .gradient(top: applyMenuBarWash(to: top, isDark: isDark),
                                 bottom: applyMenuBarWash(to: bottom, isDark: isDark))
            case .image(let cgImage, let placement, let bg):
                // Blurred glass has no high-frequency detail above 1× point resolution, keeping
                // memory light even on 5K displays.
                if let rendered = renderWallpaperImage(cgImage,
                                                       placement: placement,
                                                       background: bg,
                                                       geometry: geometry,
                                                       scale: 1,
                                                       blurMode: isDark) {
                    return .image(rendered)
                }
                return .solid(applyMenuBarWash(to: bg, isDark: isDark))
            }
        }
    }

    /// Subtle inner edge hairline matching macOS's 1 px window border under the menu bar.
    static func innerBorderColor(barIsDark: Bool) -> NSColor {
        barIsDark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14)
            : NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.10)
    }

    // MARK: - Menu-bar material transform

    /// Exact `Mica: MenuBar-Opaque.caar` colours from `Aqua.car` / `DarkAqua.car`.
    static func opaqueMenuBarColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.1765, green: 0.1765, blue: 0.1765, alpha: 1)
            : NSColor(srgbRed: 0.9647, green: 0.9647, blue: 0.9647, alpha: 1)
    }

    private static func fallbackMenuBarColor(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.15, alpha: 1)
            : NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1)
    }

    /// Reproduces macOS 27's `MenuBarLight` / `MenuBarDark` blurred vibrancy wash on a colour:
    /// saturation boost + translucent veil calibrated against live menu-bar captures
    /// (`Gold 2 (254,226,212) -> (255,235,223)`, near-white `(252,252,250) -> (253,253,252)`,
    /// `Black (0,0,0) -> (7,7,7)`).
    static func applyMenuBarWash(to color: NSColor, isDark: Bool) -> NSColor {
        guard let srgb = color.usingColorSpace(.sRGB) else { return color }
        let r0 = srgb.redComponent
        let g0 = srgb.greenComponent
        let b0 = srgb.blueComponent
        let lum = 0.2126 * r0 + 0.7152 * g0 + 0.0722 * b0

        let saturation: CGFloat = isDark ? 1.25 : 1.35
        let rs = min(1, max(0, lum + (r0 - lum) * saturation))
        let gs = min(1, max(0, lum + (g0 - lum) * saturation))
        let bs = min(1, max(0, lum + (b0 - lum) * saturation))

        if isDark {
            let tint: CGFloat = 0.15
            let alpha: CGFloat = 0.18
            return NSColor(
                srgbRed: rs * (1 - alpha) + tint * alpha,
                green: gs * (1 - alpha) + tint * alpha,
                blue: bs * (1 - alpha) + tint * alpha,
                alpha: 1
            )
        } else {
            let alpha: CGFloat = 0.34
            return NSColor(
                srgbRed: rs * (1 - alpha) + alpha,
                green: gs * (1 - alpha) + alpha,
                blue: bs * (1 - alpha) + alpha,
                alpha: 1
            )
        }
    }

    /// Renders an image wallpaper into `windowFrame` coordinates (aligned 1:1 with `screenFrame`),
    /// optionally applying the menu-bar blur + vibrancy wash.
    private static func renderWallpaperImage(_ cgImage: CGImage,
                                             placement: WallpaperPlacement,
                                             background: NSColor,
                                             geometry: DisplayFrameGeometry,
                                             scale: CGFloat,
                                             blurMode isDarkBlur: Bool?) -> CGImage? {
        let widthPx = max(1, Int((geometry.windowFrame.width * scale).rounded()))
        let heightPx = max(1, Int((geometry.windowFrame.height * scale).rounded()))
        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil,
                                  width: widthPx,
                                  height: heightPx,
                                  bitsPerComponent: 8,
                                  bytesPerRow: 0,
                                  space: srgbSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }

        ctx.scaleBy(x: scale, y: scale)
        let bgColor = (background.usingColorSpace(.sRGB) ?? background).cgColor
        ctx.setFillColor(bgColor)
        ctx.fill(CGRect(origin: .zero, size: geometry.windowFrame.size))

        let drawRect = geometry.imageDrawRect(
            imageSize: CGSize(width: cgImage.width, height: cgImage.height),
            placement: placement
        )
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: drawRect)

        guard let baseImage = ctx.makeImage() else { return nil }
        guard let isDark = isDarkBlur else { return baseImage }

        let extent = CGRect(x: 0, y: 0, width: widthPx, height: heightPx)
        let ci = CIImage(cgImage: baseImage)
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 22.0 * scale])
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: isDark ? 1.25 : 1.35])
        let veil = isDark
            ? CIImage(color: CIColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 0.18))
            : CIImage(color: CIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.34))
        let composited = veil.composited(over: ci).cropped(to: extent)
        return sharedCIContext.createCGImage(composited, from: extent, format: .RGBA8, colorSpace: srgbSpace)
    }

    // MARK: - Reading the system wallpaper store

    private static func loadRawWallpaper(for screen: NSScreen,
                                         displayKey: String,
                                         isDark: Bool) -> RawWallpaper? {
        if let content = wallpaperContent(forDisplayKey: displayKey),
           let parsed = parseWallpaperContent(content, isDark: isDark) {
            return parsed
        }
        // Fallback via public NSWorkspace API (also works inside the App Store sandbox for
        // system pictures in /System/Library/Desktop Pictures).
        if let url = NSWorkspace.shared.desktopImageURL(for: screen),
           let cg = loadImage(from: url, preferDark: isDark) {
            return .image(cg, placement: .crop, background: fallbackMenuBarColor(isDark: isDark))
        }
        return nil
    }

    private static func wallpaperContent(forDisplayKey displayKey: String) -> [String: Any]? {
        let storeURL = wallpaperStoreDirectoryURL.appendingPathComponent("Index.plist")
        guard let data = try? Data(contentsOf: storeURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        if let displays = plist["Displays"] as? [String: Any],
           let entry = displays[displayKey] as? [String: Any],
           let desktop = entry["Desktop"] as? [String: Any],
           let content = desktop["Content"] as? [String: Any] {
            return content
        }
        if let all = plist["AllSpacesAndDisplays"] as? [String: Any],
           let desktop = all["Desktop"] as? [String: Any],
           let content = desktop["Content"] as? [String: Any] {
            return content
        }
        if let def = plist["SystemDefault"] as? [String: Any],
           let desktop = def["Desktop"] as? [String: Any],
           let content = desktop["Content"] as? [String: Any] {
            return content
        }
        return nil
    }

    private static func parseWallpaperContent(_ content: [String: Any], isDark: Bool) -> RawWallpaper? {
        guard let choices = content["Choices"] as? [[String: Any]],
              let choice = choices.first else { return nil }
        let provider = (choice["Provider"] as? String ?? "").lowercased()
        let config = decodePlistDictionary(choice["Configuration"] as? Data)
        let options = decodePlistDictionary(content["EncodedOptionValues"] as? Data)

        if provider.contains("choice.color") {
            let color = resolveColorWallpaper(config: config, options: options)
            guard let color else { return nil }
            if optionBool(options, key: "shouldGenerateGradient") == true {
                return .gradient(top: color, bottom: darkenForGradient(color))
            }
            return .solid(color)
        }

        if provider.contains("choice.aerials"),
           let assetID = config?["assetID"] as? String, !assetID.isEmpty {
            let aerialURL = URL(fileURLWithPath:
                "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/Resources/\(assetID).png")
            if let cg = loadImage(from: aerialURL, preferDark: isDark) {
                return .image(cg, placement: .crop, background: fallbackMenuBarColor(isDark: isDark))
            }
        }

        // Image / Dynamic / Built-in macOS wallpaper: check Files[0].relative and Configuration url.
        let placement = WallpaperPlacement(storeID: optionPickerID(options, key: "placement"))
        let bgColor = extractColor(from: options?["values"]) ?? fallbackMenuBarColor(isDark: isDark)
        for url in candidateImageURLs(choice: choice, config: config) {
            if let cg = loadImage(from: url, preferDark: isDark) {
                return .image(cg, placement: placement, background: bgColor)
            }
        }
        return nil
    }

    private static func resolveColorWallpaper(config: [String: Any]?,
                                              options: [String: Any]?) -> NSColor? {
        if let config {
            if let sysMap = config["systemColor"] as? [String: Any],
               let name = sysMap.keys.first,
               let color = loadSystemSolidColor(named: name) {
                return color
            }
            if let color = extractColor(from: config) {
                return color
            }
        }
        if let values = options?["values"] as? [String: Any] {
            if let custom = values["customColor"], let color = extractColor(from: custom) {
                return color
            }
            if let direct = values["color"], let color = extractColor(from: direct) {
                return color
            }
        }
        return nil
    }

    /// Loads one of macOS's 19 built-in solid colour wallpapers directly from
    /// `/System/Library/Desktop Pictures/Solid Colors/*.png` so sRGB values stay exact across OS versions.
    static func loadSystemSolidColor(named name: String) -> NSColor? {
        let key = DisplayFrameGeometry.normalizedColorKey(name)
        guard let url = solidColorFiles[key],
              let cg = loadImage(from: url, preferDark: false) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)
    }

    private static func darkenForGradient(_ color: NSColor) -> NSColor {
        guard let srgb = color.usingColorSpace(.sRGB) else { return color }
        return NSColor(srgbRed: srgb.redComponent * 0.82,
                       green: srgb.greenComponent * 0.82,
                       blue: srgb.blueComponent * 0.82,
                       alpha: 1)
    }

    private static func candidateImageURLs(choice: [String: Any], config: [String: Any]?) -> [URL] {
        var urls: [URL] = []
        if let files = choice["Files"] as? [[String: Any]] {
            for file in files {
                if let rel = file["relative"] as? String {
                    if let u = URL(string: rel), u.isFileURL { urls.append(u) }
                    else if rel.hasPrefix("/") { urls.append(URL(fileURLWithPath: rel)) }
                }
            }
        }
        if let config {
            for key in ["url", "relative", "path"] {
                if let raw = config[key] as? String, !raw.isEmpty {
                    if let u = URL(string: raw), u.isFileURL { urls.append(u) }
                    else if raw.hasPrefix("/") { urls.append(URL(fileURLWithPath: raw)) }
                }
            }
        }
        return urls
    }

    private static func loadImage(from url: URL, preferDark: Bool) -> CGImage? {
        if url.pathExtension.lowercased() == "madesktop" {
            // `.madesktop` is a plist describing a desktop asset bundle or image path.
            if let data = try? Data(contentsOf: url),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let path = (plist["imagePath"] as? String) ?? (plist["thumbnailPath"] as? String) {
                return loadImage(from: URL(fileURLWithPath: path), preferDark: preferDark)
            }
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        // Multi-frame `.heic` wallpapers typically store Light at index 0 and Dark at index 1
        // (or solar frames across the day); pick index 1 for 2-frame dark-appearance assets.
        let index = (count == 2 && preferDark) ? 1 : 0
        return CGImageSourceCreateImageAtIndex(source, index, nil)
    }

    private static func decodePlistDictionary(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }

    private static func optionPickerID(_ options: [String: Any]?, key: String) -> String? {
        guard let values = options?["values"] as? [String: Any],
              let entry = values[key] as? [String: Any],
              let picker = entry["picker"] as? [String: Any],
              let payload = picker["_0"] as? [String: Any] else { return nil }
        return payload["id"] as? String
    }

    private static func optionBool(_ options: [String: Any]?, key: String) -> Bool? {
        guard let values = options?["values"] as? [String: Any],
              let entry = values[key] as? [String: Any],
              let toggle = entry["toggle"] as? [String: Any],
              let payload = toggle["_0"] as? [String: Any] else { return nil }
        return payload["isOn"] as? Bool
    }

    /// Recursively extracts a colour dictionary containing `components: [Double]` (and optional
    /// encoded `colorSpace` name) from a wallpaper store bplist.
    private static func extractColor(from value: Any?) -> NSColor? {
        guard let value else { return nil }
        if let dict = value as? [String: Any] {
            if let components = dict["components"] as? [NSNumber], components.count >= 3 {
                let r = CGFloat(components[0].doubleValue)
                let g = CGFloat(components[1].doubleValue)
                let b = CGFloat(components[2].doubleValue)
                let a = components.count >= 4 ? CGFloat(components[3].doubleValue) : 1
                if let csData = dict["colorSpace"] as? Data,
                   let csName = (try? PropertyListSerialization.propertyList(from: csData, format: nil)) as? String {
                    if csName.contains("DisplayP3") {
                        return NSColor(displayP3Red: r, green: g, blue: b, alpha: a).usingColorSpace(.sRGB)
                    }
                    if csName.contains("GenericRGB") {
                        return NSColor(calibratedRed: r, green: g, blue: b, alpha: a).usingColorSpace(.sRGB)
                    }
                }
                return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
            }
            for nested in dict.values {
                if let found = extractColor(from: nested) { return found }
            }
        }
        if let array = value as? [Any] {
            for nested in array {
                if let found = extractColor(from: nested) { return found }
            }
        }
        return nil
    }
}

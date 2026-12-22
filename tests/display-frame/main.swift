import AppKit
import CoreGraphics
import Foundation

private var failures = 0
private var checks = 0

private func check(_ condition: Bool, _ message: String) {
    checks += 1
    if !condition {
        failures += 1
        fputs("FAIL: \(message)\n", stderr)
    }
}

private func approx(_ a: CGFloat, _ b: CGFloat, tol: CGFloat = 0.01) -> Bool {
    abs(a - b) <= tol
}

private func rectApprox(_ a: CGRect, _ b: CGRect, tol: CGFloat = 0.01) -> Bool {
    approx(a.minX, b.minX, tol: tol)
        && approx(a.minY, b.minY, tol: tol)
        && approx(a.width, b.width, tol: tol)
        && approx(a.height, b.height, tol: tol)
}

// 1. Built-in Retina display (1352x878, 30 pt menu bar, auto-hidden Dock):
//    windowFrame sits strictly below the menu bar, cutout matches WindowMarginPlan.safeFrame 1:1.
do {
    let screen = CGRect(x: 0, y: 0, width: 1352, height: 878)
    let visible = CGRect(x: 0, y: 0, width: 1352, height: 848)
    let geom = DisplayFrameGeometry(screenFrame: screen, visibleFrame: visible)!
    check(approx(geom.barHeight, 30), "built-in barHeight == 30")
    check(rectApprox(geom.windowFrame, CGRect(x: 0, y: 0, width: 1352, height: 848)),
          "windowFrame excludes 30 pt menu bar")
    check(rectApprox(geom.cutoutRect, CGRect(x: 20, y: 20, width: 1312, height: 828)),
          "cutoutRect leaves 20 pt left/right/bottom and 0 pt top")
    check(approx(geom.cutoutRect.maxY, geom.windowFrame.height),
          "cutout top is flush with windowFrame top (menu bar bottom)")
    check(approx(geom.cornerRadius, 16), "default 16 pt continuous corner radius")

    // Verify 1:1 equivalence with WindowMarginPlan.safeFrame in AX coordinates.
    let visibleAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: visible, primaryHeight: screen.maxY)
    let safeAX = WindowMarginPlan(visibleFrame: visibleAX).safeFrame!
    let cutoutCocoaScreen = CGRect(x: geom.windowFrame.minX + geom.cutoutRect.minX,
                                   y: geom.windowFrame.minY + geom.cutoutRect.minY,
                                   width: geom.cutoutRect.width,
                                   height: geom.cutoutRect.height)
    let cutoutAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: cutoutCocoaScreen, primaryHeight: screen.maxY)
    check(rectApprox(cutoutAX, safeAX), "cutout matches WindowMarginPlan.safeFrame in AX coords")
}

// 2. Visible Dock on bottom (70 pt), left (64 pt), right (64 pt):
do {
    let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
    // Bottom Dock
    let visibleBottom = CGRect(x: 0, y: 70, width: 2560, height: 1339) // barHeight = 31
    let gBot = DisplayFrameGeometry(screenFrame: screen, visibleFrame: visibleBottom)!
    check(approx(gBot.barHeight, 31), "5K barHeight == 31")
    check(rectApprox(gBot.windowFrame, CGRect(x: 0, y: 0, width: 2560, height: 1409)),
          "5K bottom-dock windowFrame covers full height below menu bar")
    check(rectApprox(gBot.cutoutRect, CGRect(x: 20, y: 90, width: 2520, height: 1319)),
          "5K bottom-dock cutoutRect leaves 70 + 20 pt at bottom")

    // Right Dock
    let visibleRight = CGRect(x: 0, y: 0, width: 2496, height: 1409)
    let gRight = DisplayFrameGeometry(screenFrame: screen, visibleFrame: visibleRight)!
    check(rectApprox(gRight.cutoutRect, CGRect(x: 20, y: 20, width: 2456, height: 1389)),
          "5K right-dock cutoutRect leaves 64 + 20 pt at right")

    // Left Dock
    let visibleLeft = CGRect(x: 64, y: 0, width: 2496, height: 1409)
    let gLeft = DisplayFrameGeometry(screenFrame: screen, visibleFrame: visibleLeft)!
    check(rectApprox(gLeft.cutoutRect, CGRect(x: 84, y: 20, width: 2456, height: 1389)),
          "5K left-dock cutoutRect leaves 64 + 20 pt at left")
}

// 3. Secondary display with negative origin (above / left of primary):
do {
    let primaryH: CGFloat = 878
    let secondaryScreen = CGRect(x: -2560, y: -200, width: 2560, height: 1440)
    let secondaryVisible = CGRect(x: -2560, y: -200, width: 2560, height: 1409)
    let g = DisplayFrameGeometry(screenFrame: secondaryScreen, visibleFrame: secondaryVisible)!
    check(rectApprox(g.windowFrame, CGRect(x: -2560, y: -200, width: 2560, height: 1409)),
          "secondary windowFrame preserves negative Cocoa origin")
    check(rectApprox(g.cutoutRect, CGRect(x: 20, y: 20, width: 2520, height: 1389)),
          "secondary cutoutRect is window-local")
    check(rectApprox(g.wallpaperRectInWindow, CGRect(x: 0, y: 0, width: 2560, height: 1440)),
          "wallpaperRectInWindow anchors at window bottom-left so top barHeight aligns above")

    let visibleAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: secondaryVisible, primaryHeight: primaryH)
    let safeAX = WindowMarginPlan(visibleFrame: visibleAX).safeFrame!
    let cutoutScreen = CGRect(x: g.windowFrame.minX + g.cutoutRect.minX,
                              y: g.windowFrame.minY + g.cutoutRect.minY,
                              width: g.cutoutRect.width,
                              height: g.cutoutRect.height)
    let cutoutAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: cutoutScreen, primaryHeight: primaryH)
    check(rectApprox(cutoutAX, safeAX), "secondary cutout matches WindowMarginPlan.safeFrame")
}

// 4. Auto-hidden menu bar (barHeight == 0) & tiny screen rejection:
do {
    let screen = CGRect(x: 0, y: 0, width: 1352, height: 878)
    let g = DisplayFrameGeometry(screenFrame: screen, visibleFrame: screen)!
    check(approx(g.barHeight, 0), "auto-hidden barHeight == 0")
    check(rectApprox(g.windowFrame, screen), "auto-hidden windowFrame == screenFrame")
    check(rectApprox(g.cutoutRect, CGRect(x: 20, y: 20, width: 1312, height: 858)),
          "auto-hidden cutout leaves 20 pt sides/bottom, 0 pt top")

    let tiny = CGRect(x: 0, y: 0, width: 220, height: 210)
    check(DisplayFrameGeometry(screenFrame: tiny, visibleFrame: tiny) == nil,
          "rejects displays too small for minimumSide safeFrame")
}

// 5. Image placement modes (crop, fit, stretch, center):
do {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 500)
    let visible = CGRect(x: 0, y: 0, width: 1000, height: 470)
    let g = DisplayFrameGeometry(screenFrame: screen, visibleFrame: visible)!
    let crop = g.imageDrawRect(imageSize: CGSize(width: 1000, height: 1000), placement: .crop)
    check(rectApprox(crop, CGRect(x: 0, y: -250, width: 1000, height: 1000)),
          "square image cropped to 2:1 display fills width and centers vertically")
    let fit = g.imageDrawRect(imageSize: CGSize(width: 1000, height: 1000), placement: .fit)
    check(rectApprox(fit, CGRect(x: 250, y: 0, width: 500, height: 500)),
          "square image fit to 2:1 display fills height and centers horizontally")
    let stretch = g.imageDrawRect(imageSize: CGSize(width: 400, height: 300), placement: .stretch)
    check(rectApprox(stretch, CGRect(x: 0, y: 0, width: 1000, height: 500)),
          "stretch fills full screenFrame")
    let center = g.imageDrawRect(imageSize: CGSize(width: 400, height: 300), placement: .center)
    check(rectApprox(center, CGRect(x: 300, y: 100, width: 400, height: 300)),
          "center keeps native size centered in screenFrame")
}

// 6. Fullscreen detection distinguishes true fullscreen (y=0..H) from Fill-state window (y=30..H):
do {
    let screenAX = DisplayFrameGeometry.screenFrameAX(
        cocoaFrame: CGRect(x: 0, y: 0, width: 1352, height: 878),
        primaryHeight: 878
    )
    check(DisplayFrameGeometry.coversFullDisplay(
        windowBoundsAX: CGRect(x: 0, y: 0, width: 1352, height: 878),
        screenFrameAX: screenAX
    ), "true fullscreen window covers display")
    check(!DisplayFrameGeometry.coversFullDisplay(
        windowBoundsAX: CGRect(x: 0, y: 30, width: 1352, height: 848),
        screenFrameAX: screenAX
    ), "filled window below menu bar does not trigger fullscreen hide")
    check(!DisplayFrameGeometry.coversFullDisplay(
        windowBoundsAX: CGRect(x: 20, y: 30, width: 1312, height: 828),
        screenFrameAX: screenAX
    ), "safeFrame window does not trigger fullscreen hide")
}

// 7. System solid color lookup and menu-bar wash calibration against macOS 27.3 captures:
do {
    let expectedKeys = [
        "black", "blueViolet", "cyan", "dustyRose", "electricBlue", "gold", "gold2",
        "ocher", "plum", "redOrange", "roseGold", "silver", "softPink", "spaceGray",
        "spaceGrayPro", "stone", "teal", "turquoiseGreen", "yellow",
    ]
    for key in expectedKeys {
        check(DisplayFrameBackdrop.loadSystemSolidColor(named: key) != nil,
              "loads /System/Library/Desktop Pictures/Solid Colors PNG for \(key)")
    }

    // Gold 2 (254, 226, 212) -> MenuBarLight measured (255, 236, 223) within 2/255.
    let gold2 = DisplayFrameBackdrop.loadSystemSolidColor(named: "gold2")!
    let washedGold = DisplayFrameBackdrop.applyMenuBarWash(to: gold2, isDark: false).usingColorSpace(.sRGB)!
    let rG = Int(round(washedGold.redComponent * 255))
    let gG = Int(round(washedGold.greenComponent * 255))
    let bG = Int(round(washedGold.blueComponent * 255))
    check(abs(rG - 255) <= 2 && abs(gG - 236) <= 2 && abs(bG - 223) <= 2,
          "MenuBarLight wash on Gold 2 gives (\(rG),\(gG),\(bG)), expected ~(255,236,223)")

    // Black (0, 0, 0) -> MenuBarDark measured (6, 6, 6) within 2/255.
    let black = DisplayFrameBackdrop.loadSystemSolidColor(named: "black")!
    let washedBlack = DisplayFrameBackdrop.applyMenuBarWash(to: black, isDark: true).usingColorSpace(.sRGB)!
    let rB = Int(round(washedBlack.redComponent * 255))
    let gB = Int(round(washedBlack.greenComponent * 255))
    let bB = Int(round(washedBlack.blueComponent * 255))
    check(abs(rB - 6) <= 2 && abs(gB - 6) <= 2 && abs(bB - 6) <= 2,
          "MenuBarDark wash on Black gives (\(rB),\(gB),\(bB)), expected ~(6,6,6)")
}

// 8. Built-in display bottom outer corner geometry (MacBook Pro 14" at 1352x878 and 1512x982):
do {
    let g1352 = ScreenCornerGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1352, height: 878),
        physicalWidthMM: 301.235,
        overrideRadius: nil
    )!
    check(approx(g1352.radius, 17), "14-inch MBP at 1352x878 auto radius == 17 pt (got \(g1352.radius))")
    check(g1352.cornerExtent >= ceil(g1352.radius * 1.528),
          "cornerExtent covers full continuous squircle curve without clipping")
    check(rectApprox(g1352.bottomLeftWindowFrame, CGRect(x: 0, y: 0, width: g1352.cornerExtent, height: g1352.cornerExtent)),
          "bottom-left window anchors at screen bottom-left")
    check(rectApprox(g1352.bottomRightWindowFrame,
                     CGRect(x: 1352 - g1352.cornerExtent, y: 0, width: g1352.cornerExtent, height: g1352.cornerExtent)),
          "bottom-right window anchors at screen bottom-right")

    let g1512 = ScreenCornerGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        physicalWidthMM: 301.235,
        overrideRadius: nil
    )!
    check(approx(g1512.radius, 19), "14-inch MBP at native 1512x982 auto radius == 19 pt (got \(g1512.radius))")

    let gOverride = ScreenCornerGeometry(
        screenFrame: CGRect(x: 100, y: -50, width: 1352, height: 878),
        physicalWidthMM: 301.235,
        overrideRadius: 24
    )!
    check(approx(gOverride.radius, 24), "explicit radius override honored")
    check(approx(gOverride.bottomLeftWindowFrame.minX, 100) && approx(gOverride.bottomLeftWindowFrame.minY, -50),
          "bottom-left respects non-zero screen origin")
    check(approx(gOverride.bottomRightWindowFrame.maxX, 1452) && approx(gOverride.bottomRightWindowFrame.minY, -50),
          "bottom-right respects non-zero screen origin")
    let blMask = gOverride.maskRoundedRect(for: .bottomLeft)
    let brMask = gOverride.maskRoundedRect(for: .bottomRight)
    check(approx(blMask.minX, 0) && approx(blMask.minY, 0), "bottom-left mask anchors at (0,0)")
    check(approx(brMask.maxX, gOverride.cornerExtent) && approx(brMask.minY, 0),
          "bottom-right mask anchors at (cornerExtent, 0)")

    // ScreenCornerWindow must explicitly disallow Split View tiling and never become key/main.
    _ = NSApplication.shared
    let cornerWin = ScreenCornerWindow(side: .bottomLeft)
    check(cornerWin.collectionBehavior.contains(.fullScreenDisallowsTiling),
          "ScreenCornerWindow disallows Split View tiling")
    check(!cornerWin.canBecomeKey && !cornerWin.canBecomeMain,
          "ScreenCornerWindow cannot become key or main")
}

// 9. High-Performance Screen Sharing Virtual Display portrait (bottom-only) vs landscape (off):
do {
    check(DisplayMarginPolicy.isScreenSharingVirtualDisplay(
        localizedName: "Screen Sharing Virtual Display",
        vendorNumber: 0x6161_706c,
        modelNumber: 0x1234,
        serialNumber: 0x6d76_7300,
        isBuiltin: false
    ), "detects Apple High-Performance Screen Sharing Virtual Display by MVS signature")

    check(DisplayMarginPolicy.isScreenSharingVirtualDisplay(
        localizedName: "Virtuelles Bildschirmfreigabe-Display",
        vendorNumber: 0x6161_706c,
        modelNumber: 0x1234,
        serialNumber: 0x6d76_7301,
        isBuiltin: false
    ), "detects non-English Screen Sharing Virtual Display by vendor/model/serial")

    check(DisplayMarginPolicy.isScreenSharingVirtualDisplay(
        localizedName: "Screen Sharing Virtual Display",
        vendorNumber: 0,
        modelNumber: 0,
        serialNumber: 0,
        isBuiltin: false
    ), "detects Screen Sharing Virtual Display by localized name fallback")

    check(!DisplayMarginPolicy.isScreenSharingVirtualDisplay(
        localizedName: "Built-in Retina Display",
        vendorNumber: 0x0610,
        modelNumber: 0xa051,
        serialNumber: 0,
        isBuiltin: true
    ), "never misclassifies built-in display")

    check(!DisplayMarginPolicy.isScreenSharingVirtualDisplay(
        localizedName: "Studio Display",
        vendorNumber: 0x0610,
        modelNumber: 0xae36,
        serialNumber: 12345,
        isBuiltin: false
    ), "never misclassifies physical external display")

    // Portrait iOS Screen Sharing Virtual Display (540x998, 31pt menu bar): no side frame, 20pt bottom.
    let portraitScreen = CGRect(x: 0, y: 0, width: 540, height: 998)
    let portraitVisible = CGRect(x: 0, y: 0, width: 540, height: 967)
    let portraitPolicy = DisplayMarginPolicy.resolve(screenSize: portraitScreen.size, isScreenSharingVirtual: true)
    check(portraitPolicy == .bottomOnly, "portrait Screen Sharing Virtual Display uses .bottomOnly")
    let gPortrait = DisplayFrameGeometry(screenFrame: portraitScreen, visibleFrame: portraitVisible, policy: portraitPolicy)!
    check(rectApprox(gPortrait.windowFrame, CGRect(x: 0, y: 0, width: 540, height: 967)),
          "portrait virtual windowFrame excludes menu bar")
    check(rectApprox(gPortrait.cutoutRect, CGRect(x: 0, y: 20, width: 540, height: 947)),
          "portrait virtual cutoutRect drops left/right sides (x=0, width=540) and keeps 20 pt bottom")

    // Verify 1:1 match with WindowMarginPlan(.bottomOnly) in AX coords.
    let portraitVisibleAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: portraitVisible, primaryHeight: portraitScreen.maxY)
    let portraitSafeAX = WindowMarginPlan(visibleFrame: portraitVisibleAX, policy: portraitPolicy).safeFrame!
    let cutoutScreen = CGRect(x: gPortrait.windowFrame.minX + gPortrait.cutoutRect.minX,
                              y: gPortrait.windowFrame.minY + gPortrait.cutoutRect.minY,
                              width: gPortrait.cutoutRect.width,
                              height: gPortrait.cutoutRect.height)
    let cutoutAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: cutoutScreen, primaryHeight: portraitScreen.maxY)
    check(rectApprox(cutoutAX, portraitSafeAX), "portrait bottom-only cutout matches WindowMarginPlan.safeFrame")

    // Landscape iOS Screen Sharing Virtual Display (998x540): frame completely off (.none -> nil).
    let landscapeScreen = CGRect(x: 0, y: 0, width: 998, height: 540)
    let landscapeVisible = CGRect(x: 0, y: 0, width: 998, height: 509)
    let landscapePolicy = DisplayMarginPolicy.resolve(screenSize: landscapeScreen.size, isScreenSharingVirtual: true)
    check(landscapePolicy == .none && !landscapePolicy.isEnabled,
          "landscape Screen Sharing Virtual Display disables frame completely")
    check(DisplayFrameGeometry(screenFrame: landscapeScreen, visibleFrame: landscapeVisible, policy: landscapePolicy) == nil,
          "DisplayFrameGeometry returns nil for .none policy")

    // Physical portrait monitor (1440x2560) keeps full margins.
    check(DisplayMarginPolicy.resolve(screenSize: CGSize(width: 1440, height: 2560), isScreenSharingVirtual: false) == .full,
          "physical portrait monitor keeps .full margins")
}

if failures == 0 {
    print("PASS: \(checks) display-frame checks")
    exit(0)
} else {
    fputs("FAILED: \(failures) of \(checks) checks\n", stderr)
    exit(1)
}

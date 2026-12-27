import CoreGraphics
import Foundation

// Pure geometry checks for the hardened WindowMarginPlan:
// Enforces 20 pt left, right, and bottom margins (top flush with menu bar) on EVERY standard
// window — filled, left/right tiled, quarter-tiled, near-edge, or dragged past any margin.

var failed = 0
var checked = 0

func check(_ condition: Bool, _ message: String) {
    checked += 1
    if !condition {
        print("FAIL \(message)")
        failed += 1
    }
}

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x, y: y, width: w, height: h)
}

// MARK: - Conversions

let primary = 1440.0
let mainCocoa = rect(0, 0, 2560, 1409)
let mainAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: mainCocoa, primaryHeight: primary)
check(mainAX == rect(0, 31, 2560, 1409), "main visible frame converts to AX (0, 31, 2560, 1409) — got \(mainAX)")

let builtInCocoa = rect(593, -878, 1352, 848)
let builtInAX = WindowMarginPlan.visibleFrameAX(cocoaFrame: builtInCocoa, primaryHeight: primary)
check(builtInAX == rect(593, 1470, 1352, 848), "built-in visible frame converts to AX (593, 1470, 1352, 848) — got \(builtInAX)")

let laptopAX = rect(0, 30, 1352, 848)
let main = WindowMarginPlan(visibleFrame: mainAX)
let laptop = WindowMarginPlan(visibleFrame: laptopAX)

// MARK: - Safe frames

check(main.safeFrame == rect(20, 31, 2520, 1389),
      "main safe frame is 20 pt left/right/bottom and flush top — got \(String(describing: main.safeFrame))")
check(laptop.safeFrame == rect(20, 30, 1312, 828),
      "laptop safe frame is (20, 30, 1312, 828) — got \(String(describing: laptop.safeFrame))")

// MARK: - Fill & near-fill windows

check(main.adjustedFrame(for: rect(0, 31, 2560, 1409)) == rect(20, 31, 2520, 1389),
      "filled window clamps to safe frame")
check(main.adjustedFrame(for: rect(0, 31, 2560, 1411)) == rect(20, 31, 2520, 1389),
      "fill frame overhanging bottom clamps to safe frame")
check(main.adjustedFrame(for: rect(8, 38, 2544, 1394)) == rect(20, 31, 2520, 1389),
      "fill with built-in 8 pt margins clamps to 20 pt safe frame")
// Real-world regressions observed on built-in display:
check(laptop.adjustedFrame(for: rect(12, 30, 1328, 829)) == rect(20, 30, 1312, 828),
      "12 pt inset window (Antigravity) is pulled in to 20 pt margins")
check(laptop.adjustedFrame(for: rect(13, 30, 1325, 826)) == rect(20, 30, 1312, 826),
      "13 pt inset window (Finder) is pulled in horizontally while keeping valid bottom margin")
check(laptop.adjustedFrame(for: rect(20, 30, 1312, 828)) == nil,
      "window already at 20 pt margins (Safari/DSH) is untouched")

// MARK: - Left & Right tiled halves (zero middle overlap!)

let leftHalf = laptop.adjustedFrame(for: rect(0, 30, 676, 848))
let rightHalf = laptop.adjustedFrame(for: rect(676, 30, 676, 848))
check(leftHalf == rect(20, 30, 656, 828),
      "left-half tile keeps its center seam at 676 with 20 pt left & bottom — got \(String(describing: leftHalf))")
check(rightHalf == rect(676, 30, 656, 828),
      "right-half tile keeps its center seam at 676 with 20 pt right & bottom — got \(String(describing: rightHalf))")
check(leftHalf!.maxX <= rightHalf!.minX,
      "left-half and right-half never overlap in the middle")

// Built-in macOS 8 pt tiled margins on Left + Right halves:
let leftHalf8 = laptop.adjustedFrame(for: rect(8, 38, 664, 832))
let rightHalf8 = laptop.adjustedFrame(for: rect(680, 38, 664, 832))
check(leftHalf8 == rect(20, 30, 652, 828),
      "8 pt left-half trims outer left to 20 pt while keeping inner seam at 672 — got \(String(describing: leftHalf8))")
check(rightHalf8 == rect(680, 30, 652, 828),
      "8 pt right-half trims outer right to 1332 while keeping inner seam at 680 — got \(String(describing: rightHalf8))")
check(leftHalf8!.maxX == 672 && rightHalf8!.minX == 680,
      "8 pt middle gap between tiled halves is preserved")

// MARK: - Quarter tiles

let topLeft = laptop.adjustedFrame(for: rect(0, 30, 676, 424))
let botLeft = laptop.adjustedFrame(for: rect(0, 454, 676, 424))
let topRight = laptop.adjustedFrame(for: rect(676, 30, 676, 424))
let botRight = laptop.adjustedFrame(for: rect(676, 454, 676, 424))
check(topLeft == rect(20, 30, 656, 424), "top-left quarter trims only left — got \(String(describing: topLeft))")
check(botLeft == rect(20, 454, 656, 404), "bottom-left quarter trims left and bottom — got \(String(describing: botLeft))")
check(topRight == rect(676, 30, 656, 424), "top-right quarter trims only right — got \(String(describing: topRight))")
check(botRight == rect(676, 454, 656, 404), "bottom-right quarter trims right and bottom — got \(String(describing: botRight))")
check(topLeft!.maxY <= botLeft!.minY && topLeft!.maxX <= topRight!.minX,
      "quarter tiles never overlap each other")

// MARK: - Floating & dragged windows (nudge preserves size when it fits)

check(laptop.adjustedFrame(for: rect(347, 61, 721, 636)) == nil,
      "floating window well inside margins is untouched")
check(laptop.adjustedFrame(for: rect(5, 120, 721, 636)) == rect(20, 120, 721, 636),
      "floating window dragged near left nudges right without shrinking")
check(laptop.adjustedFrame(for: rect(625, 120, 721, 636)) == rect(611, 120, 721, 636),
      "floating window dragged near right nudges left without shrinking")
check(laptop.adjustedFrame(for: rect(347, 250, 721, 636)) == rect(347, 222, 721, 636),
      "floating window dragged near bottom nudges up without shrinking")
check(laptop.adjustedFrame(for: rect(-180, 100, 700, 600)) == rect(20, 100, 700, 600),
      "window dragged far off left nudges cleanly back inside without crushing width")
check(laptop.adjustedFrame(for: rect(900, 100, 700, 600)) == rect(632, 100, 700, 600),
      "window dragged far off right nudges cleanly back inside without crushing width")
check(laptop.adjustedFrame(for: rect(100, 10, 700, 600)) == rect(100, 30, 700, 600),
      "window poking above menu bar nudges down to visibleFrame.minY")
check(laptop.adjustedFrame(for: rect(5, 500, 500, 400)) == rect(20, 458, 500, 400),
      "floating window dragged off left and bottom nudges back without shrinking")
check(laptop.adjustedFrame(for: rect(5, 508, 420, 400), canResize: false) == rect(20, 458, 420, 400),
      "non-resizable window dragged past left and bottom nudges preserving size")
check(laptop.adjustedFrame(for: rect(920, 508, 420, 400), canResize: false) == rect(912, 458, 420, 400),
      "non-resizable window dragged past right and bottom nudges preserving size")
check(laptop.adjustedFrame(for: rect(0, 30, 150, 600)) == nil,
      "tiny narrow utility window (< 200 pt) is left untouched")
check(laptop.adjustedFrame(for: rect(20, 30, 700, 150)) == nil,
      "tiny short utility window (< 200 pt) is left untouched")

// MARK: - Pin detection & target matching

check(laptop.mayBeSystemPinned(rect(0, 30, 1352, 848)), "fill window may be system-pinned")
check(laptop.mayBeSystemPinned(rect(0, 30, 676, 848)), "left-half tile may be system-pinned")
check(laptop.mayBeSystemPinned(rect(676, 30, 676, 848)), "right-half tile may be system-pinned")
check(!laptop.mayBeSystemPinned(rect(347, 250, 721, 636)), "floating window is not system-pinned")

// iMac Pro 5K (2560x1440, visibleAX=(0, 31, 2560, 1409), safeAX=(20, 31, 2520, 1389)):
check(main.mayBeSystemPinned(rect(0, 31, 2560, 1409)),
      "iMac Pro full Fill (0, 31, 2560x1409) may be system-pinned")
check(main.mayBeSystemPinned(rect(20, 31, 2520, 1409)),
      "horizontally-inset vertically-pinned window (20, 31, 2520x1409) may be system-pinned")
check(main.mayBeSystemPinned(rect(696, 31, 669, 1409)),
      "centered full-height window (696, 31, 669x1409) may be system-pinned")
check(!main.mayBeSystemPinned(rect(20, 31, 2520, 1389)),
      "already-clamped safe window (20, 31, 2520x1389) is not system-pinned")
check(!main.mayBeSystemPinned(rect(20, 592, 1312, 828)),
      "non-full-height floating window (20, 592, 1312x828) is not system-pinned")

let noMarginPlan = WindowMarginPlan(visibleFrame: mainAX, policy: .none)
check(!noMarginPlan.mayBeSystemPinned(rect(0, 31, 2560, 1409)),
      "display with .none policy (bottomMargin == 0) is never system-pinned")

let bottomOnlyPinPlan = WindowMarginPlan(visibleFrame: rect(0, 31, 540, 967), policy: .bottomOnly)
check(bottomOnlyPinPlan.mayBeSystemPinned(rect(0, 31, 540, 967)),
      "bottomOnly display still detects full-height vertical pin")
check(!bottomOnlyPinPlan.mayBeSystemPinned(rect(0, 31, 540, 947)),
      "bottomOnly display clamped window is not system-pinned")

let fillTarget = rect(20, 31, 2520, 1389)
check(main.matchesTarget(rect(20, 31, 2520, 1389), target: fillTarget),
      "matchesTarget accepts exact safe target")
check(main.matchesTarget(rect(20, 31, 2512, 1380), target: fillTarget),
      "matchesTarget allows minor character-grid rounding within safeFrame")
check(!main.matchesTarget(rect(262, 90, 1952, 1293), target: fillTarget),
      "matchesTarget rejects collapsed centered window vs Fill target")
check(!main.matchesTarget(rect(20, 31, 2520, 1409), target: fillTarget),
      "matchesTarget rejects bottom-violating window even when size diff <= sizeTolerance")
check(!main.matchesTarget(rect(35, 31, 2505, 1389), target: fillTarget),
      "matchesTarget rejects origin drift beyond originTolerance")
check(!main.matchesTarget(rect(20, 31, 2490, 1389), target: fillTarget),
      "matchesTarget rejects width shrink beyond sizeTolerance")

// MARK: - Un-fill geometry & gesture detection (drag-away & Fill toggle-off)

check(main.isFilledToSafeFrame(rect(20, 31, 2520, 1389)),
      "isFilledToSafeFrame matches exact safeFrame")
check(main.isFilledToSafeFrame(rect(20, 31, 2512, 1380)),
      "isFilledToSafeFrame tolerates character-grid rounding inside safeFrame")
check(!main.isFilledToSafeFrame(rect(0, 31, 2560, 1409)),
      "isFilledToSafeFrame rejects unclamped system Fill")
check(!main.isFilledToSafeFrame(rect(20, 31, 1260, 1389)),
      "isFilledToSafeFrame rejects left half-tile")
check(!noMarginPlan.isFilledToSafeFrame(rect(0, 31, 2560, 1409)),
      "isFilledToSafeFrame is false when margins are disabled")

check(main.isSystemFillFrame(rect(0, 31, 2560, 1409)),
      "isSystemFillFrame matches 0 pt macOS Fill")
check(main.isSystemFillFrame(rect(8, 39, 2544, 1393)),
      "isSystemFillFrame matches 8 pt tiled-margin macOS Fill")
check(!main.isSystemFillFrame(rect(0, 31, 1280, 1409)),
      "isSystemFillFrame rejects left half-tile")
check(!main.isSystemFillFrame(rect(1280, 31, 1280, 1409)),
      "isSystemFillFrame rejects right half-tile")
check(!main.isSystemFillFrame(rect(20, 31, 2520, 1389)),
      "isSystemFillFrame rejects already-clamped safeFrame")
check(!noMarginPlan.isSystemFillFrame(rect(0, 31, 2560, 1409)),
      "isSystemFillFrame is false when margins are disabled")

check(main.isNonFilledFrame(rect(373, 184, 1814, 1083)),
      "isNonFilledFrame accepts floating window inside safeFrame")
check(main.isNonFilledFrame(rect(20, 31, 1260, 1389)),
      "isNonFilledFrame accepts half-width window inside safeFrame")
check(!main.isNonFilledFrame(rect(20, 31, 2520, 1389)),
      "isNonFilledFrame rejects full safeFrame")
check(!main.isNonFilledFrame(rect(20, 31, 2512, 1380)),
      "isNonFilledFrame rejects near-full safeFrame (< 60 pt smaller)")
check(!main.isNonFilledFrame(rect(0, 31, 1280, 1409)),
      "isNonFilledFrame rejects window violating safeFrame")

// Fallback unfillFrame when no preferred pre-Fill frame exists:
let imacFallback = main.unfillFrame(preferred: nil)
check(imacFallback == rect(373, 184, 1814, 1083),
      "iMac Pro nil fallback centers 1814x1083 inside safeFrame — got \(String(describing: imacFallback))")
check(imacFallback.map { main.isWithinSafeFrame($0, tolerance: 0) && main.adjustedFrame(for: $0) == nil } == true,
      "iMac Pro fallback unfillFrame is strictly safe and idempotent")

let laptopFallback = laptop.unfillFrame(preferred: nil)
check(laptopFallback == rect(204, 121, 945, 646),
      "MacBook nil fallback centers 945x646 inside safeFrame — got \(String(describing: laptopFallback))")

// Preferred same-display, cross-display, and stale oversized preferred:
let sameDisplayPref = rect(300, 120, 1400, 900)
check(main.unfillFrame(preferred: sameDisplayPref) == sameDisplayPref,
      "unfillFrame restores same-display preferred origin and size")

let crossDisplayPref = rect(593, 1500, 900, 650)
let crossResult = main.unfillFrame(preferred: crossDisplayPref)
check(crossResult == rect(830, 401, 900, 650),
      "unfillFrame centers cross-display preferred size inside target safeFrame — got \(String(describing: crossResult))")

let staleBigPref = rect(373, 184, 1814, 1083)
check(laptop.unfillFrame(preferred: staleBigPref) == rect(204, 121, 945, 646),
      "unfillFrame falls back to laptop ~72%x78% when cross-display preferred exceeds laptop safeFrame")

// Drag-away cursor centering + safeFrame clamping:
let dragCenterDrop = main.unfillFrame(preferred: nil, anchorOrigin: CGPoint(x: 20, y: 255), cursorX: 1280)
check(dragCenterDrop == rect(373, 255, 1814, 1083),
      "drag unfillFrame horizontally centers around cursorX and keeps anchorY — got \(String(describing: dragCenterDrop))")

let dragRightEdgeDrop = main.unfillFrame(preferred: nil, anchorOrigin: CGPoint(x: 1200, y: 500), cursorX: 2400)
check(dragRightEdgeDrop == rect(726, 337, 1814, 1083),
      "drag unfillFrame clamps cursor-centered origin strictly inside safeFrame — got \(String(describing: dragRightEdgeDrop))")
check(dragRightEdgeDrop.map { main.isWithinSafeFrame($0, tolerance: 0) } == true,
      "clamped drag unfillFrame lies strictly within safeFrame")

// Gesture A edge cases (titlebar drag-away from safeFrame):
let safeStart = rect(20, 31, 2520, 1389)
check(main.dragUnfillTarget(dragStart: safeStart,
                            afterDrag: rect(20, 50, 2520, 1389),
                            preferred: nil,
                            cursorX: 1280) == nil,
      "small drag jitter (< 32 pt) does NOT un-fill and still nudges back to safeFrame")
check(main.dragUnfillTarget(dragStart: safeStart,
                            afterDrag: rect(1280, 31, 1280, 1409),
                            preferred: nil,
                            cursorX: 2559) == nil,
      "macOS edge-tile half-snap (size changed) does NOT un-fill")
check(main.dragUnfillTarget(dragStart: safeStart,
                            afterDrag: rect(20, 31, 1600, 1000),
                            preferred: nil,
                            cursorX: 1600) == nil,
      "manual corner resize (size changed) does NOT un-fill")
let dragAway = main.dragUnfillTarget(dragStart: safeStart,
                                     afterDrag: rect(20, 255, 2520, 1389),
                                     preferred: nil,
                                     cursorX: 1280)
check(dragAway == rect(373, 255, 1814, 1083),
      "dragging filled Safari titlebar down >= 32 pt un-fills cleanly — got \(String(describing: dragAway))")
check(main.dragUnfillTarget(dragStart: rect(20, 31, 1260, 1389),
                            afterDrag: rect(20, 255, 1260, 1389),
                            preferred: nil,
                            cursorX: 650) == nil,
      "dragging a half-tile window does NOT trigger filled un-fill")

// Gesture B edge cases (double-click titlebar / Fill toggle-off):
let sysFill = rect(0, 31, 2560, 1409)
check(main.fillToggleUnfillTarget(current: sysFill,
                                  safeSettledFor: 2.0,
                                  sinceLastClamp: 0.47,
                                  preferred: nil) == nil,
      "0.47 s post-clamp Fill animation bounce does NOT toggle-off")
check(main.fillToggleUnfillTarget(current: sysFill,
                                  safeSettledFor: 0.8,
                                  sinceLastClamp: 5.0,
                                  preferred: nil) == nil,
      "window settled < 1.2 s at safeFrame does NOT toggle-off")
let toggleOff = main.fillToggleUnfillTarget(current: sysFill,
                                            safeSettledFor: 2.5,
                                            sinceLastClamp: 5.0,
                                            preferred: sameDisplayPref)
check(toggleOff == sameDisplayPref,
      "quiet >= 1.2 s at safeFrame + Fill toggle restores preferred frame — got \(String(describing: toggleOff))")
check(main.fillToggleUnfillTarget(current: rect(0, 31, 1280, 1409),
                                  safeSettledFor: 5.0,
                                  sinceLastClamp: 5.0,
                                  preferred: sameDisplayPref) == nil,
      "half-tile from safeFrame does NOT trigger Fill toggle-off")
// Subsequent Fill on an unfilled window (safeSettledFor == 0) re-fills cleanly to safeFrame:
check(main.fillToggleUnfillTarget(current: sysFill,
                                  safeSettledFor: 0,
                                  sinceLastClamp: 5.0,
                                  preferred: sameDisplayPref) == nil
      && main.adjustedFrame(for: sysFill) == safeStart,
      "subsequent Fill on an unfilled window re-fills cleanly back to safeFrame")

// Post-unfill Fill-completion bounce guard (~0.47 s macOS WindowManager callback vs expired > 1.0 s re-fill):
let unfillTarget = rect(373, 184, 1814, 1083)
check(main.unfillBounceReassertTarget(current: sysFill,
                                      recentUnfillTarget: unfillTarget,
                                      sinceUnfill: 0.47) == unfillTarget,
      "0.47 s post-unfill macOS Fill completion bounce re-asserts un-fill target")
check(main.unfillBounceReassertTarget(current: rect(8, 39, 2544, 1393),
                                      recentUnfillTarget: unfillTarget,
                                      sinceUnfill: 0.99) == unfillTarget,
      "<= 1.0 s post-unfill 8 pt Fill bounce re-asserts un-fill target")
check(main.unfillBounceReassertTarget(current: sysFill,
                                      recentUnfillTarget: unfillTarget,
                                      sinceUnfill: 1.05) == nil,
      "expired (> 1.0 s) subsequent Fill returns nil so intentional re-Fill clamps to safeFrame")
check(main.unfillBounceReassertTarget(current: rect(0, 31, 1280, 1409),
                                      recentUnfillTarget: unfillTarget,
                                      sinceUnfill: 0.47) == nil,
      "half-tile during bounce guard window does NOT re-assert un-fill target")

// MARK: - Multi-display & small displays

let screens = [mainAX, builtInAX]
check(WindowMarginPlan.screen(containing: rect(500, 31, 1200, 1600), screens: screens) == mainAX,
      "window mostly on main picks main screen")
check(WindowMarginPlan.screen(containing: rect(500, 1000, 1200, 1000), screens: screens) == builtInAX,
      "window mostly on built-in picks built-in screen")
check(WindowMarginPlan.screen(containing: rect(0, 0, 10, 10), screens: []) == nil,
      "no screens means no target screen")

let smallPlan = WindowMarginPlan(visibleFrame: rect(0, 24, 300, 200))
check(smallPlan.safeFrame == nil, "tiny display has no safe frame")
check(!smallPlan.shouldAdjust(rect(0, 24, 300, 200)), "tiny display never adjusts")

// MARK: - Idempotency & containment sweep

let sampleXs: [CGFloat] = [-120, 0, 8, 12, 19, 20, 300, 676, 900]
let sampleYs: [CGFloat] = [10, 30, 38, 120, 300, 454]
let sampleWs: [CGFloat] = [250, 664, 676, 900, 1328, 1352, 1500]
let sampleHs: [CGFloat] = [250, 424, 636, 829, 848, 950]
for x in sampleXs {
    for y in sampleYs {
        for w in sampleWs {
            for h in sampleHs {
                let win = rect(x, y, w, h)
                if let adj = laptop.adjustedFrame(for: win) {
                    if !laptop.isWithinSafeFrame(adj, tolerance: 0) {
                        check(false, "adjusted frame \(adj) for \(win) must lie strictly inside safeFrame")
                    }
                    if laptop.adjustedFrame(for: adj) != nil {
                        check(false, "adjustedFrame must be idempotent for \(win) -> \(adj)")
                    }
                } else {
                    if !laptop.isWithinSafeFrame(win) {
                        check(false, "violating window \(win) returned nil adjustment")
                    }
                }
            }
        }
    }
}
check(true, "idempotency & containment sweep across \(sampleXs.count * sampleYs.count * sampleWs.count * sampleHs.count) window geometries")

// MARK: - Full-screen display & video detection

let builtInDisplay = FullscreenDisplayDetector.DisplaySnapshot(
    key: "builtin",
    screenFrameAX: rect(0, 0, 1352, 878),
    visibleFrameAX: rect(0, 30, 1352, 848)
)
let externalDisplay = FullscreenDisplayDetector.DisplaySnapshot(
    key: "external",
    screenFrameAX: rect(1352, 0, 2560, 1440),
    visibleFrameAX: rect(1352, 31, 2560, 1409)
)
let autoHideDisplay = FullscreenDisplayDetector.DisplaySnapshot(
    key: "autohide",
    screenFrameAX: rect(0, 0, 1352, 878),
    visibleFrameAX: rect(0, 0, 1352, 878)
)
let builtInBar = rect(0, 0, 1352, 29)
let externalBar = rect(1352, 0, 2560, 31)

func win(_ id: CGWindowID, owner: String = "Safari", pid: pid_t = 500,
         layer: Int = 0, alpha: Double = 1.0, bounds: CGRect) -> FullscreenDisplayDetector.WindowSnapshot {
    FullscreenDisplayDetector.WindowSnapshot(
        windowID: id, ownerPID: pid, ownerName: owner, layer: layer, alpha: alpha, boundsAX: bounds
    )
}

// 1. Normal Desktop Space with a Filled window is NOT fullscreen (must still clamp).
var axCalls = 0
let normalFill = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(1, owner: "Safari", bounds: rect(0, 30, 1352, 848))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { _, _ in
        axCalls += 1
        return .init(isAXFullScreen: false, hasStandardChrome: true)
    }
)
check(normalFill.isEmpty, "normal desktop Filled window is NOT treated as fullscreen")
check(axCalls == 1, "AX probe runs on full-height fill candidate")

// 1b. Clamped desktop window (already at 20 pt margins) performs ZERO AX probes.
axCalls = 0
let clampedDesktop = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(1, owner: "Safari", bounds: rect(20, 30, 1312, 828))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { _, _ in
        axCalls += 1
        return .init(isAXFullScreen: false, hasStandardChrome: true)
    }
)
check(clampedDesktop.isEmpty, "clamped desktop window is NOT fullscreen")
check(axCalls == 0, "clamped desktop windows incur zero AX probe overhead (got \(axCalls))")

// 2. Borderless full-screen HTML5 video (AXFullScreen == false, layer == 0, covering screen.frame).
let borderlessVideo = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(2, owner: "Google Chrome", bounds: rect(0, 0, 1352, 878))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { _, _ in .init(isAXFullScreen: false, hasStandardChrome: true) }
)
check(borderlessVideo == ["builtin"], "borderless full-screen HTML5 video turns off margin guard")

// 3. Elevated-layer full-screen video / Keynote / game (layer > 0 covering screen or below-notch visibleFrame).
let elevatedBelowNotch = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(3, owner: "IINA", layer: 3, bounds: rect(0, 30, 1352, 848))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false
)
check(elevatedBelowNotch == ["builtin"], "elevated-layer below-notch fullscreen player marks display fullscreen")

let keynotePresentation = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(4, owner: "Keynote", layer: 1000, bounds: rect(0, 0, 1352, 878))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false
)
check(keynotePresentation == ["builtin"], "Keynote screenSaver-level presentation marks display fullscreen")

// 3b. Translucent dimmer overlay (alpha 0.35) does NOT falsely trigger fullscreen.
let dimmerOverlay = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(5, owner: "HazeOver", layer: 3, alpha: 0.35, bounds: rect(0, 0, 1352, 878))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false
)
check(dimmerOverlay.isEmpty, "translucent screen dimmer overlay does NOT disable window margins")

// 3c. jump hour's own DisplayFrameWindow (layer == 1, covering visibleFrame) is ignored even from clock-helper!
let ownFrameFromHelper = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(6, owner: "jump hour", pid: 999, layer: 1, bounds: rect(0, 30, 1352, 848))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    ownPID: 888
)
check(ownFrameFromHelper.isEmpty, "jump hour's own DisplayFrameWindow never self-triggers fullscreen in clock-helper")

// 4. Native Full-Screen Space with menu bar hidden (below-notch video at visibleFrame).
let nativeFSNoBar = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(7, owner: "Safari", bounds: rect(0, 30, 1352, 848))],
    menubarRects: [],
    autoHidesMenuBar: false
)
check(nativeFSNoBar == ["builtin"], "native full-screen Space without Menubar window disables margin guard")

// 5. Native Full-Screen Space while hovering cursor at top edge (Menubar reappears, AXFullScreen == true).
let nativeFSHoverBar = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [
        win(8, owner: "Safari", bounds: rect(0, 30, 1352, 848)),
        win(9, owner: "Safari", bounds: rect(400, 200, 500, 300)),
    ],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { w, _ in
        w.windowID == 8
            ? .init(isAXFullScreen: true, hasStandardChrome: true)
            : .init(isAXFullScreen: false, hasStandardChrome: true)
    }
)
check(nativeFSHoverBar == ["builtin"], "native FS Space stays disabled when hovering menu bar (AXFullScreen == true)")

// 5b. Native Full-Screen Split View (two half-width windows, one reports AXFullScreen == true).
let splitViewFS = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [
        win(10, owner: "Safari", bounds: rect(0, 30, 676, 848)),
        win(11, owner: "Notes", bounds: rect(676, 30, 676, 848)),
    ],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { w, _ in
        w.windowID == 10
            ? .init(isAXFullScreen: true, hasStandardChrome: true)
            : .init(isAXFullScreen: false, hasStandardChrome: true)
    }
)
check(splitViewFS == ["builtin"], "Full-Screen Split View disables margin guard on the whole display")

// 5b-2. Live Split View divider regression (Safari + Antigravity with 13x878 divider & persistent menu bar):
// Must detect Split View purely from CGWindowList with ZERO AX IPC probes (never hammering Electron/Safari).
axCalls = 0
let splitViewDividerOnly = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [
        win(40, owner: "Safari", bounds: rect(0, 29, 670, 849)),
        win(41, owner: "Antigravity", bounds: rect(682, 29, 670, 849)),
        win(42, owner: "Safari", bounds: rect(574, 0, 13, 878)),
    ],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { _, _ in
        axCalls += 1
        return .init(isAXFullScreen: false, hasStandardChrome: true)
    }
)
check(splitViewDividerOnly == ["builtin"], "Split View divider window detects fullscreen without AX IPC")
check(axCalls == 0, "Split View divider detection incurs zero AX probes (got \(axCalls))")

// 5b-3. Wallpaper-based Space detection (zero hidden NSWindow anchor):
// On Desktop Space, WindowManager/Wallpaper covers the display; on Native Full-Screen/Split View it disappears.
let desktopWallpaper = FullscreenDisplayDetector.nonDesktopDisplayKeys(
    displays: [builtInDisplay, externalDisplay],
    onScreenWallpaperRects: [builtInDisplay.screenFrameAX, externalDisplay.screenFrameAX],
    knownWallpaperDisplayRects: [builtInDisplay.screenFrameAX, externalDisplay.screenFrameAX]
)
check(desktopWallpaper.isEmpty, "displays with on-screen Wallpaper windows are Desktop Spaces")

let fullscreenMissingWallpaper = FullscreenDisplayDetector.nonDesktopDisplayKeys(
    displays: [builtInDisplay, externalDisplay],
    onScreenWallpaperRects: [externalDisplay.screenFrameAX],
    knownWallpaperDisplayRects: [builtInDisplay.screenFrameAX, externalDisplay.screenFrameAX]
)
check(fullscreenMissingWallpaper == ["builtin"], "display missing its known Wallpaper window is a Full-Screen Space")

let unknownOSWallpaper = FullscreenDisplayDetector.nonDesktopDisplayKeys(
    displays: [builtInDisplay],
    onScreenWallpaperRects: [],
    knownWallpaperDisplayRects: []
)
check(unknownOSWallpaper.isEmpty, "absent known wallpaper windows never causes false fullscreen")

check(FullscreenDisplayDetector.isDesktopWallpaperWindow(ownerName: "WindowManager", windowName: "Wallpaper", layer: -2147483624),
      "recognizes macOS 26/27 WindowManager Wallpaper")
check(FullscreenDisplayDetector.isDesktopWallpaperWindow(ownerName: "Dock", windowName: "Desktop Picture - 1", layer: -2147483623),
      "recognizes macOS 14/15 Dock Desktop Picture")
check(!FullscreenDisplayDetector.isDesktopWallpaperWindow(ownerName: "Wallpaper", windowName: "Offscreen Wallpaper Window", layer: -2147483625),
      "ignores Offscreen Wallpaper Window")
check(!FullscreenDisplayDetector.isDesktopWallpaperWindow(ownerName: "Window Server", windowName: "Display 1 Backstop", layer: -2147483626),
      "ignores Display Backstop window")

// 5b-4. Mission Control (WindowManager ExposeShieldWindow) suspends clamping with zero AX IPC.
axCalls = 0
let missionControl = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(43, owner: "Safari", bounds: rect(57, 362, 193, 244))],
    menubarRects: [builtInBar],
    exposeRects: [builtInDisplay.screenFrameAX],
    autoHidesMenuBar: false,
    axProbe: { _, _ in
        axCalls += 1
        return .init(isAXFullScreen: false, hasStandardChrome: true)
    }
)
check(missionControl == ["builtin"], "Mission Control ExposeShieldWindow suspends clamping on display")
check(axCalls == 0, "Mission Control detection incurs zero AX probes (got \(axCalls))")

// 5c. Never-hide menu bar (`AutoHideMenuBarOption = 2`): Menubar stays visible AND window sits
// below persistent menu bar + titlebar (y = 58, height = 820) — caught by Signal 0 (Desktop-Space
// anchor) AND by Signal 4 (relaxed below-titlebar AX candidate).
let neverHideAnchorFS = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay, externalDisplay],
    windows: [
        win(30, owner: "Fastmail", bounds: rect(0, 58, 1352, 820)),
        win(31, owner: "Finder", bounds: rect(1352, 31, 2560, 1409)),
    ],
    menubarRects: [builtInBar, externalBar],
    autoHidesMenuBar: false,
    nonDesktopDisplayKeys: ["builtin"],
    axProbe: { _, _ in .init(isAXFullScreen: false, hasStandardChrome: true) }
)
check(neverHideAnchorFS == ["builtin"],
      "Desktop-Space anchor detects native FS even with AutoHideMenuBarOption=2 while leaving external managed")

let belowTitlebarAXFS = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(32, owner: "Fastmail", bounds: rect(0, 58, 1352, 820))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false,
    axProbe: { _, _ in .init(isAXFullScreen: true, hasStandardChrome: true) }
)
check(belowTitlebarAXFS == ["builtin"],
      "below-titlebar native fullscreen window (y=58, h=820) still qualifies as AXFullScreen candidate")

// 6. Auto-hidden menu bar (barHeight == 0): normal Filled window vs borderless video vs AXFullScreen.
let autoHideNormalFill = FullscreenDisplayDetector.detect(
    displays: [autoHideDisplay],
    windows: [win(12, owner: "Safari", bounds: rect(0, 0, 1352, 878))],
    menubarRects: [],
    autoHidesMenuBar: true,
    axProbe: { _, _ in .init(isAXFullScreen: false, hasStandardChrome: true) }
)
check(autoHideNormalFill.isEmpty, "auto-hidden bar: normal titled Filled window is NOT fullscreen")

let autoHideBorderlessVideo = FullscreenDisplayDetector.detect(
    displays: [autoHideDisplay],
    windows: [win(13, owner: "Firefox", bounds: rect(0, 0, 1352, 878))],
    menubarRects: [],
    autoHidesMenuBar: true,
    axProbe: { _, _ in .init(isAXFullScreen: false, hasStandardChrome: false) }
)
check(autoHideBorderlessVideo == ["autohide"], "auto-hidden bar: borderless fullscreen video IS fullscreen")

let autoHideNativeFS = FullscreenDisplayDetector.detect(
    displays: [autoHideDisplay],
    windows: [win(14, owner: "QuickTime Player", bounds: rect(0, 0, 1352, 878))],
    menubarRects: [],
    autoHidesMenuBar: true,
    axProbe: { _, _ in .init(isAXFullScreen: true, hasStandardChrome: true) }
)
check(autoHideNativeFS == ["autohide"], "auto-hidden bar: AXFullScreen window IS fullscreen")

// 7. Multi-display isolation: external playing fullscreen video leaves built-in managed.
let multiDisplayFS = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay, externalDisplay],
    windows: [
        win(15, owner: "Antigravity", bounds: rect(0, 30, 1352, 848)),
        win(16, owner: "Google Chrome", bounds: rect(1352, 0, 2560, 1440)),
    ],
    menubarRects: [builtInBar, externalBar],
    autoHidesMenuBar: false,
    axProbe: { _, _ in .init(isAXFullScreen: false, hasStandardChrome: true) }
)
check(multiDisplayFS == ["external"], "multi-display: fullscreen video on external leaves built-in active (got \(multiDisplayFS))")

// 8. Small floating PiP video window does NOT trigger fullscreen.
let pipVideo = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [win(17, owner: "Safari", layer: 3, bounds: rect(900, 600, 420, 240))],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false
)
check(pipVideo.isEmpty, "small floating PiP video does NOT disable window margins")

// 9. System windows never falsely trigger fullscreen.
let systemWindows = FullscreenDisplayDetector.detect(
    displays: [builtInDisplay],
    windows: [
        win(18, owner: "WindowManager", layer: 0, bounds: rect(0, 0, 1352, 878)),
        win(19, owner: "Dock", layer: 20, bounds: rect(0, 0, 1352, 878)),
        win(20, owner: "NotificationCenter", layer: 23, bounds: rect(0, 0, 1352, 878)),
        win(21, owner: "Notification Center", layer: 23, bounds: rect(0, 0, 1352, 878)),
        win(22, owner: "Siri", layer: 23, bounds: rect(0, 0, 1352, 878)),
        win(23, owner: "Screenshot", layer: 1000, bounds: rect(0, 0, 1352, 878)),
        win(24, owner: "Finder", layer: -2147483603, bounds: rect(0, 0, 1352, 878)),
    ],
    menubarRects: [builtInBar],
    autoHidesMenuBar: false
)
check(systemWindows.isEmpty, "system windows never trigger false fullscreen")

// 10. FullscreenExitGrace: holds 0.35s settle period on exit, then re-enables cleanly.
var grace = FullscreenExitGrace()
check(grace.update(fullscreenKeys: ["builtin"], now: 10.0) == ["builtin"],
      "grace suppresses while display is actively fullscreen")
check(grace.update(fullscreenKeys: [], now: 10.50) == ["builtin"],
      "grace keeps suppressing immediately after exit")
check(grace.update(fullscreenKeys: [], now: 10.75) == ["builtin"],
      "grace still suppresses 0.25s after exit")
check(grace.update(fullscreenKeys: [], now: 10.86).isEmpty,
      "grace expires cleanly after 0.35s settle period")
check(grace.update(fullscreenKeys: ["builtin"], now: 11.0) == ["builtin"],
      "re-entering fullscreen suppresses immediately")
_ = grace.update(fullscreenKeys: [], now: 11.1)
check(grace.update(fullscreenKeys: ["builtin"], now: 11.2) == ["builtin"],
      "re-entering during grace keeps display suppressed")

// 11. Screen Sharing Virtual Display portrait (.bottomOnly) and landscape (.none) margin plans.
let virtualPortraitAX = rect(0, 31, 540, 967)
let virtualPortraitPlan = WindowMarginPlan(visibleFrame: virtualPortraitAX, policy: .bottomOnly)
check(virtualPortraitPlan.safeFrame == rect(0, 31, 540, 947),
      "portrait virtual display safeFrame keeps full 540 pt width and 20 pt bottom margin")
check(virtualPortraitPlan.adjustedFrame(for: rect(0, 31, 540, 967)) == rect(0, 31, 540, 947),
      "portrait virtual display trims only bottom of full-width window, leaving sides edge-to-edge")
check(virtualPortraitPlan.adjustedFrame(for: rect(0, 31, 540, 947)) == nil,
      "full-width portrait window with 20 pt bottom margin is already satisfied")
check(virtualPortraitPlan.adjustedFrame(for: rect(0, 331, 500, 667)) == rect(0, 331, 500, 647),
      "bottom-snapped flush-left window trims bottom 20 pt without adding left margin")
check(virtualPortraitPlan.adjustedFrame(for: rect(20, 331, 500, 667)) == rect(20, 311, 500, 667),
      "floating window nudges up 20 pt without adding horizontal margin")

let virtualLandscapePlan = WindowMarginPlan(visibleFrame: rect(0, 31, 998, 509), policy: .none)
check(virtualLandscapePlan.safeFrame == nil,
      "landscape virtual display disables margin safeFrame completely")
check(virtualLandscapePlan.adjustedFrame(for: rect(0, 31, 998, 509)) == nil,
      "landscape virtual display never clamps windows")

print("\(checked - failed)/\(checked) window-margin checks passed")
if failed > 0 {
    exit(1)
}

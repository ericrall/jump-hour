import CoreGraphics
import Foundation

/// Pure, deterministic per-window state machine driving `WindowMarginGuard`.
///
/// Consolidates all window motion, gesture, verification, and resistance state into a single
/// `WindowRecord` per `CGWindowID` with zero AppKit or Accessibility dependencies so every
/// transition and real-world regression trace is exhaustively unit-testable.
///
/// Hard invariants enforced structurally:
/// 1. Neither mouse clicks (`mouseDown`/`mouseUp`) nor app activation (`appActivated`) EVER reset
///    a `.resisted` window. A `.resisted(frame:displayKey:)` window stays completely untouched
///    until its OWN observed bounds change by `> 2 pt` or display/space geometry changes.
/// 2. Zero synthetic menu clicks (`Return to Previous Size` / `Zoom` / `Center`) — pure AX
///    geometry commands only.
/// 3. Zero blocking waits — every settle and post-write verification advances across non-blocking
///    ticks via `step(...)` + `reportExecution(...)`.
struct WindowMarginStateMachine {
    // MARK: - Tuning constants

    /// Quiet ticks (~300 ms at 75 ms tick) required after multi-frame motion or a drop near a
    /// macOS edge-tiling hotzone so `WindowManager` spring animations complete before clamping.
    static let animatedSettleTicks = 4

    /// Quiet ticks (~150 ms at 75 ms tick) required for interior non-edge window placements.
    static let interiorSettleTicks = 2

    /// Bounds delta above which a window is considered to have moved during `.animating`.
    static let motionEpsilon: CGFloat = 0.25

    /// Bounds delta above which a `.resisted` window wakes up to be re-evaluated.
    static let resistWakeTolerance: CGFloat = 2.0

    /// Lifetime of a post-drag snapshot while waiting for a dragged window to finish settling.
    static let dragSnapshotExpiry: TimeInterval = 1.5

    /// Maximum verification window for a single non-blocking AX stage before advancing.
    static let verifyTimeout: TimeInterval = 0.25

    /// Number of stable ticks during `.verifying` required to conclude an AX write has finished
    /// settling (before waiting out the full `verifyTimeout`).
    static let verifyStableTicks = 2

    /// Vertical nudge clearly outside macOS's 12 pt top-snap band during Stage 2 deep unpin.
    static let deepUnpinTopOffset: CGFloat = 48

    /// Height drop clearly outside macOS's 20 pt bottom-snap band during Stage 2 deep unpin.
    static let deepUnpinHeightDrop: CGFloat = 120

    /// Temporary width inset during Stage 2 deep unpin when width was already unchanged.
    static let deepUnpinWidthDrop: CGFloat = 24

    // MARK: - Inputs & Commands

    struct ObservedWindow: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let bounds: CGRect
        let displayKey: String
    }

    enum UnfillKind: Equatable {
        case drag
        case toggle
        case bounce

        var logLabel: String {
            switch self {
            case .drag: return "unfill-drag"
            case .toggle: return "unfill-toggle"
            case .bounce: return "unfill-bounce"
            }
        }
    }

    enum GuardCommandKind: Equatable {
        /// Pure origin move (window size already fits target).
        case nudge(target: CGRect)
        /// Direct frame apply (`Position -> Size -> Position` if freshly system-tiled with x delta,
        /// else `Size -> Position -> Size -> Position`).
        case applyFrame(target: CGRect, preferPositionFirst: Bool, stageLabel: String)
        /// Pure-AX deep unpin prepare: shifts `y` off top-snap band and shrinks `height` off
        /// bottom-snap band before restoring `finalTarget` on a subsequent tick.
        case deepUnpinPrepare(prepareTarget: CGRect, finalTarget: CGRect)
        /// Proportional width scaling for aspect-ratio-locked windows (e.g. Device Hub bezel).
        case aspectScale(scaledTarget: CGRect, originalTarget: CGRect, stageLabel: String)
        /// Explicit un-fill apply (`unfill-drag`, `unfill-toggle`, `unfill-bounce`) verifying
        /// `matchesTarget(actual, target:)`.
        case unfillApply(target: CGRect, intent: UnfillKind, stageLabel: String)
        /// Pure-AX deep unpin prepare for an un-fill whose Stage 1 stayed height-pinned.
        case unfillDeepPrepare(prepareTarget: CGRect, finalTarget: CGRect, intent: UnfillKind)
        /// Final non-destructive origin clamp inside `visibleFrame` (never off-screen) before
        /// parking in `.resisted`.
        case nudgeFallback(target: CGRect)

        var logLabel: String {
            switch self {
            case .nudge: return "nudge"
            case .applyFrame(_, _, let label): return label
            case .deepUnpinPrepare: return "deep-unpin(prepare)"
            case .aspectScale(_, _, let label): return label
            case .unfillApply(_, let intent, let label): return "\(intent.logLabel)(\(label))"
            case .unfillDeepPrepare(_, _, let intent): return "\(intent.logLabel)(deep-prepare)"
            case .nudgeFallback: return "fallback-nudge"
            }
        }
    }

    struct GuardCommand: Equatable {
        let windowID: CGWindowID
        let pid: pid_t
        let observedBounds: CGRect
        let displayKey: String
        let kind: GuardCommandKind
    }

    enum SkipReason: Equatable {
        case alreadySatisfied
        case notStandardOrUnavailable
        case nonResizable
        case notFrontmostForToggle
        case fullscreenProtected
    }

    enum ExecutionReport: Equatable {
        case issued(target: CGRect, canMove: Bool, canResize: Bool, immediateFrame: CGRect?)
        case skipped(reason: SkipReason, liveFrame: CGRect?)
    }

    // MARK: - Per-Window State

    struct DisplayFrameRecord: Equatable {
        let frame: CGRect
        let displayKey: String
    }

    struct DragStartCandidate: Equatable {
        let frame: CGRect
        let displayKey: String
        let wasFilledToSafe: Bool
    }

    struct DragReleaseRecord: Equatable {
        let startFrame: CGRect
        let startDisplayKey: String
        let dropCursorX: CGFloat?
        let releasedAt: TimeInterval
    }

    struct SafeSettledRecord: Equatable {
        let displayKey: String
        let since: TimeInterval
    }

    struct RecentUnfillRecord: Equatable {
        let target: CGRect
        let displayKey: String
        let at: TimeInterval
    }

    enum ActiveOp: Equatable {
        case clamp(target: CGRect)
        case unfill(target: CGRect, intent: UnfillKind)
    }

    enum VerifyStage: Equatable {
        case nudge
        case direct
        case deepUnpinPrepare(prepareTarget: CGRect)
        case deepUnpinRestore
        case aspectScale(scaledTarget: CGRect, beforeHeight: CGFloat)
        case aspectRestore(fallbackScaled: CGRect)
        case aspectFinal
        case aspectTighten
        case aspectRevert
        case unfillDirect
        case unfillDeepPrepare(prepareTarget: CGRect)
        case unfillDeepRestore
    }

    enum Phase: Equatable {
        case settled(frame: CGRect, displayKey: String, since: TimeInterval)
        case animating(lastFrame: CGRect, stableTicks: Int, sawMotion: Bool, nearHotzone: Bool)
        case verifying(op: ActiveOp,
                       stage: VerifyStage,
                       issuedAt: TimeInterval,
                       deadline: TimeInterval,
                       lastFrame: CGRect,
                       stableTicks: Int,
                       canMove: Bool,
                       canResize: Bool)
        case resisted(frame: CGRect, displayKey: String)
    }

    struct WindowRecord: Equatable {
        var pid: pid_t
        var phase: Phase
        var lastObserved: DisplayFrameRecord
        var wasFilledAtLastObserved: Bool
        var lastNonFilled: DisplayFrameRecord?
        var activeDragStart: DragStartCandidate?
        var dragStart: DragReleaseRecord?
        var safeSettled: SafeSettledRecord?
        var lastClampToSafeAt: TimeInterval?
        var recentUnfill: RecentUnfillRecord?
    }

    // MARK: - Storage

    private(set) var records: [CGWindowID: WindowRecord] = [:]
    private(set) var isMouseDown: Bool = false

    init() {}

    // MARK: - External Events

    mutating func resetAll() {
        records.removeAll()
        isMouseDown = false
    }

    /// Mouse button pressed. Captures drag-start candidates from last observed mouse-up bounds,
    /// cancels any in-flight `.verifying` (never fight the user!) and `recentUnfill` bounce guard,
    /// and **NEVER** clears `.resisted`.
    mutating func mouseDown(at uptime: TimeInterval) {
        _ = uptime
        guard !isMouseDown else { return }
        isMouseDown = true
        for id in records.keys {
            guard var rec = records[id] else { continue }
            rec.recentUnfill = nil
            rec.dragStart = nil
            rec.activeDragStart = DragStartCandidate(
                frame: rec.lastObserved.frame,
                displayKey: rec.lastObserved.displayKey,
                wasFilledToSafe: rec.wasFilledAtLastObserved
            )
            // Cancel any in-flight verification so we never advance a stage while the user drags.
            // Crucially, NEVER disturb `.resisted` or `.settled`!
            if case .verifying = rec.phase {
                rec.phase = .animating(
                    lastFrame: rec.lastObserved.frame,
                    stableTicks: 0,
                    sawMotion: true,
                    nearHotzone: false
                )
            }
            records[id] = rec
        }
    }

    /// Mouse button released. Promotes `activeDragStart` into `dragStart` ONLY for windows that
    /// were filled to `safeFrame` when the drag began. **NEVER** clears `.resisted`.
    mutating func mouseUp(cursorX: CGFloat?, at uptime: TimeInterval) {
        guard isMouseDown else { return }
        isMouseDown = false
        for id in records.keys {
            guard var rec = records[id] else { continue }
            if let candidate = rec.activeDragStart, candidate.wasFilledToSafe {
                rec.dragStart = DragReleaseRecord(
                    startFrame: candidate.frame,
                    startDisplayKey: candidate.displayKey,
                    dropCursorX: cursorX,
                    releasedAt: uptime
                )
            } else {
                rec.dragStart = nil
            }
            rec.activeDragStart = nil
            // Do NOT clear `.resisted` or `.settled` — a click inside a window must be a complete
            // no-op unless that window's own bounds actually changed.
            records[id] = rec
        }
    }

    /// App activation notification. Does **not** clear `.resisted` (pure-AX writes are not
    /// frontmost-dependent and synthetic menu pressing does not exist).
    mutating func appActivated(pid: pid_t) {
        _ = pid
    }

    /// Display geometry, space, or wake transition: resets transient phases and `.resisted` since
    /// screen `safeFrame` geometry may have changed, while keeping `lastNonFilled` intact.
    mutating func displayOrSpaceChanged() {
        for id in records.keys {
            guard var rec = records[id] else { continue }
            rec.dragStart = nil
            rec.activeDragStart = nil
            rec.safeSettled = nil
            rec.lastClampToSafeAt = nil
            rec.recentUnfill = nil
            rec.phase = .animating(
                lastFrame: rec.lastObserved.frame,
                stableTicks: 0,
                sawMotion: false,
                nearHotzone: false
            )
            records[id] = rec
        }
    }

    /// Fullscreen display set changed: clears transient verification, quiet-safe dwell, and
    /// `.resisted` ONLY on affected displays without disturbing `lastNonFilled`.
    mutating func fullscreenDisplaysChanged(changedDisplayKeys: Set<String>) {
        guard !changedDisplayKeys.isEmpty else { return }
        for id in records.keys {
            guard var rec = records[id] else { continue }
            let onAffectedDisplay = changedDisplayKeys.contains(rec.lastObserved.displayKey)
                || rec.safeSettled.map { changedDisplayKeys.contains($0.displayKey) } == true
                || rec.recentUnfill.map { changedDisplayKeys.contains($0.displayKey) } == true
            guard onAffectedDisplay else { continue }
            rec.safeSettled = nil
            rec.recentUnfill = nil
            rec.dragStart = nil
            if case .verifying = rec.phase {
                rec.phase = .animating(lastFrame: rec.lastObserved.frame,
                                       stableTicks: 0,
                                       sawMotion: false,
                                       nearHotzone: false)
            } else if case .resisted(_, let key) = rec.phase, changedDisplayKeys.contains(key) {
                rec.phase = .animating(lastFrame: rec.lastObserved.frame,
                                       stableTicks: 0,
                                       sawMotion: false,
                                       nearHotzone: false)
            }
            records[id] = rec
        }
    }

    // MARK: - Main Tick

    /// Advances all window state machines by one non-blocking tick and returns typed AX commands to
    /// execute immediately (zero `Thread.sleep`).
    mutating func step(windows: [ObservedWindow],
                       plans: [String: WindowMarginPlan],
                       suppressedDisplays: Set<String>,
                       frontmostPID: pid_t?,
                       uptime: TimeInterval) -> [GuardCommand] {
        guard !isMouseDown else { return [] }

        var commands: [GuardCommand] = []
        var seenIDs = Set<CGWindowID>()

        for win in windows {
            seenIDs.insert(win.id)
            guard let plan = plans[win.displayKey] else { continue }

            let isSuppressed = suppressedDisplays.contains(win.displayKey) || plan.safeFrame == nil
            if isSuppressed {
                if var existing = records[win.id] {
                    existing.pid = win.pid
                    existing.lastObserved = DisplayFrameRecord(frame: win.bounds, displayKey: win.displayKey)
                    existing.wasFilledAtLastObserved = false
                    existing.safeSettled = nil
                    existing.dragStart = nil
                    existing.recentUnfill = nil
                    existing.phase = .animating(lastFrame: win.bounds,
                                                stableTicks: 0,
                                                sawMotion: false,
                                                nearHotzone: false)
                    records[win.id] = existing
                }
                continue
            }

            let isFilledNow = plan.isFilledToSafeFrame(win.bounds)
            let observedRecord = DisplayFrameRecord(frame: win.bounds, displayKey: win.displayKey)

            guard var rec = records[win.id] else {
                // Brand new window: observe for settle ticks first (never touch mid-creation or
                // enter-fullscreen animations).
                let isWithinSafe = plan.adjustedFrame(for: win.bounds) == nil
                let initialPhase: Phase
                var safeSettled: SafeSettledRecord?
                var nonFilled: DisplayFrameRecord?
                if isWithinSafe {
                    initialPhase = .settled(frame: win.bounds, displayKey: win.displayKey, since: uptime)
                    if isFilledNow {
                        safeSettled = SafeSettledRecord(displayKey: win.displayKey, since: uptime)
                    } else if plan.isNonFilledFrame(win.bounds) {
                        nonFilled = observedRecord
                    }
                } else {
                    initialPhase = .animating(
                        lastFrame: win.bounds,
                        stableTicks: 0,
                        sawMotion: false,
                        nearHotzone: plan.isNearHotzoneEdge(win.bounds)
                    )
                }
                records[win.id] = WindowRecord(
                    pid: win.pid,
                    phase: initialPhase,
                    lastObserved: observedRecord,
                    wasFilledAtLastObserved: isFilledNow,
                    lastNonFilled: nonFilled,
                    activeDragStart: nil,
                    dragStart: nil,
                    safeSettled: safeSettled,
                    lastClampToSafeAt: nil,
                    recentUnfill: nil
                )
                continue
            }

            rec.pid = win.pid
            rec.lastObserved = observedRecord
            rec.wasFilledAtLastObserved = isFilledNow

            // Expire stale post-drag & bounce records cleanly.
            if let drag = rec.dragStart, (uptime - drag.releasedAt) > Self.dragSnapshotExpiry {
                rec.dragStart = nil
            }
            if let recent = rec.recentUnfill,
               (uptime - recent.at) > WindowMarginPlan.unfillBounceGuardInterval {
                rec.recentUnfill = nil
            }

            if let cmd = advanceRecord(&rec,
                                       window: win,
                                       plan: plan,
                                       frontmostPID: frontmostPID,
                                       uptime: uptime) {
                commands.append(cmd)
            }
            records[win.id] = rec
        }

        // Single-pass prune for vanished windows — zero state leaks.
        records = records.filter { seenIDs.contains($0.key) }
        return commands
    }

    // MARK: - Execution Reporting

    /// Records the immediate outcome of executing a `GuardCommand` (called right after AX writes,
    /// with zero `Thread.sleep`).
    mutating func reportExecution(windowID: CGWindowID,
                                  command: GuardCommand,
                                  report: ExecutionReport,
                                  plan: WindowMarginPlan,
                                  uptime: TimeInterval) {
        guard var rec = records[windowID] else { return }

        switch report {
        case .skipped(let reason, let liveFrame):
            let frame = liveFrame ?? command.observedBounds
            switch reason {
            case .alreadySatisfied:
                transitionToSettled(&rec, frame: frame, displayKey: command.displayKey, plan: plan, uptime: uptime)
            case .fullscreenProtected:
                rec.safeSettled = nil
                rec.recentUnfill = nil
                rec.phase = .animating(lastFrame: frame, stableTicks: 0, sawMotion: false, nearHotzone: false)
            case .notFrontmostForToggle:
                // Toggle-off was rejected because app wasn't frontmost; clear stale safeSettled and
                // re-evaluate as a normal clamp on the next settle.
                rec.safeSettled = nil
                rec.phase = .animating(lastFrame: frame, stableTicks: 0, sawMotion: false, nearHotzone: false)
            case .nonResizable, .notStandardOrUnavailable:
                rec.phase = .resisted(frame: frame, displayKey: command.displayKey)
            }

        case .issued(let target, let canMove, let canResize, let immediateFrame):
            let current = immediateFrame ?? command.observedBounds
            switch command.kind {
            case .nudge:
                if let imm = immediateFrame, plan.isWithinSafeFrame(imm, tolerance: WindowMarginPlan.satisfactionTolerance) {
                    markClampSuccess(&rec, target: target, actual: imm, displayKey: command.displayKey, plan: plan, uptime: uptime)
                } else {
                    rec.phase = .verifying(op: .clamp(target: target),
                                           stage: .nudge,
                                           issuedAt: uptime,
                                           deadline: uptime + Self.verifyTimeout,
                                           lastFrame: current,
                                           stableTicks: 0,
                                           canMove: canMove,
                                           canResize: canResize)
                }

            case .applyFrame(_, _, let stageLabel):
                let nextStage: VerifyStage
                switch stageLabel {
                case "deep-unpin(restore)":
                    nextStage = .deepUnpinRestore
                case "aspect-restore":
                    // Preserve fallbackScaled from current verifying stage if present.
                    if case .verifying(_, .aspectScale(let scaled, _), _, _, _, _, _, _) = rec.phase {
                        nextStage = .aspectRestore(fallbackScaled: scaled)
                    } else {
                        nextStage = .deepUnpinRestore
                    }
                case "aspect-revert":
                    nextStage = .aspectRevert
                default:
                    nextStage = .direct
                }

                if nextStage == .aspectRevert {
                    // Revert completed (we just restored width before parking); verify briefly or park.
                    rec.phase = .verifying(op: .clamp(target: target),
                                           stage: .aspectRevert,
                                           issuedAt: uptime,
                                           deadline: uptime + 0.15,
                                           lastFrame: current,
                                           stableTicks: 0,
                                           canMove: canMove,
                                           canResize: canResize)
                } else if let imm = immediateFrame,
                          plan.isWithinSafeFrame(imm, tolerance: WindowMarginPlan.satisfactionTolerance) {
                    markClampSuccess(&rec, target: target, actual: imm, displayKey: command.displayKey, plan: plan, uptime: uptime)
                } else {
                    rec.phase = .verifying(op: .clamp(target: target),
                                           stage: nextStage,
                                           issuedAt: uptime,
                                           deadline: uptime + Self.verifyTimeout,
                                           lastFrame: current,
                                           stableTicks: 0,
                                           canMove: canMove,
                                           canResize: canResize)
                }

            case .deepUnpinPrepare(let prepareTarget, let finalTarget):
                // Always verify at least one tick before restoring `finalTarget` so macOS/AppKit
                // commits the deep-unpin displacement asynchronously (zero Thread.sleep).
                rec.phase = .verifying(op: .clamp(target: finalTarget),
                                       stage: .deepUnpinPrepare(prepareTarget: prepareTarget),
                                       issuedAt: uptime,
                                       deadline: uptime + Self.verifyTimeout,
                                       lastFrame: current,
                                       stableTicks: 0,
                                       canMove: canMove,
                                       canResize: canResize)

            case .aspectScale(let scaledTarget, let originalTarget, let stageLabel):
                let isFinal = stageLabel == "aspect-final"
                let isTighten = stageLabel == "aspect-tighten"
                if let imm = immediateFrame,
                   plan.isWithinSafeFrame(imm, tolerance: WindowMarginPlan.satisfactionTolerance) {
                    if !isFinal && !isTighten,
                       let safe = plan.safeFrame,
                       originalTarget.width >= safe.width - 2 {
                        // Full-width Fill window: verify on next tick via `.aspectRestore` whether
                        // restoring full width stays safe.
                        rec.phase = .verifying(op: .clamp(target: originalTarget),
                                               stage: .aspectScale(scaledTarget: scaledTarget,
                                                                   beforeHeight: command.observedBounds.height),
                                               issuedAt: uptime,
                                               deadline: uptime + Self.verifyTimeout,
                                               lastFrame: imm,
                                               stableTicks: Self.verifyStableTicks,
                                               canMove: canMove,
                                               canResize: canResize)
                    } else {
                        markClampSuccess(&rec, target: scaledTarget, actual: imm, displayKey: command.displayKey, plan: plan, uptime: uptime)
                    }
                } else {
                    let stage: VerifyStage
                    if isFinal {
                        stage = .aspectFinal
                    } else if isTighten {
                        stage = .aspectTighten
                    } else {
                        stage = .aspectScale(scaledTarget: scaledTarget,
                                             beforeHeight: command.observedBounds.height)
                    }
                    rec.phase = .verifying(op: .clamp(target: originalTarget),
                                           stage: stage,
                                           issuedAt: uptime,
                                           deadline: uptime + Self.verifyTimeout,
                                           lastFrame: current,
                                           stableTicks: 0,
                                           canMove: canMove,
                                           canResize: canResize)
                }

            case .unfillApply(let restoreTarget, let intent, let stageLabel):
                let stage: VerifyStage = (stageLabel == "deep-restore") ? .unfillDeepRestore : .unfillDirect
                if let imm = immediateFrame, plan.matchesTarget(imm, target: restoreTarget) {
                    markUnfillSuccess(&rec, target: restoreTarget, actual: imm, intent: intent, displayKey: command.displayKey, plan: plan, uptime: uptime)
                } else {
                    rec.phase = .verifying(op: .unfill(target: restoreTarget, intent: intent),
                                           stage: stage,
                                           issuedAt: uptime,
                                           deadline: uptime + Self.verifyTimeout,
                                           lastFrame: current,
                                           stableTicks: 0,
                                           canMove: canMove,
                                           canResize: canResize)
                }

            case .unfillDeepPrepare(let prepareTarget, let finalTarget, let intent):
                rec.phase = .verifying(op: .unfill(target: finalTarget, intent: intent),
                                       stage: .unfillDeepPrepare(prepareTarget: prepareTarget),
                                       issuedAt: uptime,
                                       deadline: uptime + Self.verifyTimeout,
                                       lastFrame: current,
                                       stableTicks: 0,
                                       canMove: canMove,
                                       canResize: canResize)

            case .nudgeFallback(let nudgedTarget):
                let finalFrame = immediateFrame ?? nudgedTarget
                if plan.isWithinSafeFrame(finalFrame, tolerance: WindowMarginPlan.satisfactionTolerance) {
                    transitionToSettled(&rec, frame: finalFrame, displayKey: command.displayKey, plan: plan, uptime: uptime)
                } else {
                    rec.phase = .resisted(frame: finalFrame, displayKey: command.displayKey)
                }
            }
        }

        records[windowID] = rec
    }

    // MARK: - Per-Record Transition Logic

    private func advanceRecord(_ rec: inout WindowRecord,
                               window: ObservedWindow,
                               plan: WindowMarginPlan,
                               frontmostPID: pid_t?,
                               uptime: TimeInterval) -> GuardCommand? {
        switch rec.phase {
        case .resisted(let resistedFrame, let resistedDisplay):
            // HARD INVARIANT: never wake a `.resisted` window until ITS OWN bounds change > 2 pt
            // or it moves to another display.
            if window.displayKey == resistedDisplay,
               Self.rectRoughlyEqual(window.bounds, resistedFrame, tolerance: Self.resistWakeTolerance) {
                return nil
            }
            // Bounds actually changed: if already inside safeFrame, settle; else animate-settle.
            if plan.adjustedFrame(for: window.bounds) == nil {
                transitionToSettled(&rec, frame: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                return nil
            }
            rec.phase = .animating(
                lastFrame: window.bounds,
                stableTicks: 0,
                sawMotion: true,
                nearHotzone: plan.isNearHotzoneEdge(window.bounds)
            )
            return nil

        case .settled(let settledFrame, let settledDisplay, _):
            if window.displayKey == settledDisplay,
               Self.rectRoughlyEqual(window.bounds, settledFrame, tolerance: Self.motionEpsilon) {
                // Still quietly settled; consume any leftover post-click dragStart.
                rec.dragStart = nil
                if plan.isFilledToSafeFrame(window.bounds) {
                    if rec.safeSettled?.displayKey != window.displayKey {
                        rec.safeSettled = SafeSettledRecord(displayKey: window.displayKey, since: uptime)
                    }
                } else {
                    rec.safeSettled = nil
                    if plan.isNonFilledFrame(window.bounds) {
                        rec.lastNonFilled = DisplayFrameRecord(frame: window.bounds, displayKey: window.displayKey)
                    }
                }
                return nil
            }

            // Bounds moved away from settled frame!
            if plan.adjustedFrame(for: window.bounds) == nil {
                // Moved cleanly to another safe frame (e.g., manual drag/resize inside safeFrame).
                transitionToSettled(&rec, frame: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                return nil
            }

            // Entered a margin-violating frame (e.g., Fill, tile, or drag off-edge): preserve
            // `rec.safeSettled` and `rec.dragStart` while animating so Gesture A/B evaluate on settle.
            rec.phase = .animating(
                lastFrame: window.bounds,
                stableTicks: 0,
                sawMotion: true,
                nearHotzone: plan.isNearHotzoneEdge(window.bounds)
            )
            return nil

        case .animating(let lastFrame, let stableTicks, let sawMotion, let nearHotzone):
            let boundsChanged = !Self.rectRoughlyEqual(window.bounds, lastFrame, tolerance: Self.motionEpsilon)
            let hotzone = nearHotzone || plan.isNearHotzoneEdge(window.bounds)

            if plan.adjustedFrame(for: window.bounds) == nil {
                // Landed cleanly inside safeFrame!
                if !boundsChanged {
                    transitionToSettled(&rec, frame: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                } else {
                    rec.phase = .animating(lastFrame: window.bounds,
                                           stableTicks: 0,
                                           sawMotion: true,
                                           nearHotzone: hotzone)
                }
                return nil
            }

            if boundsChanged {
                rec.phase = .animating(lastFrame: window.bounds,
                                       stableTicks: 0,
                                       sawMotion: true,
                                       nearHotzone: hotzone)
                return nil
            }

            let nextStable = stableTicks + 1
            let needed = (sawMotion || hotzone) ? Self.animatedSettleTicks : Self.interiorSettleTicks
            if nextStable < needed {
                rec.phase = .animating(lastFrame: window.bounds,
                                       stableTicks: nextStable,
                                       sawMotion: sawMotion,
                                       nearHotzone: hotzone)
                return nil
            }

            // Settled at a violating frame — decide un-fill vs clamp!
            return commandForSettledViolation(&rec,
                                              window: window,
                                              plan: plan,
                                              frontmostPID: frontmostPID,
                                              uptime: uptime)

        case .verifying(let op, let stage, let issuedAt, let deadline,
                        let lastFrame, let stableTicks, let canMove, let canResize):
            return advanceVerifying(&rec,
                                    window: window,
                                    plan: plan,
                                    op: op,
                                    stage: stage,
                                    issuedAt: issuedAt,
                                    deadline: deadline,
                                    lastFrame: lastFrame,
                                    stableTicks: stableTicks,
                                    canMove: canMove,
                                    canResize: canResize,
                                    uptime: uptime)
        }
    }

    private func commandForSettledViolation(_ rec: inout WindowRecord,
                                            window: ObservedWindow,
                                            plan: WindowMarginPlan,
                                            frontmostPID: pid_t?,
                                            uptime: TimeInterval) -> GuardCommand? {
        let sameDisplayPreferred = (rec.lastNonFilled?.displayKey == window.displayKey)
            ? rec.lastNonFilled?.frame
            : nil

        // 1. Gesture A: titlebar drag-away from `safeFrame` (>= 32 pt, size delta <= 4 pt).
        if let drag = rec.dragStart {
            rec.dragStart = nil
            if (uptime - drag.releasedAt) <= Self.dragSnapshotExpiry,
               drag.startDisplayKey == window.displayKey,
               let dragTarget = plan.dragUnfillTarget(dragStart: drag.startFrame,
                                                      afterDrag: window.bounds,
                                                      preferred: sameDisplayPreferred,
                                                      cursorX: drag.dropCursorX) {
                rec.safeSettled = nil
                return GuardCommand(windowID: window.id,
                                    pid: window.pid,
                                    observedBounds: window.bounds,
                                    displayKey: window.displayKey,
                                    kind: .unfillApply(target: dragTarget, intent: .drag, stageLabel: "direct"))
            }
        }

        // 2. Gesture B: Fill toggle-off while quietly settled at `safeFrame` (>= 1.2 s dwell,
        //    >= 1.2 s since last clamp, frontmost app).
        if let settled = rec.safeSettled,
           settled.displayKey == window.displayKey,
           frontmostPID == nil || frontmostPID == window.pid {
            let safeSettledFor = uptime - settled.since
            let sinceLastClamp = rec.lastClampToSafeAt.map { uptime - $0 } ?? .infinity
            if let toggleTarget = plan.fillToggleUnfillTarget(current: window.bounds,
                                                              safeSettledFor: safeSettledFor,
                                                              sinceLastClamp: sinceLastClamp,
                                                              preferred: sameDisplayPreferred) {
                rec.safeSettled = nil
                return GuardCommand(windowID: window.id,
                                    pid: window.pid,
                                    observedBounds: window.bounds,
                                    displayKey: window.displayKey,
                                    kind: .unfillApply(target: toggleTarget, intent: .toggle, stageLabel: "direct"))
            }
        }

        // 3. Post-unfill bounce re-assertion (<= 1.0 s after an un-fill with no intervening click).
        if let recent = rec.recentUnfill {
            rec.recentUnfill = nil
            if recent.displayKey == window.displayKey,
               let reassertTarget = plan.unfillBounceReassertTarget(current: window.bounds,
                                                                    recentUnfillTarget: recent.target,
                                                                    sinceUnfill: uptime - recent.at) {
                rec.safeSettled = nil
                return GuardCommand(windowID: window.id,
                                    pid: window.pid,
                                    observedBounds: window.bounds,
                                    displayKey: window.displayKey,
                                    kind: .unfillApply(target: reassertTarget, intent: .bounce, stageLabel: "direct"))
            }
        }

        // 4. Normal clamp / nudge.
        guard let target = plan.adjustedFrame(for: window.bounds) else {
            transitionToSettled(&rec, frame: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
            return nil
        }

        let needsResize = abs(window.bounds.width - target.width) > 1
            || abs(window.bounds.height - target.height) > 1
        if !needsResize {
            return GuardCommand(windowID: window.id,
                                pid: window.pid,
                                observedBounds: window.bounds,
                                displayKey: window.displayKey,
                                kind: .nudge(target: target))
        }

        let preferPositionFirst = plan.isSystemTiledFrame(window.bounds)
            && abs(window.bounds.minX - target.minX) > 1
        return GuardCommand(windowID: window.id,
                            pid: window.pid,
                            observedBounds: window.bounds,
                            displayKey: window.displayKey,
                            kind: .applyFrame(target: target,
                                              preferPositionFirst: preferPositionFirst,
                                              stageLabel: "direct"))
    }

    private func advanceVerifying(_ rec: inout WindowRecord,
                                  window: ObservedWindow,
                                  plan: WindowMarginPlan,
                                  op: ActiveOp,
                                  stage: VerifyStage,
                                  issuedAt: TimeInterval,
                                  deadline: TimeInterval,
                                  lastFrame: CGRect,
                                  stableTicks: Int,
                                  canMove: Bool,
                                  canResize: Bool,
                                  uptime: TimeInterval) -> GuardCommand? {
        let moved = !Self.rectRoughlyEqual(window.bounds, lastFrame, tolerance: 0.5)
        let nextStable = moved ? 0 : (stableTicks + 1)
        let expired = uptime >= deadline

        switch op {
        case .clamp(let target):
            // Check immediate satisfaction for terminal clamp stages.
            let isSafeNow = plan.isWithinSafeFrame(window.bounds, tolerance: WindowMarginPlan.satisfactionTolerance)
            switch stage {
            case .nudge, .direct, .deepUnpinRestore, .aspectFinal, .aspectTighten:
                if isSafeNow {
                    markClampSuccess(&rec, target: target, actual: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                    return nil
                }

            case .aspectScale(let scaledTarget, _):
                if isSafeNow {
                    if let safe = plan.safeFrame, target.width >= safe.width - 2 {
                        // Full-width Fill window: test restoring full width once.
                        return GuardCommand(windowID: window.id,
                                            pid: window.pid,
                                            observedBounds: window.bounds,
                                            displayKey: window.displayKey,
                                            kind: .applyFrame(target: target,
                                                              preferPositionFirst: false,
                                                              stageLabel: "aspect-restore"))
                    }
                    markClampSuccess(&rec, target: scaledTarget, actual: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                    return nil
                }

            case .aspectRestore(let fallbackScaled):
                if isSafeNow {
                    markClampSuccess(&rec, target: target, actual: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                    return nil
                }
                if nextStable >= Self.verifyStableTicks || expired {
                    // Restoring full width broke safe height -> re-apply scaled target as final.
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .aspectScale(scaledTarget: fallbackScaled,
                                                           originalTarget: target,
                                                           stageLabel: "aspect-final"))
                }
                rec.phase = .verifying(op: op, stage: stage, issuedAt: issuedAt, deadline: deadline,
                                       lastFrame: window.bounds, stableTicks: nextStable,
                                       canMove: canMove, canResize: canResize)
                return nil

            case .deepUnpinPrepare:
                // Advance to `.deepUnpinRestore` as soon as the prepare step broke the height lock
                // (or stabilized for 1 tick / expired).
                let heightUnlocked = window.bounds.height <= target.height + 2
                if heightUnlocked || nextStable >= 1 || expired {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .applyFrame(target: target,
                                                          preferPositionFirst: false,
                                                          stageLabel: "deep-unpin(restore)"))
                }
                rec.phase = .verifying(op: op, stage: stage, issuedAt: issuedAt, deadline: deadline,
                                       lastFrame: window.bounds, stableTicks: nextStable,
                                       canMove: canMove, canResize: canResize)
                return nil

            case .aspectRevert:
                if isSafeNow {
                    markClampSuccess(&rec, target: target, actual: window.bounds, displayKey: window.displayKey, plan: plan, uptime: uptime)
                    return nil
                }
                if nextStable >= 1 || expired {
                    return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)
                }
                rec.phase = .verifying(op: op, stage: stage, issuedAt: issuedAt, deadline: deadline,
                                       lastFrame: window.bounds, stableTicks: nextStable,
                                       canMove: canMove, canResize: canResize)
                return nil

            case .unfillDirect, .unfillDeepPrepare, .unfillDeepRestore:
                break
            }

            // Still waiting for this stage to finish settling.
            if nextStable < Self.verifyStableTicks && !expired {
                rec.phase = .verifying(op: op, stage: stage, issuedAt: issuedAt, deadline: deadline,
                                       lastFrame: window.bounds, stableTicks: nextStable,
                                       canMove: canMove, canResize: canResize)
                return nil
            }

            // Stage settled/expired without achieving `safeFrame` — advance to next pure-AX stage.
            switch stage {
            case .nudge:
                return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)

            case .direct:
                if canMove, canResize,
                   plan.mayBeSystemPinned(window.bounds),
                   let prepareTarget = Self.deepUnpinPrepareFrame(current: window.bounds,
                                                                  target: target,
                                                                  plan: plan) {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .deepUnpinPrepare(prepareTarget: prepareTarget,
                                                                finalTarget: target))
                }
                if canMove, canResize,
                   let scaled = Self.aspectScaledTarget(current: window.bounds, target: target, plan: plan) {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .aspectScale(scaledTarget: scaled,
                                                           originalTarget: target,
                                                           stageLabel: "aspect-scale"))
                }
                return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)

            case .deepUnpinRestore:
                if canMove, canResize,
                   let scaled = Self.aspectScaledTarget(current: window.bounds, target: target, plan: plan) {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .aspectScale(scaledTarget: scaled,
                                                           originalTarget: target,
                                                           stageLabel: "aspect-scale"))
                }
                return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)

            case .aspectScale(_, let beforeHeight):
                // If height shrank partially (fixed titlebar chrome left a few pt over target), try
                // one tighter proportional width step.
                if canMove, canResize,
                   window.bounds.height < beforeHeight - 2,
                   window.bounds.height > target.height + WindowMarginPlan.satisfactionTolerance,
                   let safe = plan.safeFrame {
                    let tighterW = floor(window.bounds.width * target.height / window.bounds.height) - 2
                    if tighterW >= WindowMarginPlan.minimumSide, tighterW < window.bounds.width - 1 {
                        let cx = min(max(target.minX, safe.minX), max(safe.minX, safe.maxX - tighterW))
                        let cy = min(max(target.minY, safe.minY), max(safe.minY, safe.maxY - target.height))
                        let tighter = CGRect(x: cx, y: cy, width: tighterW, height: target.height)
                        return GuardCommand(windowID: window.id,
                                            pid: window.pid,
                                            observedBounds: window.bounds,
                                            displayKey: window.displayKey,
                                            kind: .aspectScale(scaledTarget: tighter,
                                                               originalTarget: target,
                                                               stageLabel: "aspect-tighten"))
                    }
                }
                // Never leave a non-aspect-locked vertically-pinned window narrowed.
                if abs(window.bounds.width - target.width) > 1 {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .applyFrame(target: target,
                                                          preferPositionFirst: false,
                                                          stageLabel: "aspect-revert"))
                }
                return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)

            case .aspectTighten:
                if abs(window.bounds.width - target.width) > 1 {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .applyFrame(target: target,
                                                          preferPositionFirst: false,
                                                          stageLabel: "aspect-revert"))
                }
                return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)

            case .aspectFinal, .deepUnpinPrepare, .aspectRestore, .aspectRevert,
                 .unfillDirect, .unfillDeepPrepare, .unfillDeepRestore:
                return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)
            }

        case .unfill(let restoreTarget, let intent):
            if stage == .unfillDirect || stage == .unfillDeepRestore {
                if plan.matchesTarget(window.bounds, target: restoreTarget) {
                    markUnfillSuccess(&rec, target: restoreTarget, actual: window.bounds,
                                      intent: intent, displayKey: window.displayKey, plan: plan, uptime: uptime)
                    return nil
                }
            }

            if case .unfillDeepPrepare = stage {
                let heightUnlocked = window.bounds.height <= restoreTarget.height + 2
                if heightUnlocked || nextStable >= 1 || expired {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .unfillApply(target: restoreTarget,
                                                           intent: intent,
                                                           stageLabel: "deep-restore"))
                }
                rec.phase = .verifying(op: op, stage: stage, issuedAt: issuedAt, deadline: deadline,
                                       lastFrame: window.bounds, stableTicks: nextStable,
                                       canMove: canMove, canResize: canResize)
                return nil
            }

            if nextStable < Self.verifyStableTicks && !expired {
                rec.phase = .verifying(op: op, stage: stage, issuedAt: issuedAt, deadline: deadline,
                                       lastFrame: window.bounds, stableTicks: nextStable,
                                       canMove: canMove, canResize: canResize)
                return nil
            }

            if stage == .unfillDirect, canMove, canResize,
               let prepareTarget = Self.unfillDeepPrepareFrame(restoreTarget: restoreTarget, plan: plan) {
                let heightStillPinned = plan.mayBeSystemPinned(window.bounds)
                    || window.bounds.height >= plan.visibleFrame.height - WindowMarginPlan.tileSnapBand
                if heightStillPinned {
                    return GuardCommand(windowID: window.id,
                                        pid: window.pid,
                                        observedBounds: window.bounds,
                                        displayKey: window.displayKey,
                                        kind: .unfillDeepPrepare(prepareTarget: prepareTarget,
                                                                 finalTarget: restoreTarget,
                                                                 intent: intent))
                }
            }

            if plan.isNonFilledFrame(window.bounds) {
                markUnfillSuccess(&rec, target: restoreTarget, actual: window.bounds,
                                  intent: intent, displayKey: window.displayKey, plan: plan, uptime: uptime)
                return nil
            }
            return finishResistedOrNudge(&rec, window: window, plan: plan, canMove: canMove)
        }
    }

    // MARK: - Helpers

    private func transitionToSettled(_ rec: inout WindowRecord,
                                     frame: CGRect,
                                     displayKey: String,
                                     plan: WindowMarginPlan,
                                     uptime: TimeInterval) {
        let filled = plan.isFilledToSafeFrame(frame)
        rec.lastObserved = DisplayFrameRecord(frame: frame, displayKey: displayKey)
        rec.wasFilledAtLastObserved = filled
        rec.dragStart = nil
        rec.phase = .settled(frame: frame, displayKey: displayKey, since: uptime)
        if filled {
            if rec.safeSettled?.displayKey != displayKey {
                rec.safeSettled = SafeSettledRecord(displayKey: displayKey, since: uptime)
            }
        } else {
            rec.safeSettled = nil
            if plan.isNonFilledFrame(frame) {
                rec.lastNonFilled = DisplayFrameRecord(frame: frame, displayKey: displayKey)
            }
        }
    }

    private func markClampSuccess(_ rec: inout WindowRecord,
                                  target: CGRect,
                                  actual: CGRect,
                                  displayKey: String,
                                  plan: WindowMarginPlan,
                                  uptime: TimeInterval) {
        let filledActual = plan.isFilledToSafeFrame(actual)
        rec.lastObserved = DisplayFrameRecord(frame: actual, displayKey: displayKey)
        rec.wasFilledAtLastObserved = filledActual
        let clampedToSafeFill = plan.isFilledToSafeFrame(target) || filledActual
        if clampedToSafeFill {
            rec.lastClampToSafeAt = uptime
            rec.safeSettled = SafeSettledRecord(displayKey: displayKey, since: uptime)
        } else {
            rec.safeSettled = nil
            if plan.isNonFilledFrame(actual) {
                rec.lastNonFilled = DisplayFrameRecord(frame: actual, displayKey: displayKey)
            }
        }
        rec.dragStart = nil
        rec.phase = .settled(frame: actual, displayKey: displayKey, since: uptime)
    }

    private func markUnfillSuccess(_ rec: inout WindowRecord,
                                   target: CGRect,
                                   actual: CGRect,
                                   intent: UnfillKind,
                                   displayKey: String,
                                   plan: WindowMarginPlan,
                                   uptime: TimeInterval) {
        rec.lastObserved = DisplayFrameRecord(frame: actual, displayKey: displayKey)
        rec.wasFilledAtLastObserved = plan.isFilledToSafeFrame(actual)
        rec.dragStart = nil
        rec.safeSettled = nil
        rec.lastClampToSafeAt = nil
        if plan.isNonFilledFrame(actual) {
            rec.lastNonFilled = DisplayFrameRecord(frame: actual, displayKey: displayKey)
        }
        if intent != .bounce {
            let remembered = plan.isNonFilledFrame(actual) ? actual : target
            rec.recentUnfill = RecentUnfillRecord(target: remembered, displayKey: displayKey, at: uptime)
        } else {
            rec.recentUnfill = nil
        }
        rec.phase = .settled(frame: actual, displayKey: displayKey, since: uptime)
    }

    private func finishResistedOrNudge(_ rec: inout WindowRecord,
                                       window: ObservedWindow,
                                       plan: WindowMarginPlan,
                                       canMove: Bool) -> GuardCommand? {
        if canMove, let nudged = Self.oversizedSafeNudge(for: window.bounds, plan: plan) {
            return GuardCommand(windowID: window.id,
                                pid: window.pid,
                                observedBounds: window.bounds,
                                displayKey: window.displayKey,
                                kind: .nudgeFallback(target: nudged))
        }
        rec.phase = .resisted(frame: window.bounds, displayKey: window.displayKey)
        return nil
    }

    static func deepUnpinPrepareFrame(current: CGRect,
                                      target: CGRect,
                                      plan: WindowMarginPlan) -> CGRect? {
        guard let safe = plan.safeFrame else { return nil }
        let width: CGFloat
        if abs(current.width - target.width) <= 1 {
            width = max(WindowMarginPlan.minimumSide, target.width - Self.deepUnpinWidthDrop)
        } else {
            width = target.width
        }
        let height = max(WindowMarginPlan.minimumSide, target.height - Self.deepUnpinHeightDrop)
        let x = min(max(target.minX, safe.minX), max(safe.minX, safe.maxX - width))
        let desiredY = safe.minY + Self.deepUnpinTopOffset
        let y = min(desiredY, max(safe.minY, safe.maxY - height))
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    static func unfillDeepPrepareFrame(restoreTarget: CGRect,
                                       plan: WindowMarginPlan) -> CGRect? {
        guard let safe = plan.safeFrame else { return nil }
        let height = max(WindowMarginPlan.minimumSide,
                         min(restoreTarget.height, safe.height - Self.deepUnpinHeightDrop))
        let width = max(WindowMarginPlan.minimumSide,
                        min(restoreTarget.width, safe.width - Self.deepUnpinWidthDrop))
        let x = min(max(restoreTarget.minX, safe.minX), max(safe.minX, safe.maxX - width))
        let desiredY = max(restoreTarget.minY, safe.minY + Self.deepUnpinTopOffset)
        let y = min(desiredY, max(safe.minY, safe.maxY - height))
        return CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(), height: height.rounded())
    }

    static func aspectScaledTarget(current: CGRect,
                                   target: CGRect,
                                   plan: WindowMarginPlan) -> CGRect? {
        guard let safe = plan.safeFrame,
              abs(target.width - current.width) <= 1,
              target.height < current.height - 1 else { return nil }
        let scaledW = floor(current.width * target.height / current.height)
        guard scaledW >= WindowMarginPlan.minimumSide, scaledW < current.width - 1 else { return nil }
        let cx = min(max(target.minX, safe.minX), max(safe.minX, safe.maxX - scaledW))
        let cy = min(max(target.minY, safe.minY), max(safe.minY, safe.maxY - target.height))
        return CGRect(x: cx, y: cy, width: scaledW, height: target.height)
    }

    /// Computes a safe fallback origin inside `safeFrame` (or `visibleFrame` along any axis where
    /// the window exceeds `safeFrame` so an oversized window is never pushed off-screen). Returns
    /// `nil` if the window is already within `0.5 pt` of that clamped origin.
    static func oversizedSafeNudge(for current: CGRect, plan: WindowMarginPlan) -> CGRect? {
        guard let safe = plan.safeFrame else { return nil }
        let vis = plan.visibleFrame
        let nudgedX: CGFloat
        if current.width > safe.width {
            nudgedX = min(max(current.minX, vis.minX), max(vis.minX, vis.maxX - current.width))
        } else {
            nudgedX = min(max(current.minX, safe.minX), max(safe.minX, safe.maxX - current.width))
        }
        let nudgedY: CGFloat
        if current.height > safe.height {
            nudgedY = min(max(current.minY, vis.minY), max(vis.minY, vis.maxY - current.height))
        } else {
            nudgedY = min(max(current.minY, safe.minY), max(safe.minY, safe.maxY - current.height))
        }
        guard abs(nudgedX - current.minX) > 0.5 || abs(nudgedY - current.minY) > 0.5 else {
            return nil
        }
        return CGRect(x: nudgedX, y: nudgedY, width: current.width, height: current.height)
    }

    static func rectRoughlyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= tolerance
            && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }
}

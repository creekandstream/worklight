import Foundation
import WorklightCore

func checkProviderCycle() throws {
    // 1. Single provider (even with 2+ agents running): no cycling, steady provider logo.
    var singleModel = Model()
    _ = singleModel.apply(Signal(.codex, "one", "", .start, 1), now: 1, notify: false)
    _ = singleModel.apply(Signal(.codex, "two", "", .start, 2), now: 2, notify: false)
    let twoCodex = singleModel.display(at: 2)
    try check(twoCodex.pills.count == 1 && twoCodex.pills[0].count == 2 && twoCodex.pills[0].agents == [.codex],
              "two Codex agents deduplicate to a single provider")

    var cycle = ProviderCycle()
    cycle.update(providers: twoCodex.pills[0].agents)
    try check(!cycle.shouldCycle && cycle.currentAgent == .codex && !cycle.isTransitioning,
              "single distinct provider does not cycle")
    cycle.advance(reduceMotion: false)
    try check(cycle.currentAgent == .codex && cycle.previousAgent == nil && cycle.transitionProgress == 1,
              "advancing a single provider does not self-cross-fade")
    let steadyValues = StatusButtonValues(display: twoCodex, providerCycle: cycle) { _ in nil }
    try check(steadyValues.pills[0].marks.map(\.agent) == [.codex] &&
              steadyValues.pills[0].crossFadeFrom == nil &&
              steadyValues.pills[0].crossFadeProgress == 1,
              "single-provider multi-agent pill shows steady provider logo with single-icon width")

    // 2. Two distinct providers (Codex + Antigravity): stable ordering and cross-fade cycle.
    var dualModel = Model()
    _ = dualModel.apply(Signal(.antigravity, "ag-1", "", .start, 1), now: 1, notify: false)
    _ = dualModel.apply(Signal(.codex, "cx-1", "", .start, 2), now: 2, notify: false)
    let dualDisplay = dualModel.display(at: 2)
    try check(dualDisplay.pills[0].agents == [.codex, .antigravity],
              "distinct providers follow stable preferred-then-raw order regardless of start order")

    cycle.update(providers: dualDisplay.pills[0].agents)
    try check(cycle.shouldCycle && cycle.currentAgent == .codex && !cycle.isTransitioning,
              "two distinct providers enable cycling starting at the first provider")

    let initialDual = StatusButtonValues(display: dualDisplay, providerCycle: cycle) { _ in nil }
    try check(initialDual.pills[0].marks.count == 1 && initialDual.pills[0].marks[0].agent == .codex,
              "multi-provider pill keeps a single icon slot")

    cycle.advance(reduceMotion: false)
    try check(cycle.currentAgent == .antigravity && cycle.previousAgent == .codex &&
              cycle.transitionProgress == 0 && cycle.isTransitioning,
              "advancing starts a cross-fade from Codex to Antigravity")
    let fadingStart = StatusButtonValues(display: dualDisplay, providerCycle: cycle) { _ in nil }
    try check(fadingStart.pills[0].marks.map(\.agent) == [.antigravity] &&
              fadingStart.pills[0].crossFadeFrom?.agent == .codex &&
              fadingStart.pills[0].crossFadeProgress == 0 &&
              fadingStart.changes(from: initialDual).contains(.image),
              "cross-fade state is reflected in StatusButtonValues and triggers image update")

    cycle.setTransitionProgress(0.5)
    let fadingMid = StatusButtonValues(display: dualDisplay, providerCycle: cycle) { _ in nil }
    try check(cycle.isTransitioning && fadingMid.pills[0].crossFadeProgress == 0.5 &&
              fadingMid.changes(from: fadingStart).contains(.image),
              "mid-fade progress updates pill image")

    cycle.setTransitionProgress(1.0)
    try check(!cycle.isTransitioning && cycle.previousAgent == nil && cycle.transitionProgress == 1,
              "completing cross-fade clears outgoing provider")

    // Wrap back around to Codex.
    cycle.advance(reduceMotion: false)
    try check(cycle.currentAgent == .codex && cycle.previousAgent == .antigravity,
              "two-provider cycle wraps back to Codex")

    // 3. Reduce Motion: swaps cleanly without fade.
    cycle.advance(reduceMotion: true)
    try check(cycle.currentAgent == .antigravity && cycle.previousAgent == nil &&
              cycle.transitionProgress == 1 && !cycle.isTransitioning,
              "Reduce Motion swaps directly without fade transition")

    // 4. Three distinct providers: preserves current provider on set change and cycles all 3.
    cycle.update(providers: [.codex, .claude, .antigravity])
    try check(cycle.currentAgent == .antigravity && cycle.shouldCycle,
              "adding a third provider preserves the currently shown provider")
    cycle.advance(reduceMotion: true)
    try check(cycle.currentAgent == .codex, "three-provider cycle wraps from Antigravity to Codex")
    cycle.advance(reduceMotion: true)
    try check(cycle.currentAgent == .claude, "three-provider cycle advances from Codex to Claude")
    cycle.advance(reduceMotion: true)
    try check(cycle.currentAgent == .antigravity, "three-provider cycle advances from Claude to Antigravity")

    // 5. Dropping back to <= 1 distinct provider stops cycling and resets cleanly.
    cycle.update(providers: [.claude])
    try check(!cycle.shouldCycle && cycle.currentAgent == .claude && !cycle.isTransitioning,
              "dropping to one provider stops cycling")
    cycle.update(providers: [])
    try check(!cycle.shouldCycle && cycle.currentAgent == nil,
              "dropping to zero providers clears cycling state")
}

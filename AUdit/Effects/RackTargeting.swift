import Foundation

extension RackStep {
    /// Check the exact saved preset, not just its name. A last-used delay
    /// preset with a tail or a filter above Nyquist may work in a different
    /// document but cannot be inserted here.
    func issue(rate: Double) -> String? {
        guard !channels.isEmpty else { return "Choose at least one channel." }
        switch processor {
        case .effect(let step):
            guard let effect = EffectDefinition(title: step.title) else { return "Effect unavailable." }
            if effect.changesFormat { return "Changes the sample rate. Use the Effects menu." }
            if !effect.supports(channels: channels.count) { return "Choose a compatible channel layout." }
            if effect.requiresClipboard(step.values) { return "Needs clipboard audio. Use a self-contained preset." }
            switch effect {
            case .catalog(.time), .catalog(.trimSilence), .catalog(.silenceReduction), .catalog(.doppler):
                return "Changes the length. Use the Effects menu."
            case .catalog(.pitch) where step.values["preserveTempo"] == 0:
                return "Turn on Preserve tempo."
            case .basic(.echo), .basic(.reverb):
                if step.values["tail"] == 1 { return "Turn off the extra tail to keep the clip length." }
            default: break
            }
            guard effect.accepts(step.values, channels: channels.count) else { return "Check the effect parameters." }
            return effect.filterFormatIssue(step.values, rate: rate)
        case .plugin(let insert):
            if insert.channelTarget?.index != nil && channels.count != 2 {
                return "This insert targets one side of a stereo pair. Choose two channels or edit the plug-in."
            }
            return nil
        }
    }
}

extension RackEditor {
    var insertionRange: Range<Int> { insertEntire ? bounds : selection }

    func candidate(_ effect: EffectDefinition) -> RackStep {
        let values = ProjectEffectLibrary.initial(effect, channels: channels.count, in: defaults)
        return RackStep(processor: .effect(.init(title: effect.title, values: values)),
                        ranges: [insertionRange], channels: channels.sorted())
    }

    func add(_ processor: RackStep.Processor) {
        guard !plan.frozen, task == nil else { return }
        switch processor {
        case .effect(let builtIn):
            if let effect = EffectDefinition(title: builtIn.title), let issue = ProjectEffectLibrary.issue(effect, in: defaults) {
                message = issue
                return
            }
            let step = RackStep(processor: processor, ranges: [insertionRange], channels: channels.sorted())
            guard valid(step) else { return }
            plan.steps.append(step)
            selected = step.id
        case .plugin(let plugin): install([plugin], replacing: nil)
        }
    }

    private func valid(_ step: RackStep) -> Bool {
        guard (try? RackPlan(steps: [step]).validate(for: audio)) != nil else {
            message = "Choose channels and a range within the source."
            return false
        }
        if let issue = step.issue(rate: audio.sampleRate) {
            message = step.title + " · " + issue
            return false
        }
        message = ""
        return true
    }

    func retarget(_ id: UUID, channels: Set<Int>) {
        guard !plan.frozen, task == nil, let index, plan.steps[index].id == id else { return }
        var step = plan.steps[index]
        step.channels = channels.sorted()
        guard valid(step) else { return }
        if case .plugin = step.processor { check([step], replacing: plan.steps[index]) }
        else { plan.steps[index] = step }
    }

    func remove() {
        guard !plan.frozen, task == nil, let index else { return }
        drafts.clear(plan.steps[index].id)
        plan.steps.remove(at: index)
        if plan.steps.isEmpty { plan = RackPlan(); selected = nil }
        else { selected = plan.steps[min(index, plan.steps.count - 1)].id }
        message = ""
    }

    func plugins(edit: Bool) {
        guard !plan.frozen, task == nil else { return }
        let step = edit ? index.map { plan.steps[$0] } : nil
        var original = [PluginInsert]()
        if case .plugin(let insert) = step?.processor { original = [insert] }
        if edit && original.isEmpty { return }
        PluginWindows.shared.edit(original, title: "Rack Plug-ins", owner: editor?.analysisDocument ?? target?.session.analysisDocument,
                                  channelInserts: (step?.channels.count ?? channels.count) == 2,
                                  defaults: defaults) { [weak self] chain in
            self?.install(chain, replacing: step)
        }
    }

    func install(_ chain: [PluginInsert], replacing step: RackStep?) {
        guard !plan.frozen, task == nil, !chain.isEmpty else { return }
        let additions = chain.map { insert -> RackStep in
            var plugin = insert
            plugin.bypassed = false
            return RackStep(processor: .plugin(plugin), ranges: step?.ranges ?? [insertionRange],
                            channels: step?.channels ?? channels.sorted(), bypassed: insert.bypassed || step?.bypassed == true)
        }
        guard additions.allSatisfy(valid) else { return }
        check(additions, replacing: step)
    }

    /// A descriptor alone cannot establish bus compatibility. Exercise the
    /// actual host with a short silent block, leaving the previous steps and
    /// selection intact if any insert fails, is cancelled or becomes stale.
    private func check(_ additions: [RackStep], replacing step: RackStep?) {
        let before = plan, rate = audio.sampleRate
        preview.stop()
        message = "Checking plug-in channels…"
        task = WorkingFolders.task(in: defaults) { [self] in
            defer { task = nil }
            do {
                for item in additions {
                    try Task.checkCancellation()
                    let probe = try AudioClip.silence(frames: 1024, sampleRate: rate, channels: item.channels.count)
                    _ = try await item.process(probe)
                }
                try Task.checkCancellation()
                guard plan == before else { throw AudioEditError.invalidRange }
                var start = plan.steps.count
                if let step {
                    guard let i = plan.steps.firstIndex(of: step) else { throw AudioEditError.invalidRange }
                    start = i
                    plan.steps.remove(at: i)
                }
                plan.steps.insert(contentsOf: additions, at: start)
                selected = additions.first?.id
                message = ""
            } catch { message = Task.isCancelled ? "" : error.localizedDescription }
        }
    }

    /// A trimmed project's rack remains in source coordinates. Keep negative
    /// clip times and the exact source frame numbers visible when a step
    /// extends into a trim handle.
    func description(of range: Range<Int>) -> String {
        func seconds(_ frame: Int) -> String {
            (Double(frame - bounds.lowerBound) / audio.sampleRate).formatted(.number.precision(.fractionLength(3...6)))
        }
        return "Clip \(seconds(range.lowerBound))–\(seconds(range.upperBound)) s · Source frames \(range.lowerBound.formatted())–\((range.upperBound - 1).formatted())"
    }
}

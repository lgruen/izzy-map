import BackgroundAssets
import Foundation
import Observation
import os
import SwiftUI
import System
import UIKit

/// "Benchmark identifier load" (Diagnostics; only ever on her tap, after a
/// confirmation): the encoder loaded as it is, then after making the system
/// forget what it prepared (= the first load after a model or iOS update),
/// then once more — load time, a first (warm-up) and a second prediction,
/// the app's memory footprint with it loaded. Each row is saved as it
/// completes, so a run the system ends (memory) still shows how far it got;
/// the run before is kept too. With this chip's precompiled encoder on the
/// device (`PlantIDPrecompiled`), the same for that one.
nonisolated enum PlantIDBenchmark {
    /// Runs the three loads; `report` gets the text so far after each step.
    static func run(dir: URL, report: @escaping @Sendable (String, _ during: String?) async -> Void) async {
        let info = Bundle.main.infoDictionary ?? [:]
        let started = ContinuousClock.now
        let url = dir.appending(path: PlantIDFiles.encoder, directoryHint: .isDirectory)
        var lines = [
            "Identifier load benchmark · IzzyMap \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
                + " · \(ProcessInfo.processInfo.operatingSystemVersionString) · \(Date.now.formatted(.iso8601))",
            "model: \(PlantIDModelIdentity.load(dir)?.line ?? "?") · \(PlantIDEncoder.runtime)",
            "app running for \(processAge().map { "\($0) s" } ?? "?") · footprint before \(MemoryUse.footprintMB().map { "\($0) MB" } ?? "?")",
            "",
            "load              ms  1st pred  2nd pred  footprint",
        ]
        let second = (0 ..< PlantIDEncoder.blank.count).map { Float(($0 % 97)) / 97 - 0.5 }
        var models = [(title: "", url: url, manifest: dir.appending(path: PlantIDFiles.pipeline))]
        var answers: [Int: [Float]] = [:]
        if PlantIDPrecompiledPack.isHere, PlantIDPrecompiledPack.locate() == nil {
            lines.append("(the precompiled model is on this device, but iOS won't open it)")
        }
        if let p = PlantIDPrecompiledPack.locate() {
            models.append((title: "precompiled for \(p.architecture), Neural Engine:", url: p.asset, manifest: p.manifest))
        }
        for model in models {
            if !model.title.isEmpty { lines.append(model.title) }
            // the precompiled one was never prepared yet, or is gone since "first" above
            for name in model.title.isEmpty ? ["as it is", "first", "again"] : ["first", "again"] {
                await report(lines.joined(separator: "\n"), "\(name)")
                if name == "first" { await PlantIDEncoder.forget() }
                let stale = name == "first" && PlantIDEncoder.isPrepared(model.url)
                let row = await measure(model.url, manifest: model.manifest, second)
                lines.append(name.padding(toLength: 10, withPad: " ", startingAt: 0) + row.text + (stale ? "  (not a first load: iOS kept its copy)" : ""))
                if let e = row.embedding { answers[model.title.isEmpty ? 0 : 1] = e }
                await report(lines.joined(separator: "\n"), nil)
                // the model is gone (released in `measure`); let memory settle
                try? await Task.sleep(for: .seconds(1))
            }
        }
        if let a = answers[0], let b = answers[1] {
            func dot(_ x: [Float], _ y: [Float]) -> Float { zip(x, y).reduce(0) { $0 + $1.0 * $1.1 } }
            lines.append(String(format: "same answer: cosine %.5f (test pattern, not a photo)", dot(a, b) / (dot(a, a) * dot(b, b)).squareRoot()))
        }
        if models.count > 1 {
            // the experiment's prepared copy (~0.6 GB) isn't left behind
            await PlantIDEncoder.forget()
            try? await PlantIDEncoder.prepare(url, manifest: models[0].manifest)
        }
        lines.append("")
        lines.append("footprint after release: \(MemoryUse.footprintMB().map { "\($0) MB" } ?? "?") · total \(Int((started.duration(to: .now) / .seconds(1)).rounded())) s")
        await report(lines.joined(separator: "\n"), nil)
    }

    /// One load; the model is released before this returns.
    private static func measure(_ url: URL, manifest: URL, _ second: [Float]) async -> (text: String, embedding: [Float]?) {
        func ms(_ d: Duration) -> String { "\(Int((d / .milliseconds(1)).rounded()))" }
        func col(_ s: String, _ w: Int) -> String { String(repeating: " ", count: max(0, w - s.count)) + s }
        let t0 = ContinuousClock.now
        let encoder: any PlantEncoding
        do { encoder = try await PlantIDEncoder.load(url, manifest: manifest) } catch {
            return ("failed after \(ms(t0.duration(to: .now))) ms: \(error.localizedDescription)", nil)
        }
        let load = t0.duration(to: .now)
        let t1 = ContinuousClock.now
        do { _ = try await encoder.embedding(PlantIDEncoder.blank) } catch {
            return (col(ms(load), 10) + "  prediction failed: \(error.localizedDescription)", nil)
        }
        let p1 = t1.duration(to: .now)
        let t2 = ContinuousClock.now
        let embedding = try? await encoder.embedding(second)
        let p2 = t2.duration(to: .now)
        let footprint = MemoryUse.footprintMB().map { "\($0) MB" } ?? "?"
        return (col(ms(load), 10) + col(ms(p1), 10) + col(ms(p2), 10) + col(footprint, 11), embedding)
    }

    /// Seconds since this process started, for "app running for n s" (a
    /// fresh launch vs one that has loaded the model before).
    static func processAge() -> Int? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        return Int(Date.now.timeIntervalSince1970 - (Double(start.tv_sec) + Double(start.tv_usec) / 1e6))
    }
}

/// This chip's `PlantIDPrecompiled` pack on this device.
nonisolated enum PlantIDPrecompiledPack {
    /// The chip, when there is a pack for it.
    static var architecture: String? {
        PlantIDEncoder.architecture.flatMap { PlantIDPrecompiled.architectures.contains($0) ? $0 : nil }
    }

    static var isHere: Bool {
        architecture.map { AssetPackManager.shared.assetPackIsAvailableLocally(withID: PlantIDPrecompiled.pack($0)) } ?? false
    }

    static func locate() -> (architecture: String, asset: URL, manifest: URL)? {
        guard let arch = architecture else { return nil }
        let pack = PlantIDPrecompiled.pack(arch), manager = AssetPackManager.shared
        // the whole folder: iOS stages only the paths asked for
        guard manager.assetPackIsAvailableLocally(withID: pack), let folder = try? manager.url(for: FilePath(pack)) else { return nil }
        let manifest = folder.appending(path: PlantIDPrecompiled.manifest)
        guard FileManager.default.isReadableFile(atPath: manifest.path(percentEncoded: false)) else { return nil }
        return (arch, folder.appending(path: PlantIDPrecompiled.asset(arch), directoryHint: .isDirectory), manifest)
    }

    static func fetch() async throws {
        guard let arch = architecture else { return }
        try await ApplePackSystem().ensureLocalAvailability(PlantIDPrecompiled.pack(arch))
    }

    static func remove() async throws {
        guard let arch = architecture else { return }
        try await AssetPackManager.shared.remove(assetPackWithID: PlantIDPrecompiled.pack(arch))
    }
}

/// Runs the benchmark beyond the Diagnostics screen's lifetime and keeps
/// its text (UserDefaults: this run, the one before).
@MainActor @Observable
final class PlantIDBenchmarkRunner {
    static let shared = PlantIDBenchmarkRunner()

    private(set) var running = false
    /// What is being measured now.
    private(set) var during: String?
    private(set) var text: String?
    private(set) var previous: String?
    /// Why it didn't start.
    private(set) var refusal: String?

    /// The precompiled encoder is being fetched or removed; `packError`: why that failed.
    private(set) var movingPack = false
    private(set) var packError: String?

    /// Gets the precompiled encoder, or removes it.
    func movePack(get: Bool) async {
        guard !movingPack, !running else { return }
        movingPack = true
        defer { movingPack = false }
        packError = nil
        do { if get { try await PlantIDPrecompiledPack.fetch() } else { try await PlantIDPrecompiledPack.remove() } } catch {
            packError = error.localizedDescription
        }
    }

    private static let textKey = "plantIDBenchmarkText"
    private static let duringKey = "plantIDBenchmarkDuring"
    private static let previousKey = "plantIDBenchmarkPrevious"

    private init() {
        let d = UserDefaults.standard
        text = d.string(forKey: Self.textKey)
        previous = d.string(forKey: Self.previousKey)
        // a run this process didn't finish: the app was stopped mid-way
        if let stopped = d.string(forKey: Self.duringKey), let t = text {
            text = t + "\n(stopped during \(stopped) — the app ended there, probably for memory)"
            d.set(text, forKey: Self.textKey)
            d.removeObject(forKey: Self.duringKey)
        }
    }

    func start(dir: URL) {
        guard !running, !movingPack else { return }
        refusal = nil
        if PlantIDEngine.loadsInFlight.withLock({ $0 }) > 0 {
            refusal = "The identifier is loading — try again once it has loaded."
            return
        }
        running = true
        PlantIDRelease.releaseAll()
        let d = UserDefaults.standard
        if let text {
            previous = text
            d.set(text, forKey: Self.previousKey)
        }
        text = nil
        Task.detached(priority: .userInitiated) {
            // the released engines' memory goes first
            try? await Task.sleep(for: .seconds(1))
            await PlantIDBenchmark.run(dir: dir) { text, during in
                await MainActor.run {
                    PlantIDBenchmarkRunner.shared.update(text, during: during)
                }
            }
            await MainActor.run { PlantIDBenchmarkRunner.shared.finish() }
        }
    }

    private func update(_ text: String, during: String?) {
        self.text = text
        self.during = during
        let d = UserDefaults.standard
        d.set(text, forKey: Self.textKey)
        if let during { d.set(during, forKey: Self.duringKey) } else { d.removeObject(forKey: Self.duringKey) }
    }

    private func finish() {
        running = false
        during = nil
        UserDefaults.standard.removeObject(forKey: Self.duringKey)
    }
}

/// The Diagnostics section: the button (with a confirmation), progress,
/// the results to copy.
struct PlantIDBenchmarkSection: View {
    let dir: URL
    let packs: PackStore
    @State private var runner = PlantIDBenchmarkRunner.shared
    @State private var confirming = false
    @State private var copied = false
    /// The precompiled encoder: nil = no pack for this chip (or not looked yet).
    @State private var precompiledHere: Bool?

    /// Get or remove the precompiled encoder, to compare the two.
    @ViewBuilder private var precompiled: some View {
        if let here = precompiledHere {
            Button(runner.movingPack ? (here ? "Removing…" : "Downloading… (get no maps meanwhile)")
                : here ? "Remove Precompiled Model" : "Get Precompiled Model (0.6–0.9 GB)",
                   systemImage: here ? "trash" : "arrow.down.circle") {
                Task {
                    await runner.movePack(get: !here)
                    await look()
                }
            }
            .font(.footnote)
            // iOS takes one pack request at a time
            .disabled(runner.movingPack || runner.running || packs.current != nil || !packs.queue.isEmpty)
            if let packError = runner.packError { Text(packError).font(.footnote).foregroundStyle(DesignColor.secondaryInk) }
        }
    }

    private func look() async {
        precompiledHere = await Task.detached { PlantIDPrecompiledPack.architecture == nil ? nil : PlantIDPrecompiledPack.isHere }.value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(runner.running ? "Benchmarking…" : "Benchmark identifier load", systemImage: "stopwatch") {
                confirming = true
            }
            .disabled(runner.running || runner.movingPack)
            .accessibilityIdentifier("diagnostics-benchmark")
            .confirmationDialog("Benchmark the identifier?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Run Benchmark") { runner.start(dir: dir) }
                    .accessibilityIdentifier("diagnostics-benchmark-run")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Loads the identification model three times, once as if it had just been updated; the precompiled one too, if it is on this device. Keep IzzyMap open until it's done.")
            }
            precompiled
            if let refusal = runner.refusal {
                Text(refusal).font(.footnote).foregroundStyle(DesignColor.secondaryInk)
            }
            if let during = runner.during {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Measuring \(during)…").font(.footnote).foregroundStyle(DesignColor.secondaryInk)
                }
            }
            if let text = runner.text {
                Text(text)
                    .font(.caption2.monospaced())
                    .foregroundStyle(DesignColor.ink)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("diagnostics-benchmark-text")
                Button(copied ? "Copied" : "Copy Benchmark", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = [text, runner.previous.map { "\nPrevious run:\n\($0)" }].compactMap { $0 }.joined(separator: "\n")
                    copied = true
                }
                .font(.footnote)
                .disabled(runner.running)
            }
            if let previous = runner.previous {
                DisclosureGroup("Previous run") {
                    Text(previous)
                        .font(.caption2.monospaced())
                        .foregroundStyle(DesignColor.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await look() }
        .onChange(of: runner.text) { _, _ in copied = false }
    }
}

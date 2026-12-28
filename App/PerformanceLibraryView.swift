import SwiftUI
import UIKit

private let libraryInk = Color(red: 0.034, green: 0.041, blue: 0.05)
private let libraryIvory = Color(red: 0.93, green: 0.9, blue: 0.84)

struct PerformanceLibraryView: View {
    @ObservedObject var library: PerformanceLibrary
    let suggestionDuration: Double?
    let save: (PerformanceSaveKind) async throws -> PerformanceTake
    let restore: (UUID) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var restoring: PerformanceIdeaSummary?
    @State private var selectedTake: PerformanceTake?
    @State private var restoredMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    takesSection
                    ideasSection
                }
                .padding(24)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(libraryInk.ignoresSafeArea())
            .foregroundStyle(libraryIvory)
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Done").accessibilityIdentifier("library-done")
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(isPresented: Binding(
                get: { selectedTake != nil }, set: { if !$0 { selectedTake = nil } }
            )) {
                if let take = selectedTake { PerformanceTakeReview(library: library, initialTake: take) }
            }
            .alert("Couldn’t complete the action", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "").accessibilityIdentifier("library-error") }
            .confirmationDialog("Restore this idea?", isPresented: Binding(
                get: { restoring != nil }, set: { if !$0 { restoring = nil } }
            ), titleVisibility: .visible, presenting: restoring) { idea in
                Button("Replace current idea") { restoreIdea(idea) }
                    .accessibilityIdentifier("library-confirm-restore")
                Button("Cancel", role: .cancel) { restoring = nil }
            } message: { _ in
                Text("The current idea will be replaced. This saved copy stays in your library.")
            }
        }
        .tint(libraryIvory)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("performance-library")
    }

    private var takesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "waveform").foregroundStyle(libraryIvory.opacity(0.45))
                    .accessibilityLabel("Performances")
                Spacer()
                if let duration = suggestionDuration, duration > 0 {
                    Button { saveTake(.suggested) } label: {
                        Image(systemName: "sparkles")
                    }
                    .buttonStyle(LibraryActionStyle())
                    .disabled(busy)
                    .accessibilityLabel("Save suggested recent phrase, \(libraryDuration(duration))")
                    .accessibilityIdentifier("library-save-suggested")
                }
                Button { saveTake(.recent) } label: { Image(systemName: "plus") }
                    .buttonStyle(LibraryActionStyle())
                    .disabled(busy)
                    .accessibilityLabel("Save recent play")
                    .accessibilityIdentifier("library-save-recent")
            }
            ForEach(library.takes) { take in
                Button { selectedTake = take } label: {
                    libraryRow(thumbnail: take.thumbnail, date: take.created)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Performance, \(take.created.formatted(date: .abbreviated, time: .shortened)), \(libraryDuration(take.duration))")
                .accessibilityIdentifier("library-take-\(take.id.uuidString)")
            }
        }
    }

    private var ideasSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "square.stack").foregroundStyle(libraryIvory.opacity(0.45))
                    .accessibilityLabel("Ideas")
                Spacer()
                Button { archiveIdea() } label: { Image(systemName: "square.on.square") }
                    .buttonStyle(LibraryActionStyle())
                    .disabled(busy || library.currentIdea == nil)
                    .accessibilityLabel("Archive a copy")
                    .accessibilityIdentifier("library-archive-idea")
            }
            if let restoredMessage {
                Text(restoredMessage).font(.system(size: 13)).foregroundStyle(libraryIvory.opacity(0.6))
                    .accessibilityIdentifier("library-restore-status")
            }
            Group {
                if let idea = library.currentIdea {
                    libraryRow(thumbnail: idea.thumbnail, date: idea.updated)
                        .accessibilityLabel("Current idea, autosaved \(idea.updated.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Image(systemName: "minus").foregroundStyle(libraryIvory.opacity(0.25))
                        .frame(height: 52).accessibilityLabel("No saved workspace yet")
                }
            }
            .accessibilityIdentifier("library-current-idea")
            if library.currentIdeaSavingError {
                Text("Couldn’t save this idea.")
                    .font(.system(size: 13)).foregroundStyle(Color(red: 1, green: 0.55, blue: 0.48))
                    .accessibilityIdentifier("library-idea-save-error")
            }
            if !library.ideas.isEmpty {
                Divider().overlay(libraryIvory.opacity(0.08)).padding(.vertical, 6)
            }
            ForEach(library.ideas) { idea in
                Button { restoring = idea } label: {
                    libraryRow(thumbnail: idea.thumbnail, date: idea.updated)
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityLabel("Restore idea from \(idea.updated.formatted(date: .abbreviated, time: .shortened))")
                .accessibilityIdentifier("library-restore-\(idea.id.uuidString)")
            }
        }
    }

    private func libraryRow(thumbnail: PerformanceThumbnail?, date: Date) -> some View {
        HStack(spacing: 22) {
            PerformanceThumbnailRing(thumbnail: thumbnail)
                .frame(width: 76, height: 76)
                .accessibilityHidden(true)
            Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                .font(.system(size: 15, weight: .light))
                .foregroundStyle(libraryIvory.opacity(0.82))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func saveTake(_ kind: PerformanceSaveKind) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { selectedTake = try await save(kind) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func archiveIdea() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await library.archiveIdea() }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private func restoreIdea(_ idea: PerformanceIdeaSummary) {
        restoring = nil
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await restore(idea.id)
                restoredMessage = "Restored."
            }
            catch { errorMessage = error.localizedDescription }
        }
    }
}

private struct PerformanceTakeReview: View {
    @ObservedObject var library: PerformanceLibrary
    @Environment(\.scenePhase) private var scenePhase
    let initialTake: PerformanceTake
    @State private var take: PerformanceTake
    @State private var preview: PerformancePreview?
    @State private var loadingPreview = true
    @State private var start: Double
    @State private var end: Double
    @State private var savingTrim = false
    @State private var exporting = false
    @State private var exportProgress = 0.0
    @State private var exportTask: Task<Void, Never>?
    @State private var shareItem: ShareItem?
    @State private var shareURL: URL?
    @State private var errorMessage: String?

    init(library: PerformanceLibrary, initialTake: PerformanceTake) {
        self.library = library
        self.initialTake = initialTake
        _take = State(initialValue: initialTake)
        _start = State(initialValue: Double(initialTake.trimStart - initialTake.startFrame) / initialTake.sampleRate)
        _end = State(initialValue: Double(initialTake.trimEnd - initialTake.startFrame) / initialTake.sampleRate)
    }

    private var fullDuration: Double { Double(take.endFrame - take.startFrame) / take.sampleRate }
    private var minimumTrim: Double { min(0.25, fullDuration) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(take.created, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(libraryIvory.opacity(0.7))
                    .frame(maxWidth: .infinity)
                if let preview {
                    PerformancePreviewCanvas(preview: preview)
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    PerformancePreviewControls(preview: preview, start: start, end: end)

                } else if loadingPreview {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 280)
                        .accessibilityLabel("Preparing preview")
                } else {
                    Text("Preview unavailable").frame(maxWidth: .infinity, minHeight: 120)
                }
                trimControls
                if exporting {
                    VStack(alignment: .leading, spacing: 10) {
                        ProgressView(value: exportProgress).accessibilityLabel("Preparing video")
                        Button { exportTask?.cancel() } label: { Image(systemName: "xmark") }
                            .buttonStyle(LibraryActionStyle())
                            .accessibilityLabel("Cancel export")
                            .accessibilityIdentifier("take-export-cancel")
                    }
                } else {
                    Button { exportVideo() } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(LibraryActionStyle())
                    .disabled(savingTrim || loadingPreview)
                    .accessibilityLabel("Share video")
                    .accessibilityIdentifier("take-share-video")
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background(libraryInk.ignoresSafeArea())
        .foregroundStyle(libraryIvory)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadPreview() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { preview?.pause() }
        }
        .onDisappear {
            preview?.pause()
            exportTask?.cancel()
        }
        .sheet(item: $shareItem, onDismiss: { cleanupShare() }) { item in
            LibraryShareSheet(url: item.url).accessibilityIdentifier("take-share-sheet")
        }
        .alert("Couldn’t complete the action", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "").accessibilityIdentifier("library-error") }
    }

    private var trimControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            trimSlider("Start", value: $start, range: 0...max(0, fullDuration), id: "take-trim-start")
            trimSlider("End", value: $end, range: 0...max(0, fullDuration), id: "take-trim-end")
        }
        .disabled(exporting || savingTrim || fullDuration <= 0)
    }

    private func trimSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: id == "take-trim-start" ? "arrow.right.to.line" : "arrow.left.to.line")
                    .accessibilityHidden(true)
                Spacer()
                Text(trimTime(value.wrappedValue)).monospacedDigit()
            }
                .font(.system(size: 13)).foregroundStyle(libraryIvory.opacity(0.7))
            Slider(value: value, in: range, onEditingChanged: { editing in
                if !editing { commitTrim(changedStart: id == "take-trim-start") }
            })
            .accessibilityLabel("Trim \(title.lowercased())")
            .accessibilityValue(trimTime(value.wrappedValue))
            .accessibilityIdentifier(id)
        }
    }

    private func loadPreview() async {
        do {
            let result = try await library.makePreview(for: take)
            guard !Task.isCancelled else { result.pause(); return }
            preview = result
            result.seek(to: start)
        } catch is CancellationError { return }
        catch { errorMessage = error.localizedDescription }
        loadingPreview = false
    }

    private func commitTrim(changedStart: Bool) {
        guard fullDuration > 0 else { return }
        let gap = minimumTrim
        if end - start < gap {
            if changedStart {
                start = max(0, end - gap)
                end = max(end, start + gap)
            } else {
                end = min(fullDuration, start + gap)
                start = min(start, end - gap)
            }
        }
        preview?.pause()
        let startFrame = take.startFrame + Int64((start * take.sampleRate).rounded())
        let endFrame = take.startFrame + Int64((end * take.sampleRate).rounded())
        savingTrim = true
        Task {
            defer { savingTrim = false }
            do {
                take = try await library.updateTrim(id: take.id, start: startFrame, end: endFrame)
                start = Double(take.trimStart - take.startFrame) / take.sampleRate
                end = Double(take.trimEnd - take.startFrame) / take.sampleRate
                preview?.seek(to: start)
            } catch {
                start = Double(take.trimStart - take.startFrame) / take.sampleRate
                end = Double(take.trimEnd - take.startFrame) / take.sampleRate
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportVideo() {
        guard !exporting else { return }
        preview?.pause()
        exporting = true
        exportProgress = 0
        exportTask = Task {
            defer { exporting = false; exportTask = nil }
            do {
                let url = try await library.export(take) { progress in
                    Task { @MainActor in exportProgress = min(1, max(0, progress)) }
                }
                if Task.isCancelled { try? FileManager.default.removeItem(at: url); return }
                shareURL = url
                shareItem = ShareItem(url: url)
            } catch is CancellationError { }
            catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    private func cleanupShare() {
        if let shareURL { try? FileManager.default.removeItem(at: shareURL) }
        shareURL = nil
    }
}

private struct PerformancePreviewControls: View {
    @ObservedObject var preview: PerformancePreview
    let start: Double
    let end: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 16) {
            Spacer()
            Button {
                if preview.isPlaying { preview.pause() }
                else {
                    let position = preview.time
                    preview.play(from: position >= start && position < end ? position : start, through: end)
                }
            } label: {
                Image(systemName: preview.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .background(libraryIvory.opacity(0.035), in: Circle())
                    .overlay(Circle().stroke(libraryIvory.opacity(0.3), lineWidth: 0.8))
            }
            .accessibilityLabel(preview.isPlaying ? "Pause preview" : "Play preview")
            .accessibilityIdentifier(preview.isPlaying ? "take-preview-pause" : "take-preview-play")
            Spacer()

        }
        if let message = preview.errorMessage {
            Text(message).font(.system(size: 13))
                .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.48))
                .accessibilityIdentifier("take-preview-error")
        }
        }
    }
}

private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct LibraryShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: url)
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) { }
}

private struct LibraryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .light))
            .frame(width: 46, height: 46)
            .background(libraryIvory.opacity(configuration.isPressed ? 0.12 : 0.025), in: Circle())
            .overlay(Circle().stroke(libraryIvory.opacity(0.22), lineWidth: 0.75))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Circle())
    }
}

/// The recording's measured envelope, using the instrument's loop-ring grammar.
/// Missing historical data remains blank until its thumbnail is backfilled.
struct PerformanceThumbnailRing: View {
    let thumbnail: PerformanceThumbnail?

    private var tint: Color {
        guard let chord = thumbnail?.chord else { return libraryIvory }
        return Color(hue: Double((chord.rootPitchClass * 7) % 12) / 12,
                     saturation: chord.minor ? 0.42 : 0.64,
                     brightness: chord.minor ? 0.79 : 0.97)
    }

    var body: some View {
        Canvas { context, size in
            guard let thumbnail, !thumbnail.peaks.isEmpty else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.37
            let outline = CGRect(x: center.x - radius, y: center.y - radius,
                                 width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: outline), with: .color(tint.opacity(0.025)))
            context.stroke(Path(ellipseIn: outline), with: .color(tint.opacity(0.25)), lineWidth: 0.7)
            for (index, peak) in thumbnail.peaks.enumerated() where peak.isFinite && peak > 0.001 {
                let angle = (Double(index) + 0.5) / Double(thumbnail.peaks.count) * 2 * .pi - .pi / 2
                let extent = 0.8 + min(1, Double(peak) * 1.6) * radius * 0.27
                var bar = Path()
                bar.move(to: CGPoint(x: center.x + cos(angle) * (radius - extent),
                                     y: center.y + sin(angle) * (radius - extent)))
                bar.addLine(to: CGPoint(x: center.x + cos(angle) * (radius + extent),
                                       y: center.y + sin(angle) * (radius + extent)))
                context.stroke(bar, with: .color(tint.opacity(0.82)),
                               style: StrokeStyle(lineWidth: 1.15, lineCap: .round))
            }
        }
    }
}

private func libraryDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    return String(format: "%d:%02d", total / 60, total % 60)
}

private func trimTime(_ seconds: Double) -> String {
    let tenths = max(0, Int((seconds * 10).rounded()))
    return String(format: "%d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
}

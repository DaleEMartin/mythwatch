import MythwatchDomain
import MythwatchFeatures
import MythwatchPlayback
import SwiftUI

/// SPEC 7 "Episode detail". Makes its model once, when first shown.
struct EpisodePage: View {
    let app: AppModel
    let recording: Recording
    let close: () -> Void
    @State private var model: EpisodeDetailModel?
    // Made with the model, not in `body`: `body` can run once more after the session is gone.
    @State private var artwork: ArtworkURLs?
    @State private var playing: PlayRequest?

    var body: some View {
        Group {
            if let model, let artwork {
                EpisodeDetailView(
                    model: model, artwork: artwork,
                    askBeforeDelete: { app.savedSettings.askBeforeDelete }, close: close,
                    play: { playing = PlayRequest(start: $0) })
            } else {
                Color.clear  // something must be on screen for onAppear to run
            }
        }
        .onAppear {
            if model == nil {
                model = app.makeEpisodeDetailModel(recording)
                artwork = app.makeArtwork()
            }
        }
        .fullScreenCover(item: $playing) { request in
            PlayerScreen(app: app, recording: recording, start: request.start, close: finished)
        }
    }

    /// The player closed: write the final state and refresh the library, then this page's start
    /// points (SPEC 7 "Player"; `AppModel.finishPlayback`).
    private func finished(_ session: PlaybackSession) {
        playing = nil
        let model = self.model
        Task {
            let outcome = await app.finishPlayback(session)
            model?.playbackFinished(outcome)
            await model?.load()
        }
    }
}

/// One press of a start button: a fresh identity, so the same start point can be chosen again.
struct PlayRequest: Identifiable {
    let id = UUID()
    let start: StartPoint
}

struct EpisodeDetailView: View {
    let model: EpisodeDetailModel
    let artwork: ArtworkURLs
    let askBeforeDelete: () -> Bool
    let close: () -> Void
    let play: (StartPoint) -> Void

    @State private var confirmingDelete = false

    private var recording: Recording { model.recording }

    var body: some View {
        HStack(alignment: .top, spacing: 70) {
            ArtworkImage(urls: artwork.thumbnail(for: recording, maxWidth: 1280), title: recording.title,
                         aspectRatio: 16.0 / 9.0)
                .accessibilityHidden(true)
                .frame(width: 720)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 20) {
                Text(recording.title).font(.title2).foregroundStyle(.secondary)
                Text(Labels.episodeTitle(recording)).font(.largeTitle).bold()
                    .accessibilityIdentifier("detail.title")
                Text(Labels.detailLine(recording)).foregroundStyle(.secondary)
                Text([Labels.channel(recording), Labels.recorded(recording)].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
                if let synopsis = recording.synopsis, !synopsis.isEmpty {
                    Text(synopsis).lineLimit(6)
                }
                // Try Again only for a failed load (M5-3); a failed delete is retried with Delete.
                if let problem = model.problem {
                    MessageBanner(message: problem, retry: model.canRetryLoad ? { await model.load() } : nil)
                }
                buttons.padding(.top, 20)
            }
        }
        .padding(80)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.screen")
        .task { await model.load() }
        .onChange(of: model.isDeleted) { _, deleted in if deleted { close() } }
        .confirmationDialog(
            model.offersDelete ? Labels.finishedQuestion(recording) : Labels.deleteQuestion(recording),
            isPresented: Binding(
                get: { confirmingDelete || model.offersDelete },
                set: { if !$0 { closeDialog() } }),
            titleVisibility: .visible
        ) {
            DeleteChoices(cancelTitle: model.offersDelete ? Labels.keep : Labels.cancel) {
                closeDialog()
                model.delete(allowRerecord: $0)
            } cancel: {
                closeDialog()
            }
        } message: {
            Text(DeleteMessage.text(confirming: model.offersDelete || askBeforeDelete()))
        }
    }

    private func closeDialog() {
        confirmingDelete = false
        model.dismissDeleteOffer()
    }

    private var buttons: some View {
        HStack(spacing: 30) {
            ForEach(model.startOptions) { option in
                Button(option.title) { play(option.point) }
                    .accessibilityIdentifier("detail.start.\(option.id)")
            }
            if model.isLoading { ProgressView() }
            Button(role: .destructive) {
                confirmingDelete = true  // always: the re-record choice is asked each time
            } label: {
                Text(model.isDeleting ? Labels.deleting : Labels.delete)
            }
            .disabled(model.isDeleting)
            .accessibilityIdentifier("detail.delete")
        }
        .focusSection()
    }
}

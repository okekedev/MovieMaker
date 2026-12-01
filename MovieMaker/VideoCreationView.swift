import SwiftUI
import AVFoundation

struct VideoCreationView: View {
    let selectedMedia: [MediaItem]
    let settings: VideoCompilationSettings // Add settings
    let onComplete: (URL) -> Void
    /// Leaves the rendered-reel preview and returns to the editor, edits intact.
    let onBackToEditing: () -> Void

    @EnvironmentObject var storeManager: StoreManager
    @State private var progress: Double = 0
    @State private var status: String = NSLocalizedString("Preparing...", comment: "Export progress status")
    @State private var showingError = false
    @State private var errorMessage = ""
    @Environment(\.scenePhase) private var scenePhase

    /// Set when a free user who has used their free export finishes rendering:
    /// they can watch the reel, and Save shows the paywall.
    @State private var pendingReelURL: URL?
    @State private var previewPlayer: AVPlayer?
    @State private var showingPaywall = false

    var body: some View {
        ZStack {
            if pendingReelURL != nil {
                reelPreview
            } else {
                creationProgress
            }
        }
        .onAppear {
            NotificationManager.shared.requestAuthorization()

            // Keep screen awake during video creation
            UIApplication.shared.isIdleTimerDisabled = true

            startCreation()
        }
        .onDisappear {
            // Re-enable screen auto-lock
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .alert("Error", isPresented: $showingError) {
            Button("OK") {
                // No action needed, as there's no onError closure anymore
            }
        } message: {
            Text(errorMessage)
        }
        .fullScreenCover(isPresented: $showingPaywall) {
            PaywallView(reelReady: true)
                .environmentObject(storeManager)
        }
        .onChange(of: storeManager.isPro) {
            // Bought or restored Pro from the paywall: save the reel they watched.
            if storeManager.canStartExport { savePendingReel() }
        }
    }

    private var creationProgress: some View {
        VStack(spacing: 30) {
            Spacer()

            // Progress indicator
            ZStack {
                Circle()
                    .stroke(lineWidth: 12)
                    .opacity(0.2)
                    .foregroundColor(Color.brandAccent)
                    .frame(width: 150, height: 150)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        AngularGradient(
                            colors: Color.primaryGradient + [Color.brandSecondary],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(360 * progress)
                        ),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .frame(width: 150, height: 150)
                    .rotationEffect(.degrees(-90))
                    .animation(.linear, value: progress)

                VStack(spacing: 4) {
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 36, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: Color.primaryGradient,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )

                    Image(systemName: "sparkles")
                        .font(.title2)
                        .foregroundColor(Color.brandAccent)
                }
            }

            VStack(spacing: 8) {
                Text("Creating your video...")
                    .font(.title2)
                    .fontWeight(.semibold)

                Text(status)
                    .font(.callout)
                    .foregroundColor(.secondary)

                Text("You can close the app - we'll notify you when it's ready")
                    .font(.caption)
                    .foregroundColor(.brandPrimary)
                    .padding(.top, 4)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }

            Spacer()
        }
        .padding()
    }

    /// Rendered reel, not yet saved. Save is where the paywall lives.
    private var reelPreview: some View {
        VStack(spacing: 18) {
            Spacer()

            if let previewPlayer {
                VideoPlayerView(player: previewPlayer)
                    .aspectRatio(settings.orientation.size.width / settings.orientation.size.height, contentMode: .fit)
                    .cornerRadius(16)
                    .shadow(color: Color.black.opacity(0.15), radius: 8, x: 0, y: 4)
            }

            Text("Your reel is ready")
                .font(.title2)
                .fontWeight(.semibold)

            Spacer()

            Button(action: {
                if storeManager.canStartExport {
                    savePendingReel()
                } else {
                    showingPaywall = true
                }
            }) {
                Label("Save to Photos", systemImage: "square.and.arrow.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        LinearGradient(
                            colors: Color.brandGradient,
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .cornerRadius(12)
                    .shadow(color: Color.brandSecondary.opacity(0.5), radius: 15, x: 0, y: 8)
            }

            Button(action: {
                previewPlayer?.pause()
                onBackToEditing()
            }) {
                Text("Back to Editing")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color(.systemGray6))
                    .cornerRadius(12)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 40)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding()
    }

    private func startCreation() {
        status = NSLocalizedString("Compiling videos...", comment: "Export progress status")

        VideoCompiler.compileVideos(
            media: selectedMedia,
            settings: settings, // Use the passed settings object
            progressHandler: { progressValue in
                DispatchQueue.main.async {
                    self.progress = progressValue * 0.7 // Reserve 0.7-1.0 for saving

                    if progressValue < 0.5 {
                        status = NSLocalizedString("Adding videos...", comment: "Export progress status")
                    } else if progressValue < 0.8 {
                        status = NSLocalizedString("Composing video...", comment: "Export progress status")
                    } else {
                        status = NSLocalizedString("Almost done...", comment: "Export progress status")
                    }
                }
            },
            completion: { result in
                switch result {
                case .success(let url):
                    DispatchQueue.main.async {
                        // Pro, the free first export, or leftover coins save
                        // straight away. Otherwise show the reel and ask on Save.
                        if storeManager.canStartExport {
                            saveToPhotoLibrary(url: url)
                        } else {
                            showReelPreview(url)
                        }
                    }

                case .failure(let error):
                    showError(error.localizedDescription)
                }
            }
        )
    }

    private func showReelPreview(_ url: URL) {
        progress = 1.0
        previewPlayer = AVPlayer(url: url)
        pendingReelURL = url

        if scenePhase == .background {
            NotificationManager.shared.sendReelReadyNotification()
        }
    }

    private func savePendingReel() {
        guard let url = pendingReelURL else { return }
        previewPlayer?.pause()
        previewPlayer = nil
        pendingReelURL = nil
        saveToPhotoLibrary(url: url)
    }

    private func saveToPhotoLibrary(url: URL) {
        DispatchQueue.main.async {
            status = NSLocalizedString("Saving to Photos...", comment: "Export progress status")
            progress = 0.8
        }

        VideoCompiler.saveToPhotoLibrary(videoURL: url) { result in
            DispatchQueue.main.async {
                progress = 1.0

                switch result {
                case .success:
                    // Use up the free first export (or a leftover coin). StoreManager
                    // is a no-op for Pro users, so this is safe to call unconditionally.
                    storeManager.recordExport()

                    // Ask for an App Store review on the 3rd successful export,
                    // capped once per app version.
                    ReviewPrompt.recordExportAndMaybeAsk()

                    // Send notification if app is in background
                    if scenePhase == .background {
                        NotificationManager.shared.sendVideoCompleteNotification()
                    }

                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        onComplete(url)
                    }

                case .failure(let error):
                    showError(error.localizedDescription)
                }
            }
        }
    }

    private func showError(_ message: String) {
        DispatchQueue.main.async {
            errorMessage = message
            showingError = true
        }
    }
}

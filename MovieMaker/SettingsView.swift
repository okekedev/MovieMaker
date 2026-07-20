import SwiftUI
import Photos
import AVFoundation

struct SettingsView: View {
    @Binding var selectedMedia: [MediaItem]
    @Binding var settings: VideoCompilationSettings
    let onBack: () -> Void
    let onCreate: () -> Void

    init(selectedMedia: Binding<[MediaItem]>, settings: Binding<VideoCompilationSettings>, onBack: @escaping () -> Void, onCreate: @escaping () -> Void) {
        self._selectedMedia = selectedMedia
        self._settings = settings
        self.onBack = onBack
        self.onCreate = onCreate
    }

    @State private var showingWarning = false
    @State private var warningMessage = ""
    @State private var showingPaywall = false
    @State private var showingMusicPicker = false
    @State private var selectedMusicTitle: String = NSLocalizedString("None", comment: "Music picker: no track selected")
    @State private var expandedTool: EditorTool?
    @EnvironmentObject var storeManager: StoreManager

    enum EditorTool { case aspect, music, date }

    private static let photoDurationOptions: [Double] = [2, 3, 5, 10]

    private var hasPhotos: Bool {
        selectedMedia.contains { $0.asset.mediaType == .image }
    }

    var body: some View {
        VStack(spacing: 12) {
            Spacer()

            // Tool icon row — each expands a sub-tab below (matches Trim view).
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Button(action: { toggleTool(.aspect) }) {
                        toolIconBody(icon: "aspectratio", active: expandedTool == .aspect)
                    }.buttonStyle(.plain)

                    Button(action: {
                        if settings.musicAsset == nil {
                            showingMusicPicker = true
                        } else {
                            toggleTool(.music)
                        }
                    }) {
                        toolIconBody(
                            icon: settings.musicAsset != nil ? "music.note" : "music.note.list",
                            active: expandedTool == .music || settings.musicAsset != nil
                        )
                    }.buttonStyle(.plain)

                    // Transition is a direct toggle — fade on/off, no sub-tab.
                    Button(action: { settings.transition = settings.transition == .fade ? .none : .fade }) {
                        toolIconBody(icon: "arrow.left.and.right.circle", active: settings.transition == .fade)
                    }.buttonStyle(.plain)

                    // Opens a date picker (defaults to today); trash in the
                    // sub-tab clears it back to no date stamp.
                    Button(action: {
                        if settings.dateStamp == nil { settings.dateStamp = Date() }
                        toggleTool(.date)
                    }) {
                        toolIconBody(icon: "calendar", active: settings.dateStamp != nil)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                // Inline sub-tab under the icons.
                Group {
                    switch expandedTool {
                    case .aspect:
                        HStack(spacing: 8) {
                            aspectChip(.landscape)
                            aspectChip(.square)
                            aspectChip(.portrait)
                        }
                    case .music: musicSubTab
                    case .date: dateSubTab
                    case .none: EmptyView()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, expandedTool == nil ? 0 : 4)
                .animation(.easeInOut(duration: 0.08), value: expandedTool)
            }
            .layoutPriority(1)

            Spacer()

            // Bottom action row — back and create.
            HStack(spacing: 20) {
                actionCircle(icon: "chevron.backward", tint: .brandPrimary, filled: false, action: onBack)
                actionCircle(icon: "checkmark", tint: .white, filled: true, action: checkAndCreate)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 40)
        }
        .navigationBarHidden(true)
        .alert("Warning", isPresented: $showingWarning) {
            Button("Cancel", role: .cancel) {}
            Button("Create Anyway") { onCreate() }
        } message: {
            Text(warningMessage)
        }
        .fullScreenCover(isPresented: $showingPaywall) {
            PaywallView()
                .environmentObject(storeManager)
        }
        .sheet(isPresented: $showingMusicPicker) {
            DocumentPicker(
                selectedMusicTitle: $selectedMusicTitle,
                musicAsset: $settings.musicAsset,
                onDismiss: { showingMusicPicker = false }
            )
        }
    }

    private func toggleTool(_ tool: EditorTool) {
        expandedTool = expandedTool == tool ? nil : tool
    }

    // MARK: - Sub-tabs (inline editors under the icon row)

    @ViewBuilder
    private var musicSubTab: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2")
                .foregroundColor(.brandPrimary)
                .frame(width: 24)
            Slider(value: $settings.musicVolume, in: 0...1).tint(Color.brandAccent)
            Button(action: { showingMusicPicker = true }) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .foregroundColor(.brandPrimary)
            }.buttonStyle(.plain)
            Button(action: {
                settings.musicAsset = nil
                selectedMusicTitle = NSLocalizedString("None", comment: "Music picker: no track selected")
                expandedTool = nil
            }) {
                Image(systemName: "trash")
                    .foregroundColor(.red)
            }.buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.brandPrimary.opacity(0.08))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var dateSubTab: some View {
        HStack(spacing: 10) {
            DatePicker(
                "",
                selection: Binding(
                    get: { settings.dateStamp ?? Date() },
                    set: { settings.dateStamp = $0 }
                ),
                displayedComponents: .date
            )
            .labelsHidden()
            Spacer()
            Button(action: {
                settings.dateStamp = nil
                expandedTool = nil
            }) {
                Image(systemName: "trash")
                    .foregroundColor(.red)
            }.buttonStyle(.plain)
        }
        .padding(10)
        .background(Color.brandPrimary.opacity(0.08))
        .cornerRadius(12)
    }


    @ViewBuilder
    private var transitionSubTab: some View {
        Picker("Transition", selection: $settings.transition) {
            ForEach(TransitionType.allCases, id: \.self) { t in
                Text(t.rawValue).tag(t)
            }
        }
        .pickerStyle(SegmentedPickerStyle())
        .padding(10)
        .background(Color.brandPrimary.opacity(0.08))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var durationSubTab: some View {
        VStack(spacing: 8) {
            if hasPhotos {
                HStack(spacing: 10) {
                    Image(systemName: "photo")
                        .foregroundColor(.brandPrimary)
                        .frame(width: 24)
                    Picker("Photo hold", selection: $settings.photoDuration) {
                        ForEach(Self.photoDurationOptions, id: \.self) { v in
                            Text("\(Int(v))s").tag(v)
                        }
                    }.pickerStyle(SegmentedPickerStyle())
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "textformat")
                    .foregroundColor(.brandPrimary)
                    .frame(width: 24)
                Picker("Title hold", selection: $settings.titleDuration) {
                    ForEach(Self.photoDurationOptions, id: \.self) { v in
                        Text("\(Int(v))s").tag(v)
                    }
                }.pickerStyle(SegmentedPickerStyle())
            }
        }
        .padding(10)
        .background(Color.brandPrimary.opacity(0.08))
        .cornerRadius(12)
    }

    // MARK: - Chip / icon helpers

    // Phone-shape glyph for each aspect: wide, square, tall.
    private func aspectIcon(_ o: VideoOrientation) -> String {
        switch o {
        case .landscape: return "rectangle"
        case .square:    return "square"
        case .portrait:  return "rectangle.portrait"
        }
    }

    @ViewBuilder
    private func aspectChip(_ o: VideoOrientation) -> some View {
        let active = settings.orientation == o
        Button(action: {
            settings.orientation = o
            expandedTool = nil
        }) {
            Image(systemName: aspectIcon(o))
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(active ? .white : .brandPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    Group {
                        if active {
                            LinearGradient(colors: Color.primaryGradient, startPoint: .leading, endPoint: .trailing)
                        } else {
                            Color.brandPrimary.opacity(0.12)
                        }
                    }
                )
                .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func toolIconBody(icon: String, active: Bool) -> some View {
        Image(systemName: icon)
            .font(.system(size: 22, weight: .semibold))
            .foregroundColor(active ? .white : .brandPrimary)
            .frame(width: 60, height: 50)
            .background(active ? Color.brandPrimary : Color.brandPrimary.opacity(0.12))
            .cornerRadius(12)
    }

    @ViewBuilder
    private func actionCircle(icon: String, tint: Color, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 72, height: 72)
                .background(
                    Group {
                        if filled {
                            LinearGradient(colors: Color.brandGradient, startPoint: .leading, endPoint: .trailing)
                        } else {
                            Color.brandPrimary.opacity(0.12)
                        }
                    }
                )
                .clipShape(Circle())
                .shadow(color: filled ? Color.brandSecondary.opacity(0.4) : .clear, radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Create action

    private func checkAndCreate() {
        if !storeManager.canStartExport {
            showingPaywall = true
            return
        }
        let longVideos = selectedMedia.filter { $0.asset.mediaType == .video && $0.asset.duration > 300 }
        if !longVideos.isEmpty {
            showingWarning = true
            let fmt = NSLocalizedString("warning.longVideos", comment: "Warning when clips exceed 5 min; %d = count (uses plural variations)")
            warningMessage = String.localizedStringWithFormat(fmt, longVideos.count)
            return
        }
        if selectedMedia.count > 100 {
            showingWarning = true
            let fmt = NSLocalizedString("warning.manyItems", comment: "Warning when many clips are selected; %d = count")
            warningMessage = String.localizedStringWithFormat(fmt, selectedMedia.count)
            return
        }
        onCreate()
    }
}

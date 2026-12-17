import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject var auth: AuthManager
    // v0.6.11: RootView's body reads NO vm state (vm is used only inside the
    // onChange handlers below), so it must not SUBSCRIBE — an
    // @EnvironmentObject here re-rendered MainTabs (and the selected tab's
    // whole subtree) on every playback publish. Plain shared reference to
    // the same single instance VinylPlayerApp injects into the environment.
    private var vm: PlayerViewModel { PlayerViewModel.shared }
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if auth.isSignedIn {
                MainTabs()
            } else {
                LoginView()
            }
        }
        .onAppear {
            // v0.6.15 (owner request): keep the screen awake while the app
            // is foregrounded — the turntable shouldn't black out mid-set.
            // onAppear covers the launch phase (onChange only fires on
            // CHANGES and the initial phase is already .active).
            UIApplication.shared.isIdleTimerDisabled = (scenePhase == .active)
        }
        .onChange(of: scenePhase) { phase in
            // v0.6.15: idle timer follows foreground state — released the
            // moment we background so normal sleep rules resume.
            UIApplication.shared.isIdleTimerDisabled = (phase == .active)
            switch phase {
            case .active: if auth.isSignedIn { vm.startPolling() }
            default: vm.stopPolling()
            }
        }
        .onChange(of: auth.isSignedIn) { signed in
            if signed { vm.startPolling() } else { vm.stopPolling() }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var auth: AuthManager
    @State private var errorText: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "music.note.list")
                .font(.system(size: 90))
                .foregroundStyle(.orange)
            Text("Vinyl Player")
                .font(.largeTitle.bold())
            Text("A record-player skin for Spotify.\nStart a playlist here, or open Spotify and play anything.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if let errorText {
                Text(errorText).font(.footnote).foregroundStyle(.red)
            }

            Button {
                working = true; errorText = nil
                Task {
                    defer { working = false }
                    do { try await auth.signIn() }
                    catch { errorText = error.localizedDescription }
                }
            } label: {
                if working {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 6)
                } else {
                    Text("Sign in with Spotify")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .padding(.horizontal, 40)
            Spacer()
        }
        .padding()
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            VinylScreen()
                .tabItem { Label("Player", systemImage: "music.note.list") }
            QueueView()
                .tabItem { Label("Queue", systemImage: "list.bullet") }
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            PlaylistsView()
                .tabItem { Label("Playlists", systemImage: "rectangle.stack") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

struct VinylScreen: View {
    @EnvironmentObject var vm: PlayerViewModel
    @EnvironmentObject var settings: SettingsStore
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @ObservedObject private var tintStore = TintStore.shared

    var body: some View {
        Group {
            if hSize == .regular {
                // Unfolded (inner landscape, regular): turntable+controls : side panel = 3 : 1
                GeometryReader { geo in
                    HStack(spacing: 12) {
                        stageColumn
                            .frame(width: geo.size.width * 0.74)
                        UpNextPanel(vm: vm)
                            .frame(width: geo.size.width * 0.26 - 12)
                    }
                }
            } else if vSize == .compact {
                // v0.4 folded landscape (outer, short): stage + vertical queue column
                HStack(spacing: 10) {
                    stageColumn
                        .frame(maxWidth: .infinity)
                    if !vm.upNextIsEmpty {
                        QueueColumn(vm: vm)
                            .frame(width: 118)
                    }
                }
            } else {
                // v0.4 folded portrait (outer, tall): horizontal queue strip above the vinyl
                VStack(spacing: 4) {
                    QueueStrip(vm: vm)
                    stageColumn
                }
            }
        }
        .padding(.horizontal, 8)
        .background(
            (tintStore.tint ?? Color.black.opacity(0.001))
                .ignoresSafeArea()
                // Review #20 m3: the 0.5 s tint animation is scoped to the
                // background view ONLY — as an ancestor modifier it could
                // re-inject implicit animation into the turntable subtree
                // (the desync class v0.5.6 removed).
                .animation(.easeInOut(duration: 0.5), value: tintStore.tint)
        )
        .onChange(of: vm.track?.artworkURL) { newURL in
            tintStore.update(for: newURL, enabled: settings.tintEnabled)
        }
        .onChange(of: settings.tintEnabled) { enabled in
            tintStore.update(for: vm.track?.artworkURL, enabled: enabled)
        }
        .onAppear {
            tintStore.update(for: vm.track?.artworkURL, enabled: settings.tintEnabled)
        }
    }

    private var stageColumn: some View {
        VStack(spacing: 8) {
            // v0.5.1: 60 fps spin (was 30) — 30 fps reads as stutter next to
            // the now-smooth shelf animations. v0.5.2 (review 3, M3): pause
            // the clock when idle — arm/record are static and the scrub
            // preview is gesture-driven, so nothing visually regresses.
            // v0.6.5: keep it running during the swap choreography — the
            // arm lift/drop interpolation is clock-driven and the player is
            // paused throughout the swap.
            // v0.6.26 (owner: 60 fps jitters): clock raised to 120 Hz.
            // The panel promotion itself comes from the
            // CADisableMinimumFrameDurationOnPhone Info.plist key (Apple's
            // documented iPhone unlock — without it Core Animation caps
            // third-party animation at 60 Hz). spinAngle() is a pure
            // function of Date, so extra frames are pure smoothness.
            TimelineView(.animation(minimumInterval: 1.0 / 120.0,
                                    paused: !vm.isPlaying && vm.swapPhase == .idle)) { tl in
                VinylStage(vm: vm, now: tl.date)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ControlsView(vm: vm)
            // v0.3.2: no dead screen when nothing is playing — Spotify needs
            // an awake device, so offer the direct route there.
            if !vm.hasSession {
                StartMusicPanel()
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var auth: AuthManager
    @EnvironmentObject var settings: SettingsStore
    // v0.6.25 audit R4: was @EnvironmentObject — the whole settings list
    // re-rendered on every VM publish for ONE preview tile (v0.6.11
    // action-only pattern; the tile refreshes on the next body evaluation).
    private var vm: PlayerViewModel { PlayerViewModel.shared }

    private let tileColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        NavigationStack {
            List {
                Section {
                    groupTitle("Needle style")
                    LazyVGrid(columns: tileColumns, spacing: 10) {
                        ForEach(NeedleStyle.all, id: \.key) { style in
                            OptionTile(title: style.name,
                                       selected: settings.needleStyle == style.key,
                                       action: { settings.needleStyle = style.key }) {
                                needlePreview(style)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    groupTitle("Record style")
                    LazyVGrid(columns: tileColumns, spacing: 10) {
                        ForEach(RecordStyle.all) { rec in
                            OptionTile(title: rec.name,
                                       selected: settings.recordStyle == rec.key,
                                       action: { settings.recordStyle = rec.key }) {
                                recordPreview(rec.key)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    groupTitle("Spin direction")
                    LazyVGrid(columns: tileColumns, spacing: 10) {
                        ForEach(SpinDirection.all) { spin in
                            OptionTile(title: spin.name,
                                       selected: settings.spinDirection == spin.key,
                                       action: { settings.spinDirection = spin.key }) {
                                Image(systemName: spin.symbol)
                                    .font(.system(size: 24))
                                    .foregroundStyle(.primary)
                                    .frame(height: 34)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Toggle("Cover-tinted background", isOn: $settings.tintEnabled)
                    Toggle("Needle scratch between songs", isOn: $settings.scratchEnabled)
                    // v0.6.3: only relevant while the scratch is on.
                    if settings.scratchEnabled {
                        Picker("Scratch sound", selection: $settings.scratchSound) {
                            ForEach(ScratchSounds.all) { sound in
                                Text(sound.name).tag(sound.key)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                } header: {
                    Text("Customization")
                } footer: {
                    Text("The scratch sound plays from this app, so it only sounds while Vinyl Player is in the foreground.")
                }

                Section("Account") {
                    Button("Sign out of Spotify", role: .destructive) { auth.signOut() }
                }
                Section("About") {
                    LabeledContent("App", value: "Vinyl Player \(Config.appVersion)")
                    LabeledContent("Playback", value: "Spotify Web API (dev mode)")
                }
            }
            .navigationTitle("Settings")
            .scrollContentBackground(.hidden)   // v0.6.2: show the shared tint
            .tintedBackground()                 // v0.6.2: same background as the player
        }
    }

    private func groupTitle(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 0, trailing: 16))
    }

    /// Mini arm stroke mirroring the mockup's needle previews.
    private func needlePreview(_ n: NeedleStyle) -> some View {
        Path { p in
            p.move(to: CGPoint(x: 6, y: 20))
            if n.curve != 0 {
                p.addQuadCurve(to: CGPoint(x: 40, y: 8),
                               control: CGPoint(x: 23, y: 20 - 26 * n.curve))
            } else {
                p.addLine(to: CGPoint(x: 40, y: 8))
            }
        }
        .stroke(n.stroke, style: StrokeStyle(lineWidth: min(n.width, 10), lineCap: .round))
        .frame(width: 46, height: 26)
    }

    @ViewBuilder
    private func recordPreview(_ key: String) -> some View {
        Group {
            switch key {
            case RecordStyle.clearKey:
                Circle().fill(
                    RadialGradient(colors: [Color(hex: 0xA0AFB8).opacity(0.6), Color(hex: 0x3C4450).opacity(0.6)],
                                   center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: 34)
                )
            case RecordStyle.pictureKey:
                if let art = vm.track?.artworkURL {
                    // picture disc preview uses the current cover when known
                    ArtworkView(url: art, targetPx: 192).clipShape(Circle())
                } else {
                    Circle().fill(
                        LinearGradient(colors: [Color(hex: 0x3A1C71), Color(hex: 0xD76D77)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                }
            default:
                Circle().fill(
                    RadialGradient(colors: [Color(hex: 0x2A2A30), Color(hex: 0x0A0A0C)],
                                   center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: 34)
                )
            }
        }
        .frame(width: 34, height: 34)
    }
}

/// Titled option tile (mockup v15: horizontal tiles, 3 per row, selected highlighted).
private struct OptionTile<Preview: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var preview: () -> Preview

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                preview()
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.orange : Color.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? Color.orange.opacity(0.10) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? Color.orange : Color(white: 0.17), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

import SwiftUI
import UIKit
import AVFoundation
import CryptoKit

/// Build-wide switches for ASTRO iOS.
///
/// Everything a rebrand normally has to touch lives here, in one place:
/// the product name, whether the licence screen runs, and which repository
/// the update check talks to.
enum AppConfig {
    /// The login screen runs before the tabs and is verified on-device by
    /// `AstroLicenseGate` — no licence server is contacted, so a fresh install
    /// can always be unlocked with a valid key (`ASTRO-XXXX-XXXX-XXXX`).
    /// Set to `false` to boot straight into the tabs with no login at all.
    static let requiresActivation = true

    /// "owner/repo" used by the in-app update check. Empty on purpose: with no
    /// repository configured the check is a no-op instead of pointing users at
    /// somebody else's releases.
    static let updateRepository = ""

    static let displayName = "ASTRO iOS"
    static let tagline = "SUPER NOVA"
}

private enum SuperBuildStartupPolicy {
    static func isSupported(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        switch major {
        case 17:
            return true
        case 18:
            return minor < 7 || (minor == 7 && patch <= 1)
        case 26:
            return (minor == 6 && patch >= 2) || (minor == 7 && patch <= 2)
        case 27:
            if minor < 2 { return true }
            if minor == 2 { return patch <= 1 }
            return minor == 3 && build == "24C5037i"
        default:
            return false
        }
    }
}

struct ContentView: View {
    @AppStorage("robo.activated") private var activated = false
    @AppStorage("robo.licenseKey") private var licenseKey = ""
    @AppStorage("robo.maskedKey") private var maskedKey = ""
    @AppStorage("robo.expiresAt") private var expiresAtString = ""
    @AppStorage("robo.theme") private var themeKey = "red"
    @State private var selectedTab = 0
    @StateObject private var bannerPlayer = AstroBannerPlayer()
    @State private var isVerifyingLicense = true
    @State private var startupVersionSupported = true

    var body: some View {
        Group {
            if !startupVersionSupported {
                UnsupportedStartupVersionView()
            } else if isVerifyingLicense {
                LicenseVerificationGateView()
            } else if !activated && AppConfig.requiresActivation {
                KeyActivationView {
                    activated = true
                }
            } else {
                mainTabs
            }
        }
        .tint(AstroTheme.red)
        .preferredColorScheme(.dark)
        .id(themeKey)
        .environmentObject(bannerPlayer)
        .task {
            startupVersionSupported = SuperBuildStartupPolicy.isSupported(
                major: AppInfo.versionTuple.major,
                minor: AppInfo.versionTuple.minor,
                patch: AppInfo.versionTuple.patch,
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            )
            if startupVersionSupported {
                if AppConfig.requiresActivation {
                    await verifySavedLicenseOnLaunch()
                } else {
                    isVerifyingLicense = false
                }
            } else {
                bannerPlayer.stop()
            }
        }
    }

    private var mainTabs: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                FunctionsView()
                    .tag(0)

                AccountView(
                    maskedKey: maskedKey,
                    expiresAtString: expiresAtString,
                    onThemeChanged: restartAfterThemeChange,
                    onSignOut: {
                        activated = false
                        licenseKey = ""
                        maskedKey = ""
                        expiresAtString = ""
                        UserDefaults.standard.removeObject(forKey: "robo.accessToken")
                        UserDefaults.standard.removeObject(forKey: "robo.refreshToken")
                    }
                )
                .tag(1)

                LogsBackgroundView()
                    .tag(2)
            }
            .toolbar(.hidden, for: .tabBar)
            .background(Color.clear)
            .scrollContentBackground(.hidden)

            HStack(spacing: 20) {
                AstroBottomBarButton(
                    title: "Functions",
                    systemImage: "square.grid.2x2.fill",
                    isSelected: selectedTab == 0
                ) {
                    selectedTab = 0
                }

                AstroBottomBarButton(
                    title: "Account",
                    systemImage: "person.crop.circle",
                    isSelected: selectedTab == 1
                ) {
                    selectedTab = 1
                }

                AstroBottomBarButton(
                    title: "Logs",
                    systemImage: "text.alignleft",
                    isSelected: selectedTab == 2
                ) {
                    selectedTab = 2
                }
            }
            .frame(height: 62)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(AstroTheme.edgeGradient.opacity(0.75), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 20, x: 0, y: 10)
            )
            .padding(.horizontal, 26)
            .padding(.bottom, 6)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func restartAfterThemeChange() {
        bannerPlayer.stop()
        selectedTab = 0
        isVerifyingLicense = true
        Task { @MainActor in
            await verifySavedLicenseOnLaunch()
        }
    }

    @MainActor
    private func verifySavedLicenseOnLaunch() async {
        guard activated else {
            isVerifyingLicense = false
            return
        }

        guard !licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            activated = false
            maskedKey = ""
            expiresAtString = ""
            isVerifyingLicense = false
            return
        }

        do {
            // Offline restore — the key never leaves the device, so a fresh
            // launch works without a network connection or a licence server.
            let session = try AstroLicenseGate.restore()
            licenseKey = session.key
            maskedKey = session.maskedKey
            expiresAtString = AstroLicenseGate.isoString(session.expiresAt)
            isVerifyingLicense = false
        } catch {
            bannerPlayer.stop()
            activated = false
            maskedKey = ""
            expiresAtString = ""
            isVerifyingLicense = false
        }
    }
}

private struct UnsupportedStartupVersionView: View {
    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 56, weight: .semibold))
                    .foregroundStyle(AstroTheme.red)

                Text("Unsupported iOS version")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Entry is not available for this iOS version.")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)

                Text("Please use another supported iOS version, or use the main ASTRO iOS build.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                Text("This is the Super Build for supported Super iOS versions.")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AstroTheme.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)

                Text("Supported: iOS 17.x • 18.0–18.7.1 • 26.6.2–26.7.2 • 27.0–27.2 • 27.3 Beta 1")
                    .font(.caption.monospaced())
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
            .padding(28)
        }
        .preferredColorScheme(.dark)
    }
}

private struct LicenseVerificationGateView: View {
    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            VStack(spacing: 18) {
                ProgressView()
                    .tint(AstroTheme.red)
                    .scaleEffect(1.2)

                Text("ASTRO iOS")
                    .font(.system(size: 30, weight: .bold, design: .rounded))

                Text("Verifying license...")
                    .font(.headline)
                    .foregroundStyle(.white)

                Text("Checking your license and device binding before entry.")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            }
            .padding(28)
        }
    }
}

private struct StartupUpdateGateView: View {
    let update: AstroAPI.StartupUpdate?
    let isChecking: Bool
    let onDownload: () -> Void
    let onRetry: () -> Void

    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer()

                Image(systemName: isChecking ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(AstroTheme.red)

                Text("ASTRO iOS")
                    .font(.largeTitle.weight(.bold))

                if isChecking {
                    Text("Checking online content...")
                        .font(.headline)
                        .foregroundStyle(.white)

                    ProgressView()
                        .tint(AstroTheme.red)
                } else {
                    Text("UPDATE REQUIRED")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(AstroTheme.red)

                    Text(update?.name.isEmpty == false ? update!.name : "A required online update is available.")
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    if let version = update?.version, !version.isEmpty {
                        Text("Version \\(version)")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                    }

                    Text("You must download and install this update before continuing to the app.")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)

                    if update?.url != nil {
                        Button(action: onDownload) {
                            Text("DOWNLOAD")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(
                                    AstroTheme.red,
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                                )
                        }
                    } else {
                        Text("Update download link is not available from the server.")
                            .font(.footnote)
                            .foregroundStyle(AstroTheme.red)
                            .multilineTextAlignment(.center)
                    }

                    Button("Check Again", action: onRetry)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AstroTheme.red)
                }

                Spacer()
            }
            .padding(24)
        }
    }
}

// MARK: - Theme

struct AstroBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    AstroTheme.backgroundTop,
                    Color(red: 0.063, green: 0.051, blue: 0.157),
                    AstroTheme.backgroundBottom
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [AstroTheme.violet.opacity(0.34), .clear],
                center: UnitPoint(x: 0.12, y: 0.02),
                startRadius: 0,
                endRadius: 460
            )

            RadialGradient(
                colors: [AstroTheme.cyan.opacity(0.20), .clear],
                center: UnitPoint(x: 0.95, y: 0.62),
                startRadius: 0,
                endRadius: 400
            )

            RadialGradient(
                colors: [AstroTheme.magenta.opacity(0.12), .clear],
                center: UnitPoint(x: 0.1, y: 0.95),
                startRadius: 0,
                endRadius: 320
            )
        }
        .allowsHitTesting(false)
    }
}

enum AstroTheme {
    enum Theme: String, CaseIterable, Identifiable {
        case red, blue, gold, orange, green

        var id: String { rawValue }

        /// Display names are cosmic now: the raw values stay as they are so
        /// the stored selection (`robo.theme`) and the bundle resources
        /// (`banner-<raw>.mov`) keep working across the rebrand.
        var title: String {
            switch self {
            case .red: return "Nova"
            case .blue: return "Nebula"
            case .gold: return "Solar"
            case .orange: return "Flare"
            case .green: return "Aurora"
            }
        }

        var subtitle: String {
            switch self {
            case .red: return "Violet"
            case .blue: return "Azure"
            case .gold: return "Amber"
            case .orange: return "Rose"
            case .green: return "Mint"
            }
        }

        var bannerResourceName: String {
            "banner-\(rawValue)"
        }
    }

    static var selected: Theme {
        Theme(rawValue: UserDefaults.standard.string(forKey: "robo.theme") ?? "red") ?? .red
    }

    /// The accent of the selected theme. Kept under the historical name so the
    /// existing call sites stay untouched.
    static var red: Color {
        color(for: selected)
    }

    static let green = Color(red: 0.24, green: 0.90, blue: 0.68)
    static let violet = Color(red: 0.58, green: 0.40, blue: 1.00)
    static let cyan = Color(red: 0.22, green: 0.80, blue: 0.98)
    static let magenta = Color(red: 1.00, green: 0.38, blue: 0.66)

    /// Accent → cyan sweep used for headlines, chips and selection states.
    static var gradient: LinearGradient {
        LinearGradient(
            colors: [red, cyan],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Softer variant for strokes and glows.
    static var edgeGradient: LinearGradient {
        LinearGradient(
            colors: [
                red.opacity(0.72),
                violet.opacity(0.42),
                cyan.opacity(0.34),
                Color.white.opacity(0.06)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func color(for theme: Theme) -> Color {
        switch theme {
        case .red:
            return Color(red: 0.58, green: 0.40, blue: 1.00)
        case .blue:
            return Color(red: 0.29, green: 0.66, blue: 0.99)
        case .gold:
            return Color(red: 0.98, green: 0.74, blue: 0.32)
        case .orange:
            return Color(red: 1.00, green: 0.38, blue: 0.66)
        case .green:
            return Color(red: 0.24, green: 0.90, blue: 0.68)
        }
    }

    static let backgroundTop = Color(red: 0.043, green: 0.043, blue: 0.094)
    static let backgroundBottom = Color(red: 0.016, green: 0.016, blue: 0.039)
}

@MainActor
private final class AstroBannerPlayer: ObservableObject {
    let player = AVPlayer()
    private var currentTheme: AstroTheme.Theme?
    private var endObserver: NSObjectProtocol?

    init() {
        configureAudio()
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  notification.object as? AVPlayerItem === self.player.currentItem else { return }
            self.player.seek(to: .zero)
            self.player.play()
        }
    }

    deinit {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    func syncTheme() {
        let theme = AstroTheme.selected
        guard theme != currentTheme else {
            if player.timeControlStatus != .playing {
                player.play()
            }
            return
        }

        currentTheme = theme
        guard let url = Bundle.main.url(
            forResource: theme.bannerResourceName,
            withExtension: "mov"
        ) else {
            player.replaceCurrentItem(with: nil)
            return
        }

        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.actionAtItemEnd = .none
        player.play()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentTheme = nil
    }

    private func configureAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            // Video remains usable even if the audio session cannot be configured.
        }
    }
}

private struct BannerVideoView: View {
    @EnvironmentObject private var bannerPlayer: AstroBannerPlayer

    var body: some View {
        PlayerLayerView(player: bannerPlayer.player)
            .clipped()
            .onAppear {
                bannerPlayer.syncTheme()
                bannerPlayer.player.play()
            }
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerContainer {
        let view = PlayerLayerContainer()
        view.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerContainer, context: Context) {
        uiView.player = player
    }
}

private final class PlayerLayerContainer: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    private var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    var player: AVPlayer? {
        get { playerLayer.player }
        set {
            playerLayer.player = newValue
            playerLayer.videoGravity = .resizeAspectFill
        }
    }
}

private struct StarField: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: reduceMotion ? 1 : 0.05)) { timeline in
                Canvas { context, size in
                    let seed = Int(timeline.date.timeIntervalSince1970 * 10) % 240
                    let count = 52
                    for index in 0..<count {
                        let xSeed = CGFloat((index * 47 + seed * 3) % 997) / 997
                        let baseY = CGFloat((index * 83) % 1200) / 1200
                        let speed = CGFloat((index % 5) + 1) / 5
                        let y = ((baseY + (reduceMotion ? 0 : phaseOffset(index: index, speed: speed)))
                            .truncatingRemainder(dividingBy: 1)) * size.height
                        let point = CGPoint(x: xSeed * size.width, y: y)
                        let isBright = index % 7 == 0
                        let radius: CGFloat = isBright ? 1.6 : 0.8
                        let rect = CGRect(x: point.x, y: point.y, width: radius, height: radius)
                        let tint: Color
                        switch index % 9 {
                        case 0: tint = AstroTheme.cyan.opacity(0.85)
                        case 3: tint = AstroTheme.violet.opacity(0.90)
                        case 6: tint = AstroTheme.magenta.opacity(0.55)
                        default: tint = Color.white.opacity(0.72)
                        }
                        if isBright {
                            let halo = rect.insetBy(dx: -radius * 2, dy: -radius * 2)
                            context.fill(Path(ellipseIn: halo), with: .color(tint.opacity(0.14)))
                        }
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(tint)
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { phase = true }
        .accessibilityHidden(true)
    }

    private func phaseOffset(index: Int, speed: CGFloat) -> CGFloat {
        phase ? CGFloat(index % 13) * 0.003 * speed : 0
    }
}

private struct TransparentBanner<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.clear)
            content()
        }
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AstroTheme.edgeGradient, lineWidth: 1)
        )
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.055),
                            Color.white.opacity(0.015)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .shadow(color: AstroTheme.red.opacity(0.20), radius: 22, x: 0, y: 12)
    }
}

// MARK: - Functions

private struct FunctionsView: View {
    var body: some View {
        NavigationStack {
            ZStack {
                AstroBackground().ignoresSafeArea()
                StarField().ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        TransparentBanner {
                            BannerVideoView()
                                .frame(height: 190)
                                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .frame(height: 190)
                        .accessibilityLabel("Theme banner video")

                        HStack(spacing: 8) {
                            Capsule()
                                .fill(AstroTheme.gradient)
                                .frame(width: 18, height: 3)

                            Text("SELECT APP")
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .tracking(1.8)
                                .foregroundStyle(.white)

                            Spacer(minLength: 0)
                        }

                        OnlineAppSelectionCard(
                            title: "Free Fire",
                            subtitle: "Online injectors",
                            category: "free_fire_india",
                            iconName: "freefire.jpeg"
                        )

                        OnlineAppSelectionCard(
                            title: "Free Fire Max",
                            subtitle: "Online injectors",
                            category: "pubg_mobile",
                            iconName: "freefiremax.jpeg"
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 92)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct OnlineAppSelectionCard: View {
    let title: String
    let subtitle: String
    let category: String
    let iconName: String

    var body: some View {
        NavigationLink {
            OnlineAppDetailView(appName: title, category: category)
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.clear)
                    AstroAppIconResourceView(resourceName: iconName)
                        .frame(width: 44, height: 44)
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }

                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(AstroTheme.edgeGradient, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct OnlineAppDetailView: View {
    let appName: String
    let category: String

    @State private var packages: [AstroOnlinePackage] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    TransparentBanner {
                        BannerVideoView()
                             .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .frame(height: 190)

                    Text(appName)
                        .font(.title2.weight(.bold))
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text("ONLINE INJECTORS")
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if isLoading {
                        ProgressView()
                            .tint(AstroTheme.red)
                            .padding(.vertical, 30)
                    } else if packages.isEmpty {
                        TransparentBanner {
                            VStack(spacing: 7) {
                                Text("No injectors available")
                                    .font(.headline)
                                Text(errorMessage ?? "No available injectors were returned by the server.")
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(18)
                        }
                    } else {
                        ForEach(packages) { package in
                            NavigationLink {
                                OnlinePatchDetailView(package: package)
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(package.name)
                                            .font(.headline.weight(.semibold))
                                            .foregroundStyle(.white)
                                        if !package.description.isEmpty {
                                            Text(package.description)
                                                .font(.subheadline)
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .stroke(AstroTheme.edgeGradient, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle(appName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { await loadPatches() }
    }

    private func loadPatches() async {
        isLoading = true
        errorMessage = nil
        do {
            packages = try await AstroAPI.fetchPatchPackages(category: category, appName: appName)
        } catch {
            packages = []
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

private struct OnlinePatchDetailView: View {
    let package: AstroOnlinePackage

    @EnvironmentObject private var patchStore: PatchProjectStore
    @State private var project: PatchProject?
    @State private var isDownloading = false
    @State private var isOn = false
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var operationStartedAt: Date?
    @State private var operationKind: OperationKind?
    @State private var showRestoreAnyway = false
    @State private var changedPaths: [String] = []
    @State private var anotherAppliedProjectName: String?

    private enum OperationKind {
        case inject
        case restore
    }

    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    TransparentBanner {
                        BannerVideoView()
                             .frame(height: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .frame(height: 190)

                    VStack(spacing: 10) {
                        Text(package.name)
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .frame(maxWidth: .infinity)

                    if let project {
                        Button {
                            if isOn {
                                restore()
                            } else {
                                apply()
                            }
                        } label: {
                            Text(isOn ? "RESTORE" : "INJECT")
                                .font(.system(size: 22, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 17)
                                .background(
                                    isOn ? Color.red : Color.green,
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                                )
                        }
                        .disabled(isBusy)

                        if project.rules.isEmpty {
                            Text("Injector is ready.")
                                .font(.footnote)
                                .foregroundStyle(.white)
                        }
                    } else {
                        TransparentBanner {
                            VStack(spacing: 12) {
                                Image(systemName: anotherAppliedProjectName == nil ? "arrow.down.circle" : "arrow.uturn.left.circle")
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(AstroTheme.red)

                                if let anotherAppliedProjectName {
                                    Text("Restore current patch first")
                                        .font(.headline)

                                    Text("\(anotherAppliedProjectName) is currently marked as applied. Restore it before injecting a different patch.")
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                        .multilineTextAlignment(.center)

                                    Text("The existing applied state is not removed automatically.")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.7))
                                        .multilineTextAlignment(.center)
                                } else {
                                    Text("Ready to inject")
                                        .font(.headline)

                                    Text("Fetch the latest online package and import it for this patch.")
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                        .multilineTextAlignment(.center)

                                    Button {
                                        downloadAndInstall()
                                    } label: {
                                        Group {
                                            if isDownloading {
                                                ProgressView().tint(.white)
                                            } else {
                                                Text("INJECT")
                                            }
                                        }
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 14)
                                        .background(
                                            AstroTheme.red,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        )
                                    }
                                    .disabled(isDownloading)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(18)
                        }
                    }

                    if isBusy {
                        TransparentBanner {
                            VStack(spacing: 10) {
                                Text(operationKind == .restore ? "RESTORING" : "INJECTING")
                                    .font(.caption.weight(.bold))
                                    .tracking(1.1)

                                ProgressView()
                                    .tint(AstroTheme.red)
                                    .frame(maxWidth: .infinity)

                                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                                    let elapsed = max(0, context.date.timeIntervalSince(operationStartedAt ?? context.date))
                                    Text(String(format: "%.1f seconds", elapsed))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.white)
                                }
                            }
                            .padding(14)
                        }
                    }

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.green)
                            .multilineTextAlignment(.center)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(AstroTheme.red)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle(package.appName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            reloadInstalledProject()
        }
        .onAppear {
            isOn = project.map {
                DevicePatchService.latestReceipt(projectID: $0.id) != nil
            } ?? false
        }
        .alert("Restore Anyway", isPresented: $showRestoreAnyway) {
            Button("Restore Anyway", role: .destructive) {
                restore(allowChangedTargets: true)
            }
            Button("Cancel", role: .cancel) {
                isOn = true
            }
        }
    }

    private func reloadInstalledProject() {
        patchStore.reload()

        project = patchStore.items.first(where: {
            $0.origin?.packageIdentifier == package.id
        })?.project

        if let project {
            isOn = DevicePatchService.latestReceipt(projectID: project.id) != nil
        } else {
            isOn = false
        }

        anotherAppliedProjectName = patchStore.items
            .filter { $0.origin?.packageIdentifier != package.id }
            .compactMap { item -> String? in
                guard let itemProject = item.project,
                      DevicePatchService.latestReceipt(projectID: itemProject.id) != nil else {
                    return nil
                }
                return itemProject.name
            }
            .first
    }

    private func downloadAndInstall() {
        guard !isDownloading else { return }

        reloadInstalledProject()
        guard anotherAppliedProjectName == nil else {
            errorMessage = "Restore the currently applied patch before injecting another patch."
            return
        }

        isDownloading = true
        errorMessage = nil
        Task {
            do {
                let downloadedPatch = try await AstroAPI.downloadPackage(id: package.id, category: package.category)
                let data = downloadedPatch.data

                // A new online import replaces the stored library after all active patches
                // have already been restored by the guard above.
                guard patchStore.deleteAllStoredPackages() else {
                    throw AstroAPIError.server("Restore the currently applied patch before importing a new patch.")
                }

                let origin = PatchPackageOrigin(
                    repositoryName: "ASTRO Online",
                    repositoryURL: AstroAPI.baseURL.appendingPathComponent("v1/content/latest"),
                    packageIdentifier: package.id
                )

                guard patchStore.importPackage(
                    data: data,
                    password: nil,
                    origin: origin
                ) else {
                    throw AstroAPIError.server("Patch import is currently busy.")
                }

                for _ in 0..<80 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if !patchStore.isBusy { break }
                }

                await MainActor.run {
                    patchStore.reload()
                    project = patchStore.items.first(where: {
                        $0.origin?.packageIdentifier == package.id
                    })?.project
                    isDownloading = false
                    if project == nil {
                        errorMessage = "The package was downloaded, but it could not be installed."
                    }
                }
            } catch {
                await MainActor.run {
                    isDownloading = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func apply() {
        guard !isBusy, let project else {
            isOn = false
            return
        }

        isBusy = true
        errorMessage = nil
        statusMessage = nil
        operationStartedAt = Date()
        operationKind = .inject

        Task {
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try DevicePatchService.apply(project: project)
                }.value

                await MainActor.run {
                    isBusy = false
                    operationStartedAt = nil
                    operationKind = nil
                    isOn = true
                    statusMessage = "Patch applied successfully."
                }
                log("patch: applied \(project.name)")
            } catch {
                await MainActor.run {
                    isBusy = false
                    operationStartedAt = nil
                    operationKind = nil
                    isOn = false
                    errorMessage = error.localizedDescription
                }
                log("patch: apply failed \(project.name): \(error)")
            }
        }
    }

    private func restore(allowChangedTargets: Bool = false) {
        guard !isBusy, let project,
              let receipt = DevicePatchService.latestReceipt(projectID: project.id) else {
            return
        }

        isBusy = true
        errorMessage = nil
        statusMessage = nil
        operationStartedAt = Date()
        operationKind = .restore

        Task {
            do {
                let inspection = try await Task.detached(priority: .userInitiated) {
                    try DevicePatchService.inspectRestore(receipt: receipt)
                }.value

                if !allowChangedTargets && !inspection.changedTargets.isEmpty {
                    await MainActor.run {
                        changedPaths = inspection.changedTargets.map(\.displayPath)
                        isBusy = false
                        operationStartedAt = nil
                        operationKind = nil
                        showRestoreAnyway = true
                    }
                    return
                }

                try await Task.detached(priority: .userInitiated) {
                    try DevicePatchService.restore(
                        receipt: receipt,
                        allowChangedTargets: allowChangedTargets
                    )
                }.value

                await MainActor.run {
                    isBusy = false
                    operationStartedAt = nil
                    operationKind = nil
                    isOn = false
                    statusMessage = "Patch restored successfully."
                }
                log("patch: restored \(project.name)")
            } catch {
                await MainActor.run {
                    isBusy = false
                    operationStartedAt = nil
                    operationKind = nil
                    isOn = true
                    errorMessage = error.localizedDescription
                }
                log("patch: restore failed \(project.name): \(error)")
            }
        }
    }
}

private struct AppIconView: View {
    let bundleID: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.primary.opacity(0.07))
            Image(systemName: "app.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(AstroTheme.red)
        }
        .frame(width: 58, height: 58)
    }
}

// MARK: - Account

private struct AccountView: View {
    let maskedKey: String
    let expiresAtString: String
    let onThemeChanged: () -> Void
    let onSignOut: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        NavigationStack {
            ZStack {
                AstroBackground().ignoresSafeArea()
                StarField().ignoresSafeArea()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        statusBanner
                        aboutAppBanner
                        brandBanner
                        licenseBanner
                        themeBanner
                        Button(action: onSignOut) {
                            Text("Sign Out")
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(AstroTheme.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 92)
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var statusBanner: some View {
        TransparentBanner {
            VStack(alignment: .leading, spacing: 13) {
                statusRow(title: "iOS Protected", value: "Verified", good: true)
                statusRow(title: "Key", value: maskedKey.isEmpty ? "—" : maskedKey, good: true)
                statusRow(title: "Supported", value: "Yes", good: true)
                statusRow(title: "Latest iOS", value: AppInfo.osVersion, good: true)
            }
            .padding(18)
        }
    }

    private func statusRow(title: String, value: String, good: Bool) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.white)
            Spacer()
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(title == "Supported" && value == "Yes" ? AstroTheme.green : (good ? .primary : AstroTheme.red))
        }
    }

    private var aboutAppBanner: some View {
        TransparentBanner {
            VStack(alignment: .leading, spacing: 12) {
                Text("ABOUT APP")
                    .font(.caption.weight(.bold))
                    .tracking(1.2)
                    .foregroundStyle(.white)

                HStack {
                    Text("App Name")
                        .foregroundStyle(.white)
                    Spacer()
                    Text("ASTRO iOS")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }

                HStack {
                    Text("Version")
                        .foregroundStyle(.white)
                    Spacer()
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                }
            }
            .padding(18)
        }
    }

    private var brandBanner: some View {
        TransparentBanner {
            HStack(spacing: 10) {
                Text("ASTRO iOS")
                    .font(.title3.weight(.bold))
                Text("SUPER NOVA")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AstroTheme.green)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(AstroTheme.green.opacity(0.10), in: Capsule())
                    .overlay(Capsule().stroke(AstroTheme.green.opacity(0.65), lineWidth: 0.8))
                Spacer()
            }
            .padding(18)
        }
    }

    private var licenseBanner: some View {
        TransparentBanner {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = max(0, Int((expiryDate ?? context.date).timeIntervalSince(context.date)))
                VStack(spacing: 9) {
                    Text("LICENSE")
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white)

                    Text(formattedRemaining(remaining))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()

                    Text(remaining > 0 ? "ACTIVE" : "EXPIRED")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(remaining > 0 ? .green : AstroTheme.red)

                    Text("Expires \(formattedExpiry)")
                        .font(.subheadline.weight(.semibold))

                    Text("ASTRO iOS")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
        }
    }

    private var themeBanner: some View {
        TransparentBanner {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("THEME COLOR")
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(.white)
                    Spacer()
                    Text(AstroTheme.selected.title)
                        .font(.subheadline.weight(.semibold))
                }

                HStack(spacing: 12) {
                    ForEach(AstroTheme.Theme.allCases) { theme in
                        Button {
                            UserDefaults.standard.set(theme.rawValue, forKey: "robo.theme")
                            onThemeChanged()
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(AstroTheme.color(for: theme))
                                    .frame(width: 38, height: 38)
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                Color.black,
                                                lineWidth: AstroTheme.selected == theme ? 2.2 : 0.8
                                            )
                                    )
                                Text(theme.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(18)
        }
    }

    private var expiryDate: Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: expiresAtString) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: expiresAtString)
    }

    private var formattedExpiry: String {
        guard let date = expiryDate else {
            return "Unavailable"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MMM yyyy, hh:mm a"
        return formatter.string(from: date)
    }

    private func formattedRemaining(_ remaining: Int) -> String {
        guard remaining > 0 else { return "EXPIRED" }
        let days = remaining / 86400
        let hours = (remaining % 86400) / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60
        return String(format: "%dd %02dh %02dm %02ds", days, hours, minutes, seconds)
    }
}

// MARK: - Logs

private struct LogsBackgroundView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            StarField().ignoresSafeArea()

            LogView()
                .background(Color.clear)
                .scrollContentBackground(.hidden)
                .foregroundStyle(.white)
        }
        .background(Color.black)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Startup Update

private struct StartupUpdateView: View {
    @Binding var isChecking: Bool
    let update: AstroAPI.StartupUpdate?
    let onContinue: () -> Void
    @State private var didOpenUpdate = false

    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    Spacer(minLength: 70)

                    Text("ASTRO iOS")
                        .font(.system(size: 34, weight: .bold, design: .rounded))

                    Text("UPDATE")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AstroTheme.green)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(AstroTheme.green.opacity(0.10), in: Capsule())
                        .overlay(Capsule().stroke(AstroTheme.green.opacity(0.65), lineWidth: 0.8))

                    TransparentBanner {
                        VStack(spacing: 14) {
                            if isChecking {
                                ProgressView()
                                    .tint(AstroTheme.red)
                                Text("Checking for the latest update...")
                                    .font(.headline)
                                Text("Please wait.")
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                            } else if let update {
                                Text("UPDATE REQUIRED")
                                    .font(.caption.weight(.bold))
                                    .tracking(1.3)
                                    .foregroundStyle(AstroTheme.red)

                                Text(update.name.isEmpty ? "ASTRO iOS Update" : update.name)
                                    .font(.title2.weight(.bold))
                                    .multilineTextAlignment(.center)

                                if !update.version.isEmpty {
                                    Text("Version \(update.version)")
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                }

                                Text("Download and install the latest update before entering your license key.")
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.center)

                                if let url = update.url {
                                    Button {
                                        didOpenUpdate = true
                                        UIApplication.shared.open(url)
                                    } label: {
                                        Text(didOpenUpdate ? "Update Opened" : "Download & Install")
                                            .font(.headline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 14)
                                            .background(
                                                AstroTheme.red,
                                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            )
                                    }
                                } else {
                                    Text("The server did not provide an update download link.")
                                        .font(.footnote)
                                        .foregroundStyle(AstroTheme.red)
                                        .multilineTextAlignment(.center)
                                }

                                if didOpenUpdate || update.url == nil {
                                    Button("Continue to License") {
                                        onContinue()
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                }
                            } else {
                                Text("No Update Required")
                                    .font(.title2.weight(.bold))
                                Button("Continue to License") {
                                    onContinue()
                                }
                                .font(.headline.weight(.semibold))
                            }
                        }
                        .padding(20)
                    }

                    Spacer(minLength: 40)
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

// MARK: - License gate

/// Offline license login for ASTRO iOS.
///
/// The build no longer talks to a licensing server: the key is checked
/// on-device and the unlocked state lives in `UserDefaults` (`robo.activated`,
/// `robo.licenseKey`, `robo.maskedKey`, `robo.activatedAt`, `robo.expiresAt`).
/// The web control panel unlocks with the same demo key, so one key opens both.
enum AstroLicenseGate {
    enum Keys {
        static let activated = "robo.activated"
        static let licenseKey = "robo.licenseKey"
        static let maskedKey = "robo.maskedKey"
        static let activatedAt = "robo.activatedAt"
        static let expiresAt = "robo.expiresAt"
    }

    /// Shared with the demo console in the web panel.
    static let demoKey = "ASTRO-9F4D-7K2M-XQP8"
    static let prefix = "ASTRO"

    /// Flip to `true` to accept only keys whose last group matches the
    /// checksum of the first two groups. Left `false` on purpose: a self-signed
    /// personal build must never lock its own owner out over a typo.
    static let enforceChecksum = false

    enum Failure: LocalizedError, Equatable {
        case empty
        case malformed
        case checksum
        case expired
        case missing

        var errorDescription: String? {
            switch self {
            case .empty:
                return "Enter your key to continue."
            case .malformed:
                return "That key doesn't look right. Format: ASTRO-XXXX-XXXX-XXXX"
            case .checksum:
                return "This key failed the validity check. Re-check the characters."
            case .expired:
                return "This license has expired. Enter a new key."
            case .missing:
                return "No key stored on this device. Sign in again."
            }
        }
    }

    struct Session {
        let key: String
        let maskedKey: String
        let activatedAt: Date
        let expiresAt: Date
        let days: Int
    }

    /// No I / O / 0 / 1 — the characters people mistype when copying a key.
    private static let charset = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func isoString(_ date: Date) -> String {
        isoFormatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        if let date = isoFormatter.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    // MARK: normalising

    static func normalize(_ raw: String) -> String {
        var text = raw.uppercased()
        for separator in [" ", "_", "/", ".", "\u{00B7}", "\n", "\t"] {
            text = text.replacingOccurrences(of: separator, with: "-")
        }
        text = String(text.filter { $0 == "-" || $0 == "O" || charset.contains($0) })
        while text.contains("--") { text = text.replacingOccurrences(of: "--", with: "-") }
        while text.hasPrefix("-") { text.removeFirst() }
        while text.hasSuffix("-") { text.removeLast() }

        // Accept the forms people actually paste: with dashes, with a bare
        // 12-character body, or as one 16-character blob with the prefix glued
        // on. Everything is regrouped into PREFIX-XXXX-XXXX-XXXX.
        if !text.contains("-") {
            if text.hasPrefix(prefix), text.count == prefix.count + 12 {
                text = String(text.dropFirst(prefix.count))
            }
            if text.count == 12 {
                let parts = stride(from: 0, to: 12, by: 4).map { offset -> String in
                    let start = text.index(text.startIndex, offsetBy: offset)
                    let end = text.index(start, offsetBy: 4)
                    return String(text[start..<end])
                }
                text = ([prefix] + parts).joined(separator: "-")
            }
        }
        return text
    }

    static func groups(of key: String) -> [String] {
        normalize(key).split(separator: "-").map(String.init)
    }

    static func isWellFormed(_ key: String) -> Bool {
        let parts = groups(of: key)
        guard parts.count == 4, parts[0] == prefix else { return false }
        return parts.dropFirst().allSatisfy { part in
            part.count == 4 && part.allSatisfy { $0 == "O" || charset.contains($0) }
        }
    }

    static func expectedCheck(for body: String) -> String {
        let digest = Array(SHA256.hash(data: Data(body.utf8)))
        return String((0..<4).map { charset[Int(digest[$0]) % charset.count] })
    }

    static func mask(_ key: String) -> String {
        let parts = groups(of: key)
        guard parts.count == 4 else { return key }
        let dots: (String) -> String = { String(repeating: "•", count: $0.count) }
        return [parts[0], dots(parts[1]), dots(parts[2]), parts[3]].joined(separator: "-")
    }

    // MARK: duration

    static func durationDays(for key: String) -> Int {
        if key == demoKey { return 365 }
        let digest = Array(SHA256.hash(data: Data(key.utf8)))
        let tiers = [30, 90, 180]
        return tiers[Int(digest[0]) % tiers.count]
    }

    // MARK: activation

    static func activate(_ raw: String, now: Date = Date()) throws -> Session {
        let key = normalize(raw)
        guard !key.isEmpty else { throw Failure.empty }
        guard isWellFormed(key) else { throw Failure.malformed }

        if enforceChecksum, key != demoKey {
            let parts = groups(of: key)
            let body = parts[1] + parts[2]
            guard expectedCheck(for: body) == parts[3] else { throw Failure.checksum }
        }

        let days = durationDays(for: key)
        let expiresAt = Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: now)
            ?? now.addingTimeInterval(TimeInterval(days * 86_400))

        return Session(
            key: key,
            maskedKey: mask(key),
            activatedAt: now,
            expiresAt: expiresAt,
            days: days
        )
    }

    static func restore(
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) throws -> Session {
        let stored = (defaults.string(forKey: Keys.licenseKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stored.isEmpty else { throw Failure.missing }

        let key = normalize(stored)
        guard isWellFormed(key) else { throw Failure.malformed }

        let activatedAt = defaults.string(forKey: Keys.activatedAt).flatMap(date(from:)) ?? now
        let expiresAt = defaults.string(forKey: Keys.expiresAt).flatMap(date(from:))
            ?? (try? activate(key, now: activatedAt))?.expiresAt
            ?? activatedAt
        guard expiresAt > now else { throw Failure.expired }

        return Session(
            key: key,
            maskedKey: mask(key),
            activatedAt: activatedAt,
            expiresAt: expiresAt,
            days: durationDays(for: key)
        )
    }

    static func persist(_ session: Session, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: Keys.activated)
        defaults.set(session.key, forKey: Keys.licenseKey)
        defaults.set(session.maskedKey, forKey: Keys.maskedKey)
        defaults.set(isoString(session.activatedAt), forKey: Keys.activatedAt)
        defaults.set(isoString(session.expiresAt), forKey: Keys.expiresAt)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: Keys.activated)
        for key in [Keys.licenseKey, Keys.maskedKey, Keys.activatedAt, Keys.expiresAt] {
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: "robo.accessToken")
        defaults.removeObject(forKey: "robo.refreshToken")
    }
}

// MARK: - Login screen

private struct KeyActivationView: View {
    let onActivated: () -> Void

    @AppStorage("robo.licenseKey") private var licenseKey = ""
    @AppStorage("robo.maskedKey") private var maskedKey = ""
    @AppStorage("robo.activatedAt") private var activatedAtString = ""
    @AppStorage("robo.expiresAt") private var expiresAtString = ""
    @AppStorage("robo.accessToken") private var accessToken = ""
    @AppStorage("robo.refreshToken") private var refreshToken = ""

    @State private var key = ""
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var shake: CGFloat = 0
    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var canSubmit: Bool {
        !isWorking && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    var body: some View {
        ZStack {
            AstroBackground().ignoresSafeArea()
            StarField().ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 24) {
                    brandHeader
                    loginCard
                    footNote
                }
                .padding(.horizontal, 22)
                .padding(.top, 64)
                .padding(.bottom, 44)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            if key.isEmpty,
               let saved = UserDefaults.standard.string(forKey: AstroLicenseGate.Keys.licenseKey),
               !saved.isEmpty {
                key = saved
            }
            log("license: login screen shown")
        }
    }

    // MARK: header

    private var brandHeader: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [AstroTheme.violet, AstroTheme.magenta.opacity(0.88)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 94, height: 94)
                    .shadow(color: AstroTheme.violet.opacity(0.55), radius: 26, x: 0, y: 14)
                    .overlay(
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .stroke(Color.white.opacity(0.24), lineWidth: 1)
                    )

                Ellipse()
                    .stroke(Color.white.opacity(0.45), lineWidth: 1.4)
                    .frame(width: 68, height: 26)
                    .rotationEffect(.degrees(-22))

                Text("A")
                    .font(.system(size: 46, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.30), radius: 6, x: 0, y: 3)
            }
            .frame(height: 98)

            VStack(spacing: 9) {
                Text(AppConfig.displayName)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)

                HStack(spacing: 8) {
                    Text(AppConfig.tagline)
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(1.7)
                        .foregroundStyle(AstroTheme.green)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(AstroTheme.green.opacity(0.10), in: Capsule())
                        .overlay(Capsule().stroke(AstroTheme.green.opacity(0.55), lineWidth: 0.8))

                    Text("v\(appVersion)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.06), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                }
            }
        }
    }

    // MARK: card

    private var loginCard: some View {
        TransparentBanner {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AstroTheme.red)
                    Text("SIGN IN")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .tracking(2.0)
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("License key")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Enter the key you got with your purchase. It is checked on this device and never leaves it.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }

                keyField

                if let errorMessage {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                        Text(errorMessage)
                            .font(.footnote.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(AstroTheme.red)
                    .transition(.opacity)
                }

                activateButton

                Button {
                    key = AstroLicenseGate.demoKey
                    withAnimation(.easeOut(duration: 0.2)) { errorMessage = nil }
                    isFieldFocused = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                        Text("Use demo key")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.07), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
    }

    private var keyField: some View {
        HStack(spacing: 11) {
            Image(systemName: "key.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AstroTheme.red)

            TextField("ASTRO-XXXX-XXXX-XXXX", text: $key)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.go)
                .focused($isFieldFocused)
                .disabled(isWorking)
                .onSubmit(submit)
                .onChange(of: key) { _ in
                    if errorMessage != nil {
                        withAnimation(.easeOut(duration: 0.2)) { errorMessage = nil }
                    }
                }

            if !key.isEmpty && !isWorking {
                Button {
                    key = ""
                    withAnimation(.easeOut(duration: 0.2)) { errorMessage = nil }
                    isFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.42))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
        .background(
            Color.white.opacity(0.055),
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(
                    errorMessage == nil ? Color.white.opacity(0.13) : AstroTheme.red.opacity(0.85),
                    lineWidth: 1
                )
        )
        .offset(x: shake)
    }

    private var activateButton: some View {
        Button(action: submit) {
            HStack(spacing: 10) {
                if isWorking {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: "lock.open.fill")
                        .font(.footnote.weight(.bold))
                }
                Text(isWorking ? "Unlocking…" : "Unlock ASTRO iOS")
                    .font(.headline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(AstroTheme.gradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
            )
            .shadow(color: AstroTheme.red.opacity(0.45), radius: 18, x: 0, y: 10)
            .opacity(canSubmit ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private var footNote: some View {
        VStack(spacing: 6) {
            Text("Key is stored on this device · sign out from Account")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.44))
            Text("Need a key? Contact your seller · build \(appBuild)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.58))
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 8)
    }

    // MARK: actions

    private func submit() {
        guard !isWorking else { return }

        do {
            let session = try AstroLicenseGate.activate(key)

            isFieldFocused = false
            isWorking = true
            withAnimation(.easeOut(duration: 0.2)) { errorMessage = nil }

            licenseKey = session.key
            maskedKey = session.maskedKey
            activatedAtString = AstroLicenseGate.isoString(session.activatedAt)
            expiresAtString = AstroLicenseGate.isoString(session.expiresAt)
            accessToken = ""
            refreshToken = ""
            AstroLicenseGate.persist(session)

            log("license: accepted \(session.maskedKey) — valid for \(session.days) days")

            let feedback = UINotificationFeedbackGenerator()
            feedback.notificationOccurred(.success)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                isWorking = false
                onActivated()
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            withAnimation(.easeOut(duration: 0.18)) { errorMessage = message }
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            shakeOnce()
            log("license: rejected — \(message)")
        }
    }

    private func shakeOnce() {
        guard !reduceMotion else { return }
        let steps: [CGFloat] = [-11, 11, -7, 7, -3, 0]
        for (index, value) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.07 * Double(index + 1)) {
                withAnimation(.easeInOut(duration: 0.07)) { shake = value }
            }
        }
    }
}


// MARK: - API

private enum AstroAPI {    static let baseURL = URL(string: "https://shafaydashexternal.lovable.app")!
    static let productHeaderValue = "ASTRO"

    struct ActivationStart: Decodable {
        let activationID: String
        enum CodingKeys: String, CodingKey {
            case activationID = "activation_id"
        }
    }

    struct Profile: Decodable {
        let maskedKey: String
        let expiresAt: String
        enum CodingKeys: String, CodingKey {
            case maskedKey = "masked_key"
            case expiresAt = "expires_at"
        }
    }

    struct ActivationStatus: Decodable {
        let status: String
        let accessToken: String?
        let refreshToken: String?
        let credentials: Credentials?

        enum CodingKeys: String, CodingKey {
            case status
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case credentials
        }

        struct Credentials: Decodable {
            let profile: Profile
        }
    }

    struct ActivationResult {
        let maskedKey: String
        let expiresAt: String
        let accessToken: String?
        let refreshToken: String?
        let updateRequired: Bool
        let updateName: String
        let updateVersion: String
        let updateURL: URL?
    }

    struct StartupUpdate {
        let required: Bool
        let name: String
        let version: String
        let url: URL?
    }

    static func startupUpdate() async throws -> StartupUpdate {
        let data = try await latestContent()
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw AstroAPIError.invalidResponse
        }

        var found: StartupUpdate?
        findStartupUpdate(root, result: &found)
        return found ?? StartupUpdate(required: false, name: "", version: "", url: nil)
    }

    private static func findStartupUpdate(_ value: Any, result: inout StartupUpdate?) {
        guard result == nil else { return }

        if let object = value as? [String: Any] {
            let required = firstBool(object, keys: ["required_update", "update_required", "updateRequired"])
            let updateObject = (object["update"] as? [String: Any]) ?? (object["app_update"] as? [String: Any])
            let nestedRequired = firstBool(updateObject, keys: ["required", "required_update", "update_required", "updateRequired"])
            let isRequired = required ?? nestedRequired

            if isRequired == true {
                let source = updateObject ?? object
                let name = firstString(source, keys: ["name", "title", "update_name", "updateName", "update_title", "updateTitle"]) ?? "ASTRO iOS Update"
                let version = firstString(source, keys: ["version", "update_version", "updateVersion"]) ?? ""
                let urlString = firstString(source, keys: ["url", "download_url", "downloadUrl", "install_url", "installUrl", "update_url", "updateUrl"])
                result = StartupUpdate(required: true, name: name, version: version, url: urlString.flatMap(URL.init(string:)))
                return
            }

            for child in object.values {
                findStartupUpdate(child, result: &result)
                if result != nil { return }
            }
        } else if let array = value as? [Any] {
            for child in array {
                findStartupUpdate(child, result: &result)
                if result != nil { return }
            }
        }
    }

    static func latestContent() async throws -> Data {
        var request = makeRequest(path: "v1/content/latest")
        request.httpMethod = "GET"
        return try await sendData(request)
    }

    static func fetchPatchPackages(category: String, appName: String) async throws -> [AstroOnlinePackage] {
        let options = try await fetchPatchManifest(category: category)

        return options.compactMap { option in
            guard option.available else { return nil }
            guard option.hasFile || option.downloadURL != nil else { return nil }

            return AstroOnlinePackage(
                id: option.id,
                appName: appName,
                name: option.name,
                description: option.description,
                version: option.version,
                bundleID: option.bundleID,
                category: category
            )
        }
    }

    private struct ParsedPatchOption {
        let id: String
        let category: String
        let name: String
        let description: String
        let version: String
        let bundleID: String?
        let available: Bool
        let hasFile: Bool
        let downloadURL: URL?
        let raw: [String: Any]
    }

    private static func fetchPatchManifest(category: String) async throws -> [ParsedPatchOption] {
        guard var components = URLComponents(
            string: "https://shafaykeyauthadmin.lovable.app/api/public/v1/patch/options"
        ) else {
            throw AstroAPIError.invalidResponse
        }
        components.queryItems = [URLQueryItem(name: "category", value: category)]
        guard let url = components.url else {
            throw AstroAPIError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AstroAPIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AstroAPIError.server("Patch options request failed (HTTP \(http.statusCode)).")
        }
        guard !data.isEmpty else {
            throw AstroAPIError.server("The patch server returned an empty response.")
        }

        let json = try JSONSerialization.jsonObject(with: data)
        var dictionaries: [[String: Any]] = []

        func walk(_ value: Any) {
            if let object = value as? [String: Any] {
                dictionaries.append(object)
                object.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }

        walk(json)

        var result: [ParsedPatchOption] = []
        var seen = Set<String>()

        for object in dictionaries {
            guard let id = firstString(object, keys: [
                "id", "option_id", "optionId", "patch_id", "patchId"
            ]),
            let name = firstString(object, keys: [
                "name", "title", "display_name", "displayName"
            ]) else {
                continue
            }

            let available = firstBool(object, keys: [
                "available", "is_available", "isAvailable", "enabled", "active"
            ]) ?? true

            guard available else { continue }

            let directURL = firstString(object, keys: [
                "download_url", "downloadUrl", "file_url", "fileUrl",
                "download", "url"
            ]).flatMap(URL.init(string:))

            let nestedURL = findDownloadURL(in: object)
            let downloadURL = directURL ?? nestedURL

            let hasFile = firstBool(object, keys: [
                "has_file", "hasFile", "file_available", "fileAvailable"
            ]) ?? (downloadURL != nil)

            guard hasFile || downloadURL != nil else { continue }

            let categoryName = firstString(object, keys: [
                "category", "category_name", "categoryName"
            ]) ?? category

            let key = categoryName + "|" + id
            guard seen.insert(key).inserted else { continue }

            result.append(
                ParsedPatchOption(
                    id: id,
                    category: categoryName,
                    name: name,
                    description: firstString(object, keys: [
                        "description", "details", "summary"
                    ]) ?? "",
                    version: firstString(object, keys: [
                        "version", "patch_version", "patchVersion"
                    ]) ?? "",
                    bundleID: firstString(object, keys: [
                        "bundle_id", "bundleID", "bundleId"
                    ]),
                    available: true,
                    hasFile: hasFile,
                    downloadURL: downloadURL,
                    raw: object
                )
            )
        }

        guard !result.isEmpty else {
            throw AstroAPIError.server("No downloadable patches are available for \(category).")
        }

        return result
    }

    private static func findDownloadURL(in value: Any) -> URL? {
        if let object = value as? [String: Any] {
            for key in ["download_url", "downloadUrl", "file_url", "fileUrl", "download", "url"] {
                if let string = object[key] as? String,
                   let url = URL(string: string),
                   url.scheme?.lowercased() == "https" {
                    return url
                }
            }

            for child in object.values {
                if let url = findDownloadURL(in: child) {
                    return url
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let url = findDownloadURL(in: child) {
                    return url
                }
            }
        }

        return nil
    }

    struct DownloadedPatch {
        let data: Data
        let localURL: URL
    }

    static func downloadPackage(id: String, category: String) async throws -> DownloadedPatch {
        let options = try await fetchPatchManifest(category: category)

        guard let option = options.first(where: { $0.id == id }) else {
            throw AstroAPIError.server("Patch is no longer available.")
        }

        guard let downloadURL = option.downloadURL else {
            throw AstroAPIError.server("The patch file is not available from the server.")
        }

        var downloadRequest = URLRequest(url: downloadURL)
        downloadRequest.httpMethod = "GET"
        downloadRequest.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        downloadRequest.cachePolicy = .reloadIgnoringLocalCacheData

        let (patchData, patchResponse) = try await URLSession.shared.data(for: downloadRequest)

        guard let patchHTTP = patchResponse as? HTTPURLResponse,
              (200..<300).contains(patchHTTP.statusCode) else {
            throw AstroAPIError.server("Patch download failed (HTTP \((patchResponse as? HTTPURLResponse)?.statusCode ?? 0)).")
        }

        guard !patchData.isEmpty else {
            throw AstroAPIError.server("The patch file returned by the server is empty.")
        }

        let cacheDirectory = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let localURL = cacheDirectory.appendingPathComponent("active_patch.astro")

        if FileManager.default.fileExists(atPath: localURL.path) {
            try FileManager.default.removeItem(at: localURL)
        }

        try patchData.write(to: localURL, options: .atomic)

        return DownloadedPatch(data: patchData, localURL: localURL)
    }

    static func downloadUpdate(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw AstroAPIError.server("The optional update download failed.")
        }

        guard !data.isEmpty else {
            throw AstroAPIError.server("The optional update download was empty.")
        }

        // Keep the downloaded update available locally for the app's update
        // handler. iOS does not permit a third-party app to silently install
        // another IPA, so installation itself must be handled by the server's
        // supported update mechanism.
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AstroIOS-update-\(UUID().uuidString)")
        try data.write(to: fileURL, options: .atomic)

        return data
    }

    static func requestWritePermit() async throws {
        var request = makeRequest(path: "api/v1/write-permit", authenticated: true)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        _ = try await sendData(request)
    }

    static func activate(key: String) async throws -> ActivationResult {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw AstroAPIError.server("Please enter a license key.")
        }

        guard let url = URL(string: "https://shafaykeyauthadmin.lovable.app/api/public/v1/verify-license") else {
            throw AstroAPIError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let deviceID = await UIDevice.current.identifierForVendor?.uuidString ?? ""
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "key": trimmedKey,
            "device_id": deviceID,
            "product_identifier": "freefire"
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AstroAPIError.invalidResponse
        }

        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if http.statusCode == 403 || (object?["error"] as? String) == "device_limit_reached" {
            throw AstroAPIError.server("Key is already bound to another device.")
        }

        guard (200..<300).contains(http.statusCode) else {
            let message = firstString(object, keys: ["message", "error", "detail"])
            throw AstroAPIError.server(message ?? "License verification failed.")
        }

        guard object?["success"] as? Bool == true else {
            let message = firstString(object, keys: ["message", "error", "detail"])
            throw AstroAPIError.server(message ?? "License verification failed.")
        }

        let status = firstString(object, keys: ["status"])?.lowercased() ?? ""
        guard status.isEmpty || status == "active" || status == "valid" else {
            throw AstroAPIError.server("License is not active.")
        }

        let expiresAt = firstString(object, keys: ["expires_at", "expiresAt"]) ?? ""
        let maskedKey = maskLicenseKey(trimmedKey)

        return ActivationResult(
            maskedKey: maskedKey,
            expiresAt: expiresAt,
            accessToken: nil,
            refreshToken: nil,
            updateRequired: false,
            updateName: "",
            updateVersion: "",
            updateURL: nil
        )
    }

    private static func maskLicenseKey(_ key: String) -> String {
        let parts = key.split(separator: "-").map(String.init)
        guard parts.count >= 2 else {
            return key.count > 8 ? String(key.prefix(4)) + "••••" + String(key.suffix(4)) : key
        }
        return parts.enumerated().map { index, part in
            index == 0 || index == parts.count - 1 ? part : String(repeating: "•", count: part.count)
        }.joined(separator: "-")
    }

    private static func firstString(
        _ dictionary: [String: Any]?,
        keys: [String]
    ) -> String? {
        guard let dictionary else { return nil }
        for key in keys {
            guard let value = dictionary[key] else { continue }
            if let string = value as? String {
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            if let number = value as? NSNumber {
                return number.stringValue
            }
        }
        return nil
    }

    private static func firstBool(
        _ dictionary: [String: Any]?,
        keys: [String]
    ) -> Bool? {
        guard let dictionary else { return nil }
        for key in keys {
            guard let value = dictionary[key] else { continue }
            if let bool = value as? Bool { return bool }
            if let number = value as? NSNumber { return number.boolValue }
            if let string = value as? String {
                switch string.lowercased() {
                case "true", "1", "yes", "required": return true
                case "false", "0", "no", "none": return false
                default: break
                }
            }
        }
        return nil
    }

    private static func makeRequest(
        path: String,
        authenticated: Bool = false
    ) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.setValue(productHeaderValue, forHTTPHeaderField: "x-vita-product")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        if authenticated,
           let token = UserDefaults.standard.string(forKey: "robo.accessToken"),
           !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        return request
    }

    private static func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data = try await sendData(request)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AstroAPIError.invalidResponse
        }
    }

    private static func sendData(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw AstroAPIError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let error = object["error"] as? String, !error.isEmpty {
                    throw AstroAPIError.server(error)
                }
                if let message = object["message"] as? String, !message.isEmpty {
                    throw AstroAPIError.server(message)
                }
                if let detail = object["detail"] as? String, !detail.isEmpty {
                    throw AstroAPIError.server(detail)
                }
            }

            throw AstroAPIError.server("HTTP \(http.statusCode)")
        }

        return data
    }
}

private struct AstroOnlinePackage: Identifiable, Hashable {
    let id: String
    let appName: String
    let name: String
    let description: String
    let version: String
    let bundleID: String?
    let category: String

    init(
        id: String,
        appName: String,
        name: String,
        description: String,
        version: String,
        bundleID: String?,
        category: String = ""
    ) {
        self.id = id
        self.appName = appName
        self.name = name
        self.description = description
        self.version = version
        self.bundleID = bundleID
        self.category = category
    }
}


@MainActor
private final class AstroOnlineContentStore: ObservableObject {
    @Published private(set) var packages: [AstroOnlinePackage] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var didRefresh = false

    func refreshIfNeeded() {
        guard !didRefresh else { return }
        didRefresh = true
        refresh()
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil

        Task {
            do {
                let normal = try await Self.fetchOptions(category: "free_fire_india")
                let max = try await Self.fetchOptions(category: "pubg_mobile")
                let packages = Self.makePackages(normal: normal, max: max)

                await MainActor.run {
                    self.packages = packages
                    self.isLoading = false
                    if packages.isEmpty {
                        self.errorMessage = "No available patches were returned by the server."
                    }
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private struct PatchOption {
        let id: String
        let category: String
        let name: String
        let description: String
        let available: Bool
        let hasFile: Bool
    }

    private static func fetchOptions(category: String) async throws -> [PatchOption] {
        guard let url = URL(string: "https://shafaykeyauthadmin.lovable.app/api/public/v1/patch/options?category=\(category)") else {
            throw AstroAPIError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw AstroAPIError.server("Patch options request failed.")
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let categories = root["categories"] as? [[String: Any]] else {
            throw AstroAPIError.invalidResponse
        }

        var result: [PatchOption] = []
        for categoryObject in categories {
            let categoryName = (categoryObject["category"] as? String) ?? category
            let options = (categoryObject["options"] as? [[String: Any]]) ?? []
            for option in options {
                guard let id = option["id"] as? String,
                      let name = option["name"] as? String else { continue }
                result.append(
                    PatchOption(
                        id: id,
                        category: categoryName,
                        name: name,
                        description: option["description"] as? String ?? "",
                        available: option["available"] as? Bool ?? false,
                        hasFile: option["has_file"] as? Bool ?? false
                    )
                )
            }
        }
        return result
    }

    private static func makePackages(normal: [PatchOption], max: [PatchOption]) -> [AstroOnlinePackage] {
        let normalPackages = normal.filter { $0.available && $0.hasFile }.map {
            AstroOnlinePackage(
                id: $0.id,
                appName: "Free Fire Normal",
                name: $0.name,
                description: $0.description,
                version: "",
                bundleID: nil
            )
        }

        let maxPackages = max.filter { $0.available && $0.hasFile }.map {
            AstroOnlinePackage(
                id: $0.id,
                appName: "Free Fire MAX",
                name: $0.name,
                description: $0.description,
                version: "",
                bundleID: nil
            )
        }

        return normalPackages + maxPackages
    }
}

private enum AstroAPIError: LocalizedError {
    case invalidResponse
    case invalidChallenge
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "The server returned an invalid response."
        case .invalidChallenge:
            return "The activation server returned an invalid challenge."
        case .server(let message):
            return message
        }
    }
}

private struct AstroBottomBarButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)

                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .tracking(0.4)
            }
            .foregroundStyle(
                isSelected
                    ? AnyShapeStyle(AstroTheme.gradient)
                    : AnyShapeStyle(Color.white.opacity(0.60))
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Capsule(style: .continuous)
                        .fill(AstroTheme.red.opacity(0.16))
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(AstroTheme.edgeGradient, lineWidth: 1)
                        )
                        .shadow(color: AstroTheme.red.opacity(0.35), radius: 12, x: 0, y: 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AstroAppIconResourceView: View {
    let resourceName: String

    var body: some View {
        Group {
            if let image = loadImage() {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "app.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(AstroTheme.red)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.6)
        )
    }

    private func loadImage() -> UIImage? {
        let ns = resourceName as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension.isEmpty ? nil : ns.pathExtension

        if let url = Bundle.main.url(forResource: base, withExtension: ext) {
            return UIImage(contentsOfFile: url.path)
        }

        if let url = Bundle.main.url(forResource: resourceName, withExtension: nil) {
            return UIImage(contentsOfFile: url.path)
        }

        return nil
    }
}
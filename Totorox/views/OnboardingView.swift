import SwiftUI

private enum OnboardingStep: Int, CaseIterable {
    case language = 0
    case versions = 1

    var next: OnboardingStep? { Self(rawValue: rawValue + 1) }
    var prev: OnboardingStep? { Self(rawValue: rawValue - 1) }
}

private enum OnboardingNavigationDirection {
    case forward
    case backward
}

private struct VersionCardContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct SupportedIOSVersionItem: Identifiable {
    let id: String
    let title: String
    let rangeText: String?
    let isFullBadge: Bool
}

struct OnboardingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.systemDefault.rawValue
    @State private var step: OnboardingStep = .language
    @State private var navigationDirection: OnboardingNavigationDirection = .forward
    @State private var versionContentHeight: CGFloat = 0
    var onComplete: () -> Void

    @ScaledMetric(relativeTo: .title2) private var heroTitleSize: CGFloat = 26
    @ScaledMetric(relativeTo: .body) private var languageTitleSize: CGFloat = 15
    @ScaledMetric(relativeTo: .headline) private var versionTitleSize: CGFloat = 18
    @ScaledMetric(relativeTo: .caption) private var versionRangeSize: CGFloat = 12

    private var language: AppLanguage { AppLanguage(rawValue: languageCode) ?? .english }
    private var motionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.24)
    }

    private var versionGridColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
            count: count
        )
    }

    private let supportedVersions: [SupportedIOSVersionItem] = [
        SupportedIOSVersionItem(id: "ios16", title: "iOS 16", rangeText: nil, isFullBadge: true),
        SupportedIOSVersionItem(id: "ios17", title: "iOS 17", rangeText: "17.0 – 17.7", isFullBadge: false),
        SupportedIOSVersionItem(id: "ios18", title: "iOS 18", rangeText: "18.0 – 18.7.1", isFullBadge: false),
        SupportedIOSVersionItem(id: "ios26", title: "iOS 26+", rangeText: "26.0 – 27.3 Beta 1", isFullBadge: false)
    ]

    var body: some View {
        ZStack {
            TotoroxTheme.pageBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                pageContent
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            controls
        }
        .tint(TotoroxTheme.mintAccent)
    }

    // MARK: - Progress (2 bars only)

    private var header: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                Capsule()
                    .fill(s.rawValue <= step.rawValue ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary.opacity(0.22))
                    .frame(height: 4)
                    .frame(maxWidth: s == step ? 36 : 22)
                    .animation(motionAnimation, value: step)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: 200)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(TotoroxTheme.pageBackground)
    }

    // MARK: - Pages

    @ViewBuilder
    private var pageContent: some View {
        ZStack {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                if s == step {
                    ScrollView(.vertical, showsIndicators: false) {
                        page(for: s)
                            .frame(maxWidth: 560)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 20)
                            .padding(.top, 16)
                            .padding(.bottom, 28)
                    }
                    .transition(pageTransition)
                    .id(s.rawValue)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let insertionEdge: Edge = navigationDirection == .forward ? .trailing : .leading
        let removalEdge: Edge = navigationDirection == .forward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private func page(for s: OnboardingStep) -> some View {
        switch s {
        case .language: languagePage
        case .versions: versionsPage
        }
    }

    // MARK: - Step 1: Language

    private var languagePage: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill(TotoroxTheme.mintAccent.opacity(0.12))
                    .frame(width: 112, height: 112)
                    .blur(radius: 24)
                    .accessibilityHidden(true)

                AppLogo(size: 72)
            }

            VStack(spacing: 8) {
                Text(language.text("onboarding.language_title"))
                    .font(.system(size: heroTitleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("onboarding.language_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 12) {
                ForEach(AppLanguage.allCases) { option in
                    languageCard(for: option)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func languageCard(for option: AppLanguage) -> some View {
        let isSelected = (languageCode == option.rawValue)

        return Button {
            TotoroxHaptics.lightTap()
            withAnimation(motionAnimation) {
                languageCode = option.rawValue
            }
        } label: {
            HStack(spacing: 14) {
                languageIcon(for: option)

                Text(option.displayName)
                    .font(.system(size: languageTitleSize, weight: .bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(
                        isSelected
                            ? TotoroxTheme.mintAccent
                            : TotoroxTheme.textSecondary.opacity(0.35)
                    )
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(isSelected ? TotoroxTheme.mintAccent.opacity(0.10) : Color.clear)
            .totoroxCard(cornerRadius: 16, padding: 0)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(motionAnimation, value: languageCode)
    }

    @ViewBuilder
    private func languageIcon(for option: AppLanguage) -> some View {
        switch option {
        case .vietnamese:
            AppIconAvatarView(icon: nil, title: "", size: 36)
        case .english:
            languageCodeTile("EN")
        case .simplifiedChinese:
            languageCodeTile("ZH")
        }
    }

    private func languageCodeTile(_ code: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 36 * 0.22, style: .continuous)
                .fill(TotoroxTheme.mintAccent.opacity(0.14))
            Text(code)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(TotoroxTheme.mintAccent)
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }

    // MARK: - Step 2: Supported iOS

    private var versionsPage: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Text(language.text("onboarding.versions_title"))
                    .font(.system(size: heroTitleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("onboarding.versions_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(columns: versionGridColumns, spacing: 12) {
                ForEach(supportedVersions) { item in
                    versionCard(for: item)
                }
            }
            .onPreferenceChange(VersionCardContentHeightKey.self) { measured in
                if abs(versionContentHeight - measured) > 0.5 {
                    versionContentHeight = measured
                }
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                Text(language.text("onboarding.versions_footer"))
                    .font(.footnote)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TotoroxTheme.searchBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func versionCard(for item: SupportedIOSVersionItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AppRowIcon(
                systemName: "checkmark.circle.fill",
                tint: TotoroxTheme.mintAccent
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: versionTitleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                if item.isFullBadge {
                    TotoroxBadge(title: language.text("onboarding.full"), isAccent: false)
                } else if let rangeText = item.rangeText {
                    Text(rangeText)
                        .font(.system(size: versionRangeSize, weight: .regular, design: .monospaced))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                        .minimumScaleFactor(0.82)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: VersionCardContentHeightKey.self,
                    value: proxy.size.height
                )
            }
        )
        .frame(
            maxWidth: .infinity,
            minHeight: max(72, versionContentHeight),
            alignment: .topLeading
        )
        .totoroxCard()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                controlButtons
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
        }
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(TotoroxTheme.cardBackground)
        .overlay(alignment: .top) {
            Divider().overlay(TotoroxTheme.dividerColor)
        }
    }

    @ViewBuilder
    private var controlButtons: some View {
        if step != .language {
            Button {
                TotoroxHaptics.lightTap()
                guard let previousStep = step.prev else { return }
                navigate(to: previousStep, direction: .backward)
            } label: {
                Text(language.text("common.back"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }

        TotoroxPrimaryButton(
            title: language.text(step == .versions ? "onboarding.get_started" : "onboarding.continue")
        ) {
            TotoroxHaptics.lightTap()
            if let nextStep = step.next {
                navigate(to: nextStep, direction: .forward)
            } else {
                onComplete()
            }
        }
    }

    private func navigate(to destination: OnboardingStep, direction: OnboardingNavigationDirection) {
        withAnimation(motionAnimation) {
            navigationDirection = direction
            step = destination
        }
    }
}

enum OnboardingStore {
    static let completedVersionKey = "onboarding.completedVersion"
    static let completedFingerprintKey = "onboarding.completedFingerprint"

    static var currentVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (\(b))"
    }

    /// Per-install token: executable mtime changes on every overwrite even if version stays the same.
    static var bundleToken: String {
        if let exe = Bundle.main.executablePath,
           let attrs = try? FileManager.default.attributesOfItem(atPath: exe),
           let date = attrs[.modificationDate] as? Date {
            return String(Int(date.timeIntervalSince1970))
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: Bundle.main.bundlePath),
           let date = (attrs[.creationDate] as? Date) ?? (attrs[.modificationDate] as? Date) {
            return String(Int(date.timeIntervalSince1970))
        }
        return "0"
    }

    static var currentFingerprint: String { "\(currentVersion)#\(bundleToken)" }

    static var completedVersion: String? {
        UserDefaults.standard.string(forKey: completedVersionKey)
    }

    static var completedFingerprint: String? {
        UserDefaults.standard.string(forKey: completedFingerprintKey)
    }

    static func shouldShow() -> Bool {
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--skip-onboarding") { return false }
        if ProcessInfo.processInfo.arguments.contains("--reset-onboarding") { return true }
#endif
        let fp = currentFingerprint
        if let stored = completedFingerprint, !stored.isEmpty {
            return stored != fp
        }
        // Migration: old installs only have completedVersion
        if let completed = completedVersion, !completed.isEmpty {
            if completed == currentVersion {
                // Same version, migrate silently — next overwrite will be detected via fingerprint
                UserDefaults.standard.set(fp, forKey: completedFingerprintKey)
                return false
            }
            return true
        }
        return true
    }

    static func markCompleted() {
        UserDefaults.standard.set(currentVersion, forKey: completedVersionKey)
        UserDefaults.standard.set(currentFingerprint, forKey: completedFingerprintKey)
    }
}

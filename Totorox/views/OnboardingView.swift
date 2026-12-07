import SwiftUI
import UIKit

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

// MARK: - Onboarding Layout Metrics

private enum OnboardingMetrics {
    static let languageCardMinHeight: CGFloat = 112
    static let versionCardMinHeight: CGFloat = 128
}

private struct BentoHeightPreferenceKey: PreferenceKey {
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

// MARK: - OnboardingView

struct OnboardingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.systemDefault.rawValue
    @State private var step: OnboardingStep = .language
    @State private var navigationDirection: OnboardingNavigationDirection = .forward
    @State private var languageRowHeight: CGFloat = OnboardingMetrics.languageCardMinHeight
    @State private var versionRowHeight: CGFloat = OnboardingMetrics.versionCardMinHeight
    var onComplete: () -> Void

    private var language: AppLanguage { AppLanguage(rawValue: languageCode) ?? .english }
    private var motionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.24)
    }

    private var gridColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: NeoStyle.gridSpacing, alignment: .top),
            count: count
        )
    }

    private var accentForegroundColor: Color {
        NeoStyle.accentForeground(for: colorScheme)
    }

    private let supportedVersions: [SupportedIOSVersionItem] = [
        SupportedIOSVersionItem(id: "ios16", title: "iOS 16", rangeText: nil, isFullBadge: true),
        SupportedIOSVersionItem(id: "ios17", title: "iOS 17", rangeText: "17.0 – 17.7", isFullBadge: false),
        SupportedIOSVersionItem(id: "ios18", title: "iOS 18", rangeText: "18.0 – 18.7.1", isFullBadge: false),
        SupportedIOSVersionItem(id: "ios26", title: "iOS 26+", rangeText: "26.0 – 27.3 Beta 1", isFullBadge: false)
    ]

    var body: some View {
        ZStack {
            AppTheme.pageBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                pageContent
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            controls
        }
        .tint(AppTheme.accent)
    }

    // MARK: - Progress Header (01 / 02 + 2 Neo segments)

    private var header: some View {
        let stepBadge = String(format: "%02d / %02d", step.rawValue + 1, OnboardingStep.allCases.count)
        let segmentShape = RoundedRectangle(cornerRadius: 5, style: .continuous)

        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                    let isReached = s.rawValue <= step.rawValue
                    segmentShape
                        .fill(isReached ? AppTheme.accent : Color.clear)
                        .overlay(
                            segmentShape.strokeBorder(TotoroxTheme.textPrimary, lineWidth: NeoStyle.borderWidth)
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 10)
                        .animation(motionAnimation, value: step)
                }
            }

            Text(stepBadge)
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .fixedSize()
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(AppTheme.pageBackground)
        .accessibilityHidden(true)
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

    // MARK: - Step 1: Language Bento Grid

    private var languagePage: some View {
        VStack(spacing: 24) {
            AppLogo(size: 72)

            VStack(spacing: 8) {
                Text(language.text("onboarding.language_title"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("onboarding.language_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(columns: gridColumns, spacing: NeoStyle.gridSpacing) {
                ForEach(AppLanguage.allCases) { option in
                    languageBentoTile(for: option)
                }
            }
            .onPreferenceChange(BentoHeightPreferenceKey.self) { measured in
                let target = max(OnboardingMetrics.languageCardMinHeight, measured)
                if abs(languageRowHeight - target) > 0.5 {
                    languageRowHeight = target
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func languageBentoTile(for option: AppLanguage) -> some View {
        let isSelected = languageCode == option.rawValue

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(motionAnimation) {
                languageCode = option.rawValue
            }
        } label: {
            ZStack(alignment: .bottomLeading) {
                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppTheme.accent)
                            .opacity(isSelected ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: 0)
                }

                Text(option.displayName)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: BentoHeightPreferenceKey.self,
                                value: proxy.size.height + NeoStyle.cardPadding * 2
                            )
                        }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .buttonStyle(
            NeoPressStyle(
                background: TotoroxTheme.cardBackground,
                tint: isSelected ? AppTheme.accent.opacity(0.14) : nil,
                padding: NeoStyle.cardPadding,
                minHeight: languageRowHeight,
                expandWidth: true,
                expandHeight: true,
                alignment: .topLeading
            )
        )
        .accessibilityLabel(option.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(motionAnimation, value: languageCode)
    }

    // MARK: - Step 2: Supported iOS Bento Grid (2x2)

    private var versionsPage: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Text(language.text("onboarding.versions_title"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("onboarding.versions_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(columns: gridColumns, spacing: NeoStyle.gridSpacing) {
                ForEach(supportedVersions) { item in
                    versionBentoTile(for: item)
                }
            }
            .onPreferenceChange(BentoHeightPreferenceKey.self) { measured in
                let target = max(OnboardingMetrics.versionCardMinHeight, measured)
                if abs(versionRowHeight - target) > 0.5 {
                    versionRowHeight = target
                }
            }

            Text(language.text("onboarding.versions_footer"))
                .font(.footnote)
                .foregroundStyle(TotoroxTheme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func versionBentoTile(for item: SupportedIOSVersionItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .accessibilityHidden(true)

            Text(item.title)
                .font(.title3.weight(.bold))
                .foregroundStyle(TotoroxTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            if item.isFullBadge {
                Text(language.text("onboarding.full"))
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(AppTheme.accent.opacity(0.14), in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(TotoroxTheme.textPrimary, lineWidth: 1.5)
                    )
            } else if let rangeText = item.rangeText {
                Text(rangeText)
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: BentoHeightPreferenceKey.self,
                    value: proxy.size.height + NeoStyle.cardPadding * 2
                )
            }
        )
        .neoCard(
            background: TotoroxTheme.cardBackground,
            padding: NeoStyle.cardPadding,
            minHeight: versionRowHeight,
            expandWidth: true,
            expandHeight: true,
            alignment: .topLeading
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Bottom Navigation Controls (Transparent inset)

    private var controls: some View {
        HStack(spacing: NeoStyle.gridSpacing) {
            controlButtons
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(Color.clear)
    }

    @ViewBuilder
    private var controlButtons: some View {
        if step != .language {
            Button {
                guard let previousStep = step.prev else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                navigate(to: previousStep, direction: .backward)
            } label: {
                Text(language.text("common.back"))
                    .font(.body.weight(.bold))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(
                NeoPressStyle(
                    background: TotoroxTheme.cardBackground,
                    padding: 12,
                    minHeight: NeoStyle.ctaMinHeight,
                    expandWidth: true,
                    expandHeight: true,
                    alignment: .center
                )
            )
        }

        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if let nextStep = step.next {
                navigate(to: nextStep, direction: .forward)
            } else {
                onComplete()
            }
        } label: {
            Text(language.text(step == .versions ? "onboarding.get_started" : "onboarding.continue"))
                .font(.body.weight(.bold))
                .foregroundStyle(accentForegroundColor)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(
            NeoPressStyle(
                background: AppTheme.accent,
                padding: 12,
                minHeight: NeoStyle.ctaMinHeight,
                expandWidth: true,
                expandHeight: true,
                alignment: .center
            )
        )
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

import SwiftUI
import UIKit

private enum OnboardingStep: Int, CaseIterable {
    case language = 0
    case features = 1
    case versions = 2

    var next: OnboardingStep? { Self(rawValue: rawValue + 1) }
    var prev: OnboardingStep? { Self(rawValue: rawValue - 1) }
}

private struct OnboardingFeatureItem: Identifiable {
    let id: String
    let iconName: String
    let tint: Color
    let titleKey: String
    let descKey: String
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
    let rangeText: String
    let isFullBadge: Bool
    let matchedMajor: Int
    let matchesHigherMajors: Bool

    func matches(major: Int) -> Bool {
        matchesHigherMajors ? major >= matchedMajor : major == matchedMajor
    }
}

private struct OnboardingDeviceCompatibility {
    let major: Int
    let minor: Int
    let patch: Int
    let osVersion: String
    let osBuild: String
    let isSupported: Bool
    let needsAppGroupWarning: Bool
    let isIOS16TrollStoreNote: Bool

    var versionChipText: String {
        if osBuild.isEmpty || osBuild == "Unknown" {
            return "iOS \(osVersion)"
        }
        return "iOS \(osVersion) (\(osBuild))"
    }

    static func current() -> OnboardingDeviceCompatibility {
        let v = AppInfo.versionTuple
        let osVersion = AppInfo.osVersion
        let osBuild = AppInfo.osBuild
        let supported = ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: osBuild
        )
        let isPureWorseQueryRoute = v.major >= 26
            && !Hotd0g.isActiveRoute
            && !KernelExploit.isApplicable(
                major: v.major,
                minor: v.minor,
                patch: v.patch,
                build: osBuild
            )
        let missingAppGroup = supported && isPureWorseQueryRoute && WorseQuery.grantGroup == nil

        return OnboardingDeviceCompatibility(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            osVersion: osVersion,
            osBuild: osBuild,
            isSupported: supported,
            needsAppGroupWarning: missingAppGroup,
            isIOS16TrollStoreNote: supported && v.major == 16
        )
    }
}

struct OnboardingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.systemDefault.rawValue
    @State private var step: OnboardingStep = .language
    @State private var navigationDirection: OnboardingNavigationDirection = .forward
    @State private var versionContentHeight: CGFloat = 0
    @State private var deviceCompatibility = OnboardingDeviceCompatibility.current()
    @State private var sparklePulse = false
    var onComplete: () -> Void

    @ScaledMetric(relativeTo: .title2) private var heroTitleSize: CGFloat = 26
    @ScaledMetric(relativeTo: .body) private var languageTitleSize: CGFloat = 15.5
    @ScaledMetric(relativeTo: .headline) private var versionTitleSize: CGFloat = 17.5
    @ScaledMetric(relativeTo: .caption) private var versionRangeSize: CGFloat = 12

    private var isDark: Bool { colorScheme == .dark }
    private var language: AppLanguage { AppLanguage(rawValue: languageCode) ?? .english }
    private var motionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.24)
    }

    // Calibrated luminous Mint CTA matching Pre-App dark/light system
    private var primaryCTAFill: Color {
        isDark
            ? Color(red: 0.424, green: 0.894, blue: 0.745) // #6CE4BE
            : TotoroxTheme.mintAccent
    }
    private var primaryCTAInk: Color {
        isDark
            ? Color(red: 0.047, green: 0.165, blue: 0.133) // #0C2A22
            : Color.white
    }

    private var versionGridColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
            count: count
        )
    }

    private let onboardingFeatures: [OnboardingFeatureItem] = [
        OnboardingFeatureItem(
            id: "catalog",
            iconName: "shippingbox.fill",
            tint: TotoroxTheme.mintAccent,
            titleKey: "onboarding.feature_catalog_title",
            descKey: "onboarding.feature_catalog_desc"
        ),
        OnboardingFeatureItem(
            id: "merge",
            iconName: "square.stack.3d.up.fill",
            tint: TotoroxTheme.badgeText,
            titleKey: "onboarding.feature_merge_title",
            descKey: "onboarding.feature_merge_desc"
        ),
        OnboardingFeatureItem(
            id: "files",
            iconName: "folder.badge.gearshape",
            tint: Color(red: 0.40, green: 0.57, blue: 0.96),
            titleKey: "onboarding.feature_files_title",
            descKey: "onboarding.feature_files_desc"
        )
    ]

    private let supportedVersions: [SupportedIOSVersionItem] = [
        SupportedIOSVersionItem(
            id: "ios16",
            title: "iOS 16",
            rangeText: "16.0 – 16.7.x",
            isFullBadge: true,
            matchedMajor: 16,
            matchesHigherMajors: false
        ),
        SupportedIOSVersionItem(
            id: "ios17",
            title: "iOS 17",
            rangeText: "17.0 – 17.7.x",
            isFullBadge: false,
            matchedMajor: 17,
            matchesHigherMajors: false
        ),
        SupportedIOSVersionItem(
            id: "ios18",
            title: "iOS 18",
            rangeText: "18.0 – 18.7.x",
            isFullBadge: false,
            matchedMajor: 18,
            matchesHigherMajors: false
        ),
        SupportedIOSVersionItem(
            id: "ios26",
            title: "iOS 26+",
            rangeText: "26.0 – 27.3 RC",
            isFullBadge: false,
            matchedMajor: 26,
            matchesHigherMajors: true
        )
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
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                sparklePulse = true
            }
        }
    }

    // MARK: - Top Progress (Left pills + Right Skip)

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases, id: \.rawValue) { s in
                    Capsule()
                        .fill(s == step ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary.opacity(0.24))
                        .frame(width: s == step ? 26 : 6, height: 5)
                        .animation(motionAnimation, value: step)
                        .accessibilityHidden(true)
                }
            }

            Spacer(minLength: 8)

            if step != .versions {
                Button {
                    TotoroxHaptics.lightTap()
                    onComplete()
                } label: {
                    Text(language.text("onboarding.skip"))
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TotoroxPressScaleStyle(scale: 0.94))
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.top, 14)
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
                            .padding(.top, 12)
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
        case .features: featuresPage
        case .versions: versionsPage
        }
    }

    // MARK: - Reusable Floating Mascot Hero

    private func floatingMascotHero(size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            TotoroxTheme.mintAccent.opacity(isDark ? 0.24 : 0.16),
                            Color(red: 1.0, green: 0.85, blue: 0.45).opacity(isDark ? 0.08 : 0.10),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 8,
                        endRadius: size * 0.78
                    )
                )
                .frame(width: size * 1.56, height: size * 1.56)
                .scaleEffect(sparklePulse ? 1.05 : 0.95)
                .accessibilityHidden(true)

            if !reduceMotion {
                Image(systemName: "sparkle")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.36))
                    .offset(x: -size * 0.56, y: -size * 0.06)
                    .scaleEffect(sparklePulse ? 1.15 : 0.78)
                    .opacity(sparklePulse ? 0.95 : 0.55)

                Image(systemName: "sparkle")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(TotoroxTheme.mintAccent)
                    .offset(x: size * 0.56, y: -size * 0.28)
                    .scaleEffect(sparklePulse ? 0.80 : 1.16)
                    .opacity(sparklePulse ? 0.62 : 0.95)

                Image(systemName: "sparkle")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.36))
                    .offset(x: size * 0.54, y: size * 0.26)
                    .scaleEffect(sparklePulse ? 1.12 : 0.75)
                    .opacity(0.85)
            }

            if UIImage(named: "MascotFoxHero") != nil {
                Image("MascotFoxHero")
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .shadow(color: TotoroxTheme.mintAccent.opacity(isDark ? 0.24 : 0.16), radius: 16, x: 0, y: 8)
                    .offset(y: reduceMotion ? 0 : (sparklePulse ? -3 : 2))
                    .accessibilityHidden(true)
            } else {
                AppLogo(size: size * 0.72)
                    .shadow(color: TotoroxTheme.mintAccent.opacity(0.20), radius: 14, x: 0, y: 6)
            }
        }
        .frame(height: size + 24)
    }

    // MARK: - Step 1: Language

    private var languagePage: some View {
        VStack(spacing: 22) {
            floatingMascotHero(size: 136)
                .padding(.top, 8)

            VStack(spacing: 7) {
                Text(language.text("onboarding.language_title"))
                    .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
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
            .padding(.top, 4)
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
                    .font(.system(size: languageTitleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(
                        isSelected
                            ? TotoroxTheme.mintAccent
                            : TotoroxTheme.textSecondary.opacity(0.32)
                    )
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(isSelected ? TotoroxTheme.mintAccent.opacity(isDark ? 0.11 : 0.08) : Color.clear)
            .totoroxCard(cornerRadius: 16, padding: 0)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.25)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.98))
        .accessibilityLabel(option.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(motionAnimation, value: languageCode)
    }

    @ViewBuilder
    private func languageIcon(for option: AppLanguage) -> some View {
        switch option {
        case .vietnamese:
            LanguageCodeBadge(
                code: "VI",
                topColor: Color(red: 0.84, green: 0.18, blue: 0.19),
                bottomColor: Color(red: 0.72, green: 0.12, blue: 0.14),
                inkColor: Color(red: 1.0, green: 0.90, blue: 0.38),
                size: 38
            )
        case .english:
            LanguageCodeBadge(
                code: "EN",
                topColor: Color(red: 0.23, green: 0.39, blue: 0.74),
                bottomColor: Color(red: 0.17, green: 0.29, blue: 0.58),
                inkColor: Color(red: 0.92, green: 0.96, blue: 1.0),
                size: 38
            )
        }
    }

    // MARK: - Step 2: Welcome & Highlights (Tiên Giới / Chủ Vạn Quân)

    private var featuresPage: some View {
        VStack(spacing: 20) {
            VStack(spacing: 10) {
                floatingMascotHero(size: 106)

                VStack(spacing: 7) {
                    Text(language.text("onboarding.features_title"))
                        .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textPrimary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(language.text("onboarding.features_subtitle"))
                        .font(.system(size: 14.5, weight: .medium, design: .rounded))
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 12) {
                ForEach(onboardingFeatures) { feature in
                    featureCard(for: feature)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private func featureCard(for item: OnboardingFeatureItem) -> some View {
        HStack(alignment: .center, spacing: 14) {
            AppRowIcon(
                systemName: item.iconName,
                tint: item.tint,
                symbolSize: 18,
                frameSize: 40
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(language.text(item.titleKey))
                    .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(language.text(item.descKey))
                    .font(.system(size: 13.5, weight: .medium, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .totoroxCard(cornerRadius: 16, padding: 15)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Step 3: Supported iOS

    private var versionsPage: some View {
        VStack(spacing: 16) {
            VStack(spacing: 7) {
                Text(language.text("onboarding.versions_title"))
                    .font(.system(size: heroTitleSize, weight: .heavy, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(language.text("onboarding.versions_subtitle"))
                    .font(.subheadline)
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)

            deviceCompatibilityCard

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

    private var deviceCompatibilityCard: some View {
        let supported = deviceCompatibility.isSupported
        let accentTint = supported ? TotoroxTheme.mintAccent : TotoroxTheme.badgeText
        let cardTintFill = supported
            ? TotoroxTheme.mintAccent.opacity(0.08)
            : TotoroxTheme.badgeBackground.opacity(0.55)
        let borderStroke = supported
            ? TotoroxTheme.mintAccent.opacity(0.35)
            : TotoroxTheme.badgeText.opacity(0.45)

        return VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    deviceCompatibilityHeaderLeading(supported: supported, accentTint: accentTint)
                    Spacer(minLength: 8)
                    TotoroxBadge(
                        title: language.text(
                            supported
                                ? "onboarding.device_supported_badge"
                                : "onboarding.device_unsupported_badge"
                        ),
                        isAccent: supported
                    )
                }

                VStack(alignment: .leading, spacing: 10) {
                    deviceCompatibilityHeaderLeading(supported: supported, accentTint: accentTint)
                    TotoroxBadge(
                        title: language.text(
                            supported
                                ? "onboarding.device_supported_badge"
                                : "onboarding.device_unsupported_badge"
                        ),
                        isAccent: supported
                    )
                }
            }

            Text(
                supported
                    ? language.text("onboarding.device_supported_desc")
                    : language.text("onboarding.device_unsupported_desc", deviceCompatibility.versionChipText)
            )
            .font(.system(size: 13.5, weight: .medium, design: .rounded))
            .lineSpacing(3)
            .foregroundStyle(TotoroxTheme.textPrimary.opacity(0.86))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)

            if deviceCompatibility.needsAppGroupWarning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.badgeText)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    Text(language.text("onboarding.device_missing_app_group"))
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .lineSpacing(2.5)
                        .foregroundStyle(TotoroxTheme.badgeText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(TotoroxTheme.badgeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if deviceCompatibility.isIOS16TrollStoreNote {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(TotoroxTheme.mintAccent)
                        .padding(.top, 1)
                        .accessibilityHidden(true)

                    Text(language.text("onboarding.device_ios16_trollstore"))
                        .font(.system(size: 12.5, weight: .medium, design: .rounded))
                        .lineSpacing(2.5)
                        .foregroundStyle(TotoroxTheme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(TotoroxTheme.mintAccent.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardTintFill)
        .totoroxCard(cornerRadius: 16, padding: 0)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(borderStroke, lineWidth: 1.2)
        )
        .accessibilityElement(children: .combine)
    }

    private func deviceCompatibilityHeaderLeading(supported: Bool, accentTint: Color) -> some View {
        HStack(alignment: .center, spacing: 10) {
            AppRowIcon(
                systemName: supported ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                tint: accentTint,
                symbolSize: 18,
                frameSize: 34
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(language.text("onboarding.device_card_title"))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)

                Text(deviceCompatibility.versionChipText)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TotoroxTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(Capsule())
            }
        }
    }

    private func versionCard(for item: SupportedIOSVersionItem) -> some View {
        let isCurrent = deviceCompatibility.isSupported && item.matches(major: deviceCompatibility.major)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Text(item.title)
                    .font(.system(size: versionTitleSize, weight: .bold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 4)

                if isCurrent {
                    Text(language.text("onboarding.version_current_badge"))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(primaryCTAInk)
                        .lineLimit(1)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .background(primaryCTAFill)
                        .clipShape(Capsule())
                } else if item.isFullBadge {
                    TotoroxBadge(title: language.text("onboarding.full"), isAccent: false)
                }
            }

            Text(item.rangeText)
                .font(.system(size: versionRangeSize, weight: isCurrent ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(isCurrent ? TotoroxTheme.mintAccent : TotoroxTheme.textSecondary)
                .multilineTextAlignment(.leading)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                .minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)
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
            minHeight: max(68, versionContentHeight),
            alignment: .topLeading
        )
        .padding(14)
        .background(isCurrent ? TotoroxTheme.mintAccent.opacity(0.07) : Color.clear)
        .totoroxCard(cornerRadius: 16, padding: 0)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isCurrent ? TotoroxTheme.mintAccent : Color.clear, lineWidth: 1.2)
        )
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
        .background(TotoroxTheme.pageBackground)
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
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(width: 112)
                    .frame(height: 50)
                    .background(TotoroxTheme.searchBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(TotoroxTheme.cardBorderColor, lineWidth: 0.8)
                    )
            }
            .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
        }

        let primaryTitleKey: String = {
            if step == .versions {
                return deviceCompatibility.isSupported
                    ? "onboarding.get_started"
                    : "onboarding.continue_limited"
            }
            return "onboarding.continue"
        }()

        Button {
            TotoroxHaptics.lightTap()
            if let nextStep = step.next {
                navigate(to: nextStep, direction: .forward)
            } else {
                onComplete()
            }
        } label: {
            Text(language.text(primaryTitleKey))
                .font(.system(size: 15.5, weight: .bold, design: .rounded))
                .foregroundStyle(primaryCTAInk)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(primaryCTAFill)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: primaryCTAFill.opacity(isDark ? 0.24 : 0.28), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(TotoroxPressScaleStyle(scale: 0.97))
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

/// Clean monogram badge for language rows (VI / EN) keeping visual consistency with Totorox DesignSystem.
private struct LanguageCodeBadge: View {
    let code: String
    let topColor: Color
    let bottomColor: Color
    let inkColor: Color
    let size: CGFloat

    var body: some View {
        let radius = size * 0.24
        ZStack {
            LinearGradient(
                colors: [topColor, bottomColor],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(code)
                .font(.system(size: size * 0.36, weight: .heavy, design: .rounded))
                .foregroundStyle(inkColor)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

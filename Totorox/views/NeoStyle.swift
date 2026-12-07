import SwiftUI
import UIKit

// MARK: - Soft Neo-Brutalism + Bento Tokens

enum NeoStyle {
    static let cornerRadius: CGFloat = 14
    static let innerCornerRadius: CGFloat = 10
    static let fieldIconCornerRadius: CGFloat = 8

    static let borderWidth: CGFloat = 2
    static let innerBorderWidth: CGFloat = 1.5

    static let shadowOffset: CGFloat = 4
    static let pressOffset: CGFloat = 3
    static let compactShadowOffset: CGFloat = 2
    static let compactPressOffset: CGFloat = 2

    static let gridSpacing: CGFloat = 12
    static let cardPadding: CGFloat = 16
    static let ctaMinHeight: CGFloat = 52
    static let segmentedMinHeight: CGFloat = 40
    static let fieldIconSize: CGFloat = 34
    static let pressDuration: Double = 0.12

    /// Màu accent duy nhất toàn app (`AppTheme.accent == TotoroxTheme.mintAccent`).
    static var accent: Color { TotoroxTheme.mintAccent }

    /// Viền chính thích ứng Sáng/Tối: tối đậm trên Light Mode, sáng nét trên Dark Mode.
    static var borderColor: Color { TotoroxTheme.textPrimary }

    /// Bóng cứng cùng màu viền để vẫn nổi rõ trên nền tối của Dark Mode.
    static var shadowColor: Color { TotoroxTheme.textPrimary }

    /// Màu chữ/icon tương phản trên nền accent cho cả Light Mode và Dark Mode.
    static func accentForeground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? TotoroxTheme.pageBackground : TotoroxTheme.textPrimary
    }
}

// MARK: - Card Density

enum NeoCardDensity: Equatable, Sendable {
    /// Thẻ chuẩn / Bento Grid: bóng cứng (4, 4).
    case regular
    /// Màn dày (chat, lưới nhỏ, danh sách): bóng cứng (2, 2).
    case compact
    /// Mật độ siêu dày: không bóng, chỉ giữ viền 2pt.
    case flat

    var shadowOffset: CGFloat {
        switch self {
        case .regular: return NeoStyle.shadowOffset
        case .compact: return NeoStyle.compactShadowOffset
        case .flat: return 0
        }
    }

    var pressOffset: CGFloat {
        switch self {
        case .regular: return NeoStyle.pressOffset
        case .compact: return NeoStyle.compactPressOffset
        case .flat: return 0
        }
    }
}

// MARK: - NeoCard Modifier

struct NeoCard: ViewModifier {
    var background: Color = TotoroxTheme.cardBackground
    var tint: Color? = nil
    var borderColor: Color = NeoStyle.borderColor
    var shadowColor: Color = NeoStyle.shadowColor
    var density: NeoCardDensity = .regular
    var showShadow: Bool = true
    var padding: CGFloat = NeoStyle.cardPadding
    var minHeight: CGFloat? = nil
    var expandWidth: Bool = false
    var expandHeight: Bool = false
    var alignment: Alignment = .center
    var isPressed: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NeoStyle.cornerRadius, style: .continuous)
        let shadowOffset = showShadow ? density.shadowOffset : 0
        let pressOffset = (showShadow && isPressed) ? density.pressOffset : 0

        content
            .padding(padding)
            .frame(
                maxWidth: expandWidth ? .infinity : nil,
                minHeight: minHeight,
                maxHeight: expandHeight ? .infinity : nil,
                alignment: alignment
            )
            .background(
                ZStack {
                    TotoroxTheme.cardBackground
                    background
                    if let tint {
                        tint
                    }
                }
            )
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(borderColor, lineWidth: NeoStyle.borderWidth)
            )
            .offset(x: pressOffset, y: pressOffset)
            .background {
                if shadowOffset > 0 {
                    shape
                        .fill(shadowColor)
                        .offset(x: shadowOffset, y: shadowOffset)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: NeoStyle.pressDuration), value: isPressed)
    }
}

extension View {
    func neoCard(
        background: Color = TotoroxTheme.cardBackground,
        tint: Color? = nil,
        borderColor: Color = NeoStyle.borderColor,
        shadowColor: Color = NeoStyle.shadowColor,
        density: NeoCardDensity = .regular,
        showShadow: Bool = true,
        padding: CGFloat = NeoStyle.cardPadding,
        minHeight: CGFloat? = nil,
        expandWidth: Bool = false,
        expandHeight: Bool = false,
        alignment: Alignment = .center,
        isPressed: Bool = false
    ) -> some View {
        modifier(
            NeoCard(
                background: background,
                tint: tint,
                borderColor: borderColor,
                shadowColor: shadowColor,
                density: density,
                showShadow: showShadow,
                padding: padding,
                minHeight: minHeight,
                expandWidth: expandWidth,
                expandHeight: expandHeight,
                alignment: alignment,
                isPressed: isPressed
            )
        )
    }
}

// MARK: - NeoPressStyle ButtonStyle

struct NeoPressStyle: ButtonStyle {
    var background: Color = TotoroxTheme.cardBackground
    var tint: Color? = nil
    var borderColor: Color = NeoStyle.borderColor
    var shadowColor: Color = NeoStyle.shadowColor
    var density: NeoCardDensity = .regular
    var showShadow: Bool = true
    var padding: CGFloat = NeoStyle.cardPadding
    var minHeight: CGFloat? = nil
    var expandWidth: Bool = false
    var expandHeight: Bool = false
    var alignment: Alignment = .center

    func makeBody(configuration: Configuration) -> some View {
        NeoPressBody(
            configuration: configuration,
            background: background,
            tint: tint,
            borderColor: borderColor,
            shadowColor: shadowColor,
            density: density,
            showShadow: showShadow,
            padding: padding,
            minHeight: minHeight,
            expandWidth: expandWidth,
            expandHeight: expandHeight,
            alignment: alignment
        )
    }

    private struct NeoPressBody: View {
        let configuration: ButtonStyleConfiguration
        let background: Color
        let tint: Color?
        let borderColor: Color
        let shadowColor: Color
        let density: NeoCardDensity
        let showShadow: Bool
        let padding: CGFloat
        let minHeight: CGFloat?
        let expandWidth: Bool
        let expandHeight: Bool
        let alignment: Alignment

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .neoCard(
                    background: background,
                    tint: tint,
                    borderColor: borderColor,
                    shadowColor: shadowColor,
                    density: density,
                    showShadow: showShadow,
                    padding: padding,
                    minHeight: minHeight,
                    expandWidth: expandWidth,
                    expandHeight: expandHeight,
                    alignment: alignment,
                    isPressed: isEnabled && configuration.isPressed
                )
        }
    }
}

// MARK: - NeoSegmentedControl (2-3 Equal Bento Segments)

private struct NeoSegmentedHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct NeoSegmentedControl<Selection: Hashable>: View {
    let items: [Selection]
    @Binding var selection: Selection
    let title: (Selection) -> String
    var icon: ((Selection) -> String?)? = nil
    var accentColor: Color = NeoStyle.accent
    var density: NeoCardDensity = .compact
    var showShadow: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var rowHeight: CGFloat = NeoStyle.segmentedMinHeight

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 4, alignment: .center),
            count: max(1, items.count)
        )
    }

    var body: some View {
        let itemShape = RoundedRectangle(cornerRadius: NeoStyle.innerCornerRadius, style: .continuous)
        let activeForeground = NeoStyle.accentForeground(for: colorScheme)

        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(items, id: \.self) { item in
                let isSelected = (item == selection)
                Button {
                    guard selection != item else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: NeoStyle.pressDuration)) {
                        selection = item
                    }
                } label: {
                    segmentLabel(for: item, isSelected: isSelected, activeForeground: activeForeground)
                        .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 6 : 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: NeoSegmentedHeightPreferenceKey.self,
                                    value: proxy.size.height
                                )
                            }
                        )
                        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: .infinity)
                        .background(
                            itemShape.fill(isSelected ? accentColor : Color.clear)
                        )
                        .overlay(
                            itemShape.strokeBorder(
                                isSelected ? NeoStyle.borderColor : Color.clear,
                                lineWidth: NeoStyle.innerBorderWidth
                            )
                        )
                        .contentShape(itemShape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .onPreferenceChange(NeoSegmentedHeightPreferenceKey.self) { measured in
            let target = max(NeoStyle.segmentedMinHeight, measured)
            if abs(rowHeight - target) > 0.5 {
                rowHeight = target
            }
        }
        .neoCard(
            background: TotoroxTheme.cardBackground,
            density: density,
            showShadow: showShadow,
            padding: 4,
            expandWidth: true
        )
    }

    private func segmentLabel(
        for item: Selection,
        isSelected: Bool,
        activeForeground: Color
    ) -> some View {
        let foreground = isSelected ? activeForeground : TotoroxTheme.textSecondary

        return HStack(spacing: 6) {
            if let symbol = icon?(item), !symbol.isEmpty {
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }

            Text(title(item))
                .font(.subheadline.weight(isSelected ? .bold : .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(foreground)
    }
}

// MARK: - NeoField (Labeled Input with Icon Box & Focus Border)

struct NeoField<Trailing: View>: View {
    private enum FocusTarget: Hashable {
        case plain
        case secure
    }

    let label: String
    let placeholder: String
    @Binding var text: String
    let icon: String
    var isSecure: Bool = false
    var keyboardType: UIKeyboardType = .default
    var textContentType: UITextContentType? = nil
    var autocapitalization: TextInputAutocapitalization = .sentences
    var autocorrectionDisabled: Bool = false
    var submitLabel: SubmitLabel = .done
    var inputFont: Font = .body
    var accentColor: Color = NeoStyle.accent
    var density: NeoCardDensity = .flat
    var showShadow: Bool = false
    var focus: FocusState<Bool>.Binding? = nil
    var onSubmit: (() -> Void)? = nil
    private let trailing: () -> Trailing

    @FocusState private var focusedTarget: FocusTarget?
    @State private var isRevealed: Bool = false
    @State private var pendingRefocus: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        label: String,
        placeholder: String,
        text: Binding<String>,
        icon: String,
        isSecure: Bool = false,
        keyboardType: UIKeyboardType = .default,
        textContentType: UITextContentType? = nil,
        autocapitalization: TextInputAutocapitalization = .sentences,
        autocorrectionDisabled: Bool = false,
        submitLabel: SubmitLabel = .done,
        inputFont: Font = .body,
        accentColor: Color = NeoStyle.accent,
        density: NeoCardDensity = .flat,
        showShadow: Bool = false,
        focus: FocusState<Bool>.Binding? = nil,
        onSubmit: (() -> Void)? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.icon = icon
        self.isSecure = isSecure
        self.keyboardType = keyboardType
        self.textContentType = textContentType
        self.autocapitalization = autocapitalization
        self.autocorrectionDisabled = autocorrectionDisabled
        self.submitLabel = submitLabel
        self.inputFont = inputFont
        self.accentColor = accentColor
        self.density = density
        self.showShadow = showShadow
        self.focus = focus
        self.onSubmit = onSubmit
        self.trailing = trailing
    }

    private var isFocused: Bool {
        focus?.wrappedValue ?? (focusedTarget != nil)
    }

    private var activeBorderColor: Color {
        isFocused ? accentColor : NeoStyle.borderColor
    }

    private var activeFocusTarget: FocusTarget {
        (!isSecure || isRevealed) ? .plain : .secure
    }

    private func requestFocus() {
        if let focus {
            focus.wrappedValue = true
        } else {
            focusedTarget = activeFocusTarget
        }
    }

    var body: some View {
        let iconShape = RoundedRectangle(cornerRadius: NeoStyle.fieldIconCornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty {
                Text(label)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isFocused ? accentColor : TotoroxTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isFocused ? accentColor : NeoStyle.borderColor)
                    .frame(width: NeoStyle.fieldIconSize, height: NeoStyle.fieldIconSize)
                    .background(
                        iconShape.fill(isFocused ? accentColor.opacity(0.16) : TotoroxTheme.cardBackground)
                    )
                    .overlay(
                        iconShape.strokeBorder(
                            isFocused ? accentColor : NeoStyle.borderColor,
                            lineWidth: NeoStyle.innerBorderWidth
                        )
                    )
                    .onTapGesture {
                        requestFocus()
                    }
                    .accessibilityHidden(true)

                inputControl
                    .font(inputFont)
                    .foregroundStyle(TotoroxTheme.textPrimary)
                    .tint(accentColor)
                    .keyboardType(keyboardType)
                    .textContentType(textContentType)
                    .textInputAutocapitalization(autocapitalization)
                    .autocorrectionDisabled(autocorrectionDisabled)
                    .submitLabel(submitLabel)
                    .onSubmit {
                        onSubmit?()
                    }

                if isSecure {
                    Button {
                        let wasFocused = isFocused
                        if wasFocused && focus != nil {
                            pendingRefocus = true
                        }
                        isRevealed.toggle()
                        if wasFocused && focus == nil {
                            focusedTarget = isRevealed ? .plain : .secure
                        }
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash.fill" : "eye.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(TotoroxTheme.textSecondary)
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .buttonStyle(.plain)
                }

                trailing()
            }
            .background {
                // Vùng chạm nền giúp bấm vào khoảng trống khung vẫn focus vào ô nhập
                // mà không cản cử chỉ chọn/bôi đen văn bản bên trong TextField.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        requestFocus()
                    }
            }
            .neoCard(
                background: TotoroxTheme.searchBackground,
                borderColor: activeBorderColor,
                shadowColor: activeBorderColor,
                density: density,
                showShadow: showShadow,
                padding: 10,
                expandWidth: true,
                alignment: .leading
            )
            .animation(reduceMotion ? nil : .easeOut(duration: NeoStyle.pressDuration), value: isFocused)
        }
    }

    @ViewBuilder
    private var inputControl: some View {
        let promptText = Text(placeholder).foregroundColor(TotoroxTheme.textSecondary)

        if let focus {
            if isSecure && !isRevealed {
                SecureField("", text: $text, prompt: promptText)
                    .focused(focus)
                    .onAppear {
                        if pendingRefocus {
                            pendingRefocus = false
                            focus.wrappedValue = true
                        }
                    }
            } else {
                TextField("", text: $text, prompt: promptText)
                    .focused(focus)
                    .onAppear {
                        if pendingRefocus {
                            pendingRefocus = false
                            focus.wrappedValue = true
                        }
                    }
            }
        } else {
            if isSecure && !isRevealed {
                SecureField("", text: $text, prompt: promptText)
                    .focused($focusedTarget, equals: .secure)
            } else {
                TextField("", text: $text, prompt: promptText)
                    .focused($focusedTarget, equals: .plain)
            }
        }
    }
}

extension NeoField where Trailing == EmptyView {
    init(
        label: String,
        placeholder: String,
        text: Binding<String>,
        icon: String,
        isSecure: Bool = false,
        keyboardType: UIKeyboardType = .default,
        textContentType: UITextContentType? = nil,
        autocapitalization: TextInputAutocapitalization = .sentences,
        autocorrectionDisabled: Bool = false,
        submitLabel: SubmitLabel = .done,
        inputFont: Font = .body,
        accentColor: Color = NeoStyle.accent,
        density: NeoCardDensity = .flat,
        showShadow: Bool = false,
        focus: FocusState<Bool>.Binding? = nil,
        onSubmit: (() -> Void)? = nil
    ) {
        self.init(
            label: label,
            placeholder: placeholder,
            text: text,
            icon: icon,
            isSecure: isSecure,
            keyboardType: keyboardType,
            textContentType: textContentType,
            autocapitalization: autocapitalization,
            autocorrectionDisabled: autocorrectionDisabled,
            submitLabel: submitLabel,
            inputFont: inputFont,
            accentColor: accentColor,
            density: density,
            showShadow: showShadow,
            focus: focus,
            onSubmit: onSubmit,
            trailing: { EmptyView() }
        )
    }
}

// MARK: - NeoPrimaryButton

struct NeoPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var isLoading: Bool = false
    var isEnabled: Bool = true
    var background: Color = NeoStyle.accent
    var density: NeoCardDensity = .regular
    var expandHeight: Bool = false
    var haptic: Bool = true
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isInteractive = isEnabled && !isLoading
        let hasActiveAppearance = isEnabled || isLoading
        let foreground = hasActiveAppearance
            ? NeoStyle.accentForeground(for: colorScheme)
            : TotoroxTheme.disabledText

        Button {
            guard isInteractive else { return }
            if haptic {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            action()
        } label: {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(foreground)
                        .scaleEffect(0.9)
                } else if let icon, !icon.isEmpty {
                    Image(systemName: icon)
                        .font(.body.weight(.bold))
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.body.weight(.bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(
            NeoPressStyle(
                background: hasActiveAppearance ? background : TotoroxTheme.disabledBackground,
                borderColor: hasActiveAppearance ? NeoStyle.borderColor : TotoroxTheme.disabledText,
                shadowColor: NeoStyle.shadowColor,
                density: density,
                showShadow: hasActiveAppearance,
                padding: 12,
                minHeight: NeoStyle.ctaMinHeight,
                expandWidth: true,
                expandHeight: expandHeight,
                alignment: .center
            )
        )
        .disabled(!isInteractive)
    }
}

import SwiftUI

private struct TotoroxEffectsVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var totoroxEffectsVisible: Bool {
        get { self[TotoroxEffectsVisibleKey.self] }
        set { self[TotoroxEffectsVisibleKey.self] = newValue }
    }
}

extension View {
    /// A retained tab can still appear in the view tree behind another screen.
    func effectsVisible(_ visible: Bool) -> some View {
        transformEnvironment(\.totoroxEffectsVisible) { $0 = $0 && visible }
    }
}

struct EffectActivity: DynamicProperty {
    @Environment(\.totoroxEffectsVisible) private var visible
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var isActive: Bool { visible && phase == .active }
    var shouldAnimate: Bool { isActive && !reduceMotion }
}

private struct RepeatingEffect<Value: Equatable>: ViewModifier {
    var activity = EffectActivity()
    @Binding var value: Value
    let from: Value
    let to: Value
    let animation: Animation
    let autoreverses: Bool
    let enabled: Bool

    func body(content: Content) -> some View {
        let shouldRun = enabled && activity.shouldAnimate
        return content
            .onAppear { update(shouldRun) }
            .onChange(of: shouldRun) { update($0) }
            .onDisappear { update(false) }
    }

    private func update(_ running: Bool) {
        withAnimation(nil) { value = from }
        if running {
            withAnimation(animation.repeatForever(autoreverses: autoreverses)) { value = to }
        }
    }
}

extension View {
    func repeatingEffect<Value: Equatable>(
        _ value: Binding<Value>, from: Value, to: Value,
        animation: Animation, autoreverses: Bool = true, enabled: Bool = true
    ) -> some View {
        modifier(RepeatingEffect(value: value, from: from, to: to, animation: animation,
                                 autoreverses: autoreverses, enabled: enabled))
    }
}

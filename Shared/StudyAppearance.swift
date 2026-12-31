import SwiftUI
import UIKit

public enum StudyTheme: CaseIterable {
    case ji, suan, lian, mo, ting, bei, du

    private var colors: (light: UInt32, dark: UInt32) {
        switch self {
        case .ji: (0x3758D4, 0x99B0FF)
        case .suan: (0x237A4B, 0x78D5A3)
        case .lian: (0xB55A1F, 0xFFBC89)
        case .mo: (0x8052B8, 0xC6A1EF)
        case .ting: (0x177C80, 0x79D0D5)
        case .bei: (0x5654B8, 0xABA8F5)
        case .du: (0xA63766, 0xF39ABD)
        }
    }

    public var accent: Color {
        let palette = colors
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let hex = dark ? palette.dark : palette.light
            let channels = [16, 8, 0].map { Double((hex >> $0) & 0xFF) / 255 }
            let adjusted = channels.map { value in
                traits.accessibilityContrast == .high ? (dark ? value + (1 - value) * 0.15 : value * 0.8) : value
            }
            return UIColor(red: adjusted[0], green: adjusted[1], blue: adjusted[2], alpha: 1)
        })
    }

    public var buttonForeground: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 20 / 255.0, green: 22 / 255.0, blue: 28 / 255.0, alpha: 1)
                : .white
        })
    }
}

private struct StudyThemeKey: EnvironmentKey {
    static let defaultValue = StudyTheme.ji
}

public extension EnvironmentValues {
    var studyTheme: StudyTheme {
        get { self[StudyThemeKey.self] }
        set { self[StudyThemeKey.self] = newValue }
    }
}

public struct DailyFlow {
    public let quickStart: Bool
    public let title: String
    public let nextTitle: String?
    public let advance: @MainActor () -> Void

    public init(quickStart: Bool, title: String, nextTitle: String? = nil, advance: @escaping @MainActor () -> Void) {
        self.quickStart = quickStart
        self.title = title
        self.nextTitle = nextTitle
        self.advance = advance
    }
}

public extension EnvironmentValues {
    @Entry var dailyFlow: DailyFlow? = nil
}

/// Ask before entering the next daily task, while keeping the completion page available.
public struct DailyContinuationButton: View {
    let flow: DailyFlow
    let action: () -> Void
    @State private var confirming = false
    @State private var offered = false

    public init(flow: DailyFlow, action: @escaping () -> Void) {
        self.flow = flow
        self.action = action
    }

    public var body: some View {
        Button(flow.title) {
            if flow.nextTitle != nil { confirming = true } else { action() }
        }
        .onAppear {
            if flow.quickStart, flow.nextTitle != nil, !offered {
                offered = true
                confirming = true
            }
        }
        .alert("要继续下一项学习吗？", isPresented: $confirming) {
            Button("稍后继续", role: .cancel) {}
            Button("开始\(flow.nextTitle ?? "下一项")", action: action)
        } message: {
            Text("这一项已经完成，可以休息一下。下一项是\(flow.nextTitle ?? "")。")
        }
    }
}

public enum StudyAppearance {
    public static let pagePadding: CGFloat = 24
    public static let contentWidth: CGFloat = 760
    public static let sectionTitle = Font.system(.title3, design: .rounded, weight: .semibold)
    public static let moduleTitle = Font.system(.title2, design: .rounded, weight: .semibold)
    public static let moduleCornerRadius: CGFloat = 20
    public static let title = Font.system(.largeTitle, design: .rounded, weight: .bold)
    public static let background = Color(uiColor: .systemGroupedBackground)
    public static let surface = Color(uiColor: .secondarySystemGroupedBackground)
}

public extension View {
    /// Gives scrolling content a viewport that ends above a fixed bottom bar.
    func studyBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        VStack(spacing: 0) {
            self
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            bar()
                .fixedSize(horizontal: false, vertical: true)
        }
        .background(StudyAppearance.background.ignoresSafeArea())
    }
}

public struct StudyCompletionCard: View {
    @Environment(\.studyTheme) private var theme
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64, weight: .semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(theme.accent)
        .padding(28)
        .frame(maxWidth: 540)
        .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(theme.accent.opacity(0.20), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

public struct StudyNavigationButton: View {
    @Environment(\.studyTheme) private var theme
    private let title: String
    private let symbol: String
    private let isSelected: Bool
    private let action: () -> Void

    public init(_ title: String, symbol: String, isSelected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title2)
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(minWidth: 64, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? theme.accent : Color.secondary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

public struct StudyPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.studyTheme) private var theme
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 62)
            .foregroundStyle(theme.buttonForeground)
            .background(theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(!isEnabled ? 0.4 : (configuration.isPressed ? 0.82 : 1))
    }
}

public struct StudySecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 62)
            .foregroundStyle(.primary)
            .background(StudyAppearance.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.secondary.opacity(0.22)))
            .opacity(!isEnabled ? 0.4 : (configuration.isPressed ? 0.82 : 1))
    }
}

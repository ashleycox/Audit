import SwiftUI

struct EditorDisplay: DynamicProperty {
    enum TextSize: String, CaseIterable {
        case standard, large, extraLarge

        var title: String {
            switch self {
            case .standard: "Standard"
            case .large: "Large"
            case .extraLarge: "Extra Large"
            }
        }

        var detail: Font.TextStyle {
            switch self {
            case .standard: .caption
            case .large: .body
            case .extraLarge: .title3
            }
        }

        var rulerHeight: CGFloat {
            switch self {
            case .standard: 24
            case .large: 32
            case .extraLarge: 40
            }
        }
    }

    enum TransportLabels: String, CaseIterable {
        case automatic, icons, textAndIcons

        var title: String {
            switch self {
            case .automatic: "Automatic"
            case .icons: "Icons"
            case .textAndIcons: "Text and Icons"
            }
        }
    }

    enum Key {
        static let textSize = "editorTextSize"
        static let transportLabels = "editorTransportLabels"
        static let strongGuides = "editorStrongGuides"
        static let channelPatterns = "editorChannelPatterns"
        static let numericMeters = "editorNumericMeters"
        static let clippingIndicator = "editorClippingIndicator"
    }

    @AppStorage(Key.textSize) private(set) var textSize = TextSize.standard
    @AppStorage(Key.transportLabels) private var labels = TransportLabels.automatic
    @AppStorage(Key.strongGuides) private var strongGuides = false
    @AppStorage(Key.channelPatterns) private var channelPatterns = false
    @AppStorage(Key.numericMeters) private var numeric = false
    @AppStorage(Key.clippingIndicator) private(set) var showClipping = true
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var noColour

    var enlarged: Bool { textSize != .standard }
    var showLabels: Bool { showsTransportLabels(compact: false) }
    func showsTransportLabels(compact: Bool) -> Bool {
        labels == .textAndIcons || (labels == .automatic && enlarged && !compact)
    }
    // An editor preference and the system accessibility setting can each request stronger
    // guides. Treat either request as sufficient, and use the same rule for alternate
    // channel patterns.
    var highContrast: Bool { strongGuides || contrast == .increased }
    var patterned: Bool { channelPatterns || noColour }
    var numericMeters: Bool { numeric || enlarged }
    var guideWidth: CGFloat { highContrast || enlarged ? 3 : 1.5 }
    var focusInset: CGFloat { highContrast || enlarged ? 5 : 3 }
    var font: Font { .system(textSize.detail) }
    var timeFont: Font { .system(textSize.detail, design: .monospaced) }
    var controlSize: ControlSize {
        switch textSize {
        case .standard: .small
        case .large: .regular
        case .extraLarge: .large
        }
    }
}

struct EditorTransportLabel: LabelStyle {
    let showTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        if showTitle { Label(configuration).labelStyle(.titleAndIcon) }
        else { Label(configuration).labelStyle(.iconOnly) }
    }
}

import CoreText
import MediaAccessibility
import SwiftUI

struct CaptionDisplay: View {
    let text: String
    @AppStorage(SpeechAnalysisPreferences.Key.appearance) private var systemStyle = true

    var body: some View {
        // Resolve the system caption style at display time so caption rendering can use the user's
        // accessibility appearance.
        if systemStyle {
            let descriptor = MACaptionAppearanceCopyFontDescriptorForStyle(.user, nil, .default).takeRetainedValue()
            let size = max(12, NSFont.systemFontSize * MACaptionAppearanceGetRelativeCharacterSize(.user, nil) * 1.2)
            let foreground = MACaptionAppearanceCopyForegroundColor(.user, nil).takeRetainedValue()
            let background = MACaptionAppearanceCopyBackgroundColor(.user, nil).takeRetainedValue()
            let rgb = NSColor(cgColor: foreground)?.usingColorSpace(.sRGB)
            let brightness = rgb.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent } ?? 1
            // System caption styling assumes a video surface. Give transparent
            // caption backgrounds a contrasting plate in either Mac appearance.
            let plate = brightness > 0.46 ? Color.black : Color.white
            Text(text)
                .font(Font(CTFontCreateWithFontDescriptor(descriptor, size, nil)))
                .foregroundStyle(Color(cgColor: foreground).opacity(MACaptionAppearanceGetForegroundOpacity(.user, nil)))
                .padding(8)
                .background {
                    RoundedRectangle(cornerRadius: 4).fill(plate)
                        .overlay { RoundedRectangle(cornerRadius: 4).fill(Color(cgColor: background).opacity(MACaptionAppearanceGetBackgroundOpacity(.user, nil))) }
                }
        } else {
            Text(text).font(.body)
        }
    }
}

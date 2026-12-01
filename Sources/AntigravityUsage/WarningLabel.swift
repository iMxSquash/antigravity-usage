import SwiftUI

/// A problem the user should act on, in primary text with the system warning symbol, so it is
/// told by words and shape rather than by color alone.
struct WarningLabel: View {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        Label {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
        }
    }
}

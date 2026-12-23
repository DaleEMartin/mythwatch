import SwiftUI

/// Says the library is the built-in demo (SPEC 7 "Demo").
struct DemoBadge: View {
    var body: some View {
        Text(Labels.demo)
            .font(.caption.bold())
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.orange, in: Capsule())
            .foregroundStyle(.black)
            .accessibilityIdentifier("demo.badge")
    }
}

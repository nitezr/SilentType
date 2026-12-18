import SwiftUI

/// The four steps of a dictation, drawn as a row of cards. Shown in Welcome and at the top of Settings.
struct HowItWorks: View {
    let keyName: String
    var engineName: String = "AI"
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            step(1, "keyboard", "Hold \(keyName)", "Anywhere you can type.")
            arrow
            step(2, "mouth", "Mouth your words", "No sound needed. The camera reads your lips on this Mac.")
            arrow
            step(3, "sparkles", "\(engineName) polishes it", "Fixes look-alike words and adds punctuation.")
            arrow
            step(4, "text.cursor", "Typed for you", "Release the key and the sentence appears.")
        }
    }

    private var arrow: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.tertiary)
            .frame(width: 18)
            .padding(.top, compact ? 14 : 20)
    }

    private func step(_ n: Int, _ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.accentDiagonal)
                    .frame(width: compact ? 36 : 46, height: compact ? 36 : 46)
                    .overlay(Image(systemName: symbol).font(.system(size: compact ? 16 : 20, weight: .semibold)).foregroundStyle(.white))
                Text("\(n)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.violet)
                    .frame(width: 17, height: 17)
                    .background(Circle().fill(.white))
                    .offset(x: 6, y: -6)
            }
            Text(title).font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.center)
            if !compact {
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

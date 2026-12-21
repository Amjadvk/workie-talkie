import SwiftUI

/// Shown once on first launch — asks only for a display name.
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @State private var name = ""
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 40))
                .foregroundColor(.accentColor)

            Text("Welcome to Workie Talkie")
                .font(.title2).bold()

            Text("What should teammates call you?")
                .foregroundColor(.secondary)

            TextField("Your name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit(finish)

            Button("Get Started", action: finish)
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)

            Text("You can change this anytime in Settings.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(30)
        .frame(width: 360, height: 320)
        .onAppear { name = model.myName }
    }

    private func finish() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.completeOnboarding(name: name)
        onDone()
    }
}

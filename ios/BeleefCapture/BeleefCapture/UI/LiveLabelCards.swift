import SwiftUI

/// Opened by tapping a label over the camera: the likely kinds for that thing, "Not there", and
/// "Type it…". The scan carries on behind it.
struct LiveFixCard: View {
    let thing: LiveThing
    @ObservedObject var session: ScanSession
    @State private var typing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    private var title: String {
        thing.kind == .room ? "What room is this?" : "What is it?"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer(minLength: 0)
                Button("Cancel") { session.correcting = nil }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(white: 0.4))
                    .buttonStyle(.plain)
            }
            if typing { typeRow } else { choiceGrid }
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var choiceGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(LiveLabels.choices(for: thing), id: \.self) { word in
                LiveChoiceButton(word: word, quiet: word == LiveLabels.notThere) {
                    session.correct(thing, as: word)
                }
            }
            LiveChoiceButton(word: "Type it…", quiet: true) {
                typing = true
                focused = true
            }
        }
    }

    private var typeRow: some View {
        HStack(spacing: 8) {
            TextField(thing.kind == .room ? "Room name" : "What it is", text: $text)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(save)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button("Done", action: save)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(.black, in: Capsule())
                .buttonStyle(.plain)
        }
    }

    private func save() {
        focused = false
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty {
            session.correcting = nil
        } else {
            session.correct(thing, as: words)
        }
    }
}

/// One question when the scanner can't tell, at the bottom of the camera: "What's this? Walk-in robe ·
/// Cupboard · Something else". Never blocks: ignored, it goes by itself and the scan carries on.
struct LiveQuestionCard: View {
    let question: LiveQuestion
    @ObservedObject var session: ScanSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(question.text).font(.headline)
                Spacer(minLength: 0)
                Button {
                    session.skipLiveQuestion()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(white: 0.4))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Not now")
            }
            HStack(spacing: 6) {
                ForEach(question.choices, id: \.self) { word in
                    LiveChoiceButton(word: word, quiet: false) {
                        session.correct(question.thing, as: word, source: "question", beyond: question.beyond)
                    }
                }
                LiveChoiceButton(word: LiveLabels.somethingElse, quiet: true) {
                    session.liveQuestion = nil
                    session.correcting = question.thing
                }
            }
        }
        .padding(14)
        .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color(red: 0, green: 0.9, blue: 0.46), lineWidth: 2))
        .padding(.horizontal, 20)
    }
}

/// One answer: a small rounded button.
struct LiveChoiceButton: View {
    let word: String
    let quiet: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(word)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(quiet ? Color(white: 0.35) : Color.black)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 34)
                .overlay(Capsule().stroke(Color.black.opacity(quiet ? 0.15 : 0.3)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

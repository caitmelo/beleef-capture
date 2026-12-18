import SwiftUI
import UIKit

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
                .font(.system(.subheadline, weight: .semibold))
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
            if let shot = session.shot(for: question) { QuestionShotView(image: shot, height: 120) }
            HStack {
                Text(question.text).font(.headline)
                Spacer(minLength: 0)
                Button {
                    session.skipLiveQuestion()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(.footnote, weight: .bold))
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
                .font(.system(.footnote, weight: .semibold))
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

/// A question the app asks by itself (glass, joinery, anything RoomPlan is not sure of): a card in the middle
/// of the screen with big choices, the scanner's guess first, "Something else…" to type a name the list hasn't
/// got ("Folding door"), and "Not sure". Nothing is marked: it is asked because the scanner isn't sure (164A
/// Belmore Rd: a window with its blind down came up as "Swing door", marked). It must be answered or "Not sure"
/// (tapping beside it does nothing); the scan carries on behind it. "Not sure" leaves the plan as the scanner had it.
struct GlassQuestionCard: View {
    let question: LiveQuestion
    @ObservedObject var session: ScanSession

    var body: some View {
        let choices = question.choices.filter { $0 != LiveGlass.notSure }
        BigChoiceCard(icon: question.isGlass ? "square.split.2x1" : (question.isJoinery ? "cabinet" : "questionmark.circle"),
                      // One short line and big choices: the outlined thing on the camera shows which one.
                      title: question.text,
                      detail: nil,
                      choices: choices,
                      marked: nil,
                      notSure: LiveGlass.notSure,
                      somethingElse: {
                          // Typing: the card stays up until it is answered.
                          session.liveQuestionTyping = true
                          return true
                      },
                      typed: { session.answerQuestionTyped(question, $0) },
                      shot: session.shot(for: question),
                      shotHeight: choices.count > 6 ? 130 : 170,
                      pick: { session.answerQuestion(question, $0) })
    }
}

/// Outside, when the app isn't sure what it sees: "Is this a pool?" with the guess first (marked), the likely
/// others, "Something else…" to type it, and "Not there". Something placed outside the lot boundary gets
/// "Is this a pool on this property?" instead. The scan carries on behind it.
struct OutdoorQuestionCard: View {
    let question: OutdoorQuestion
    @ObservedObject var session: ScanSession

    var body: some View {
        if question.property {
            BigChoiceCard(icon: "map", title: question.text, detail: nil, choices: question.choices, marked: nil, notSure: nil,
                          pick: { session.answerOutdoor(question, $0) })
        } else {
            BigChoiceCard(icon: "leaf", title: question.text, detail: nil, choices: question.choices,
                          marked: question.choices.first, notSure: OutdoorSpotting.notThere,
                          somethingElse: {
                              // Typing: the card stays up until it is answered.
                              session.outdoorTyping = true
                              return true
                          },
                          typed: { session.answerOutdoor(question, $0) },
                          pick: { session.answerOutdoor(question, $0) })
        }
    }
}

/// "Tap anything to say what it is": what was tapped, the current guess first (marked), "Something else…"
/// to type a name, and Cancel. The scan carries on behind it.
struct TapNameCard: View {
    let ask: ScanSession.TapAsk
    @ObservedObject var session: ScanSession

    var body: some View {
        BigChoiceCard(icon: "hand.tap", title: TapName.title, detail: nil,
                      choices: ask.choices.choices, marked: ask.choices.guess, notSure: nil,
                      cancel: { session.cancelTap() },
                      somethingElse: {
                          if case .point = ask.hit {
                              session.tapSomethingElse(ask)
                              return false
                          }
                          return true
                      },
                      typed: { session.answerTap(ask, $0) },
                      pick: { session.answerTap(ask, $0) })
    }
}

/// The centred card: dims the camera and takes every tap round it, big buttons (two across when there are
/// many), the marked guess in green, then "Something else…", "Not sure" or Cancel.
struct BigChoiceCard: View {
    let icon: String
    let title: String
    let detail: String?
    let choices: [String]
    let marked: String?
    let notSure: String?
    var cancel: (() -> Void)? = nil
    /// "Something else…": returns true to type the name in the card, false when the caller handles it.
    var somethingElse: (() -> Bool)? = nil
    var typed: ((String) -> Void)? = nil
    /// A picture of what is asked about, at the top in place of the icon (QuestionShot).
    var shot: UIImage? = nil
    /// The picture's height: lower when there are many choices, so the card fits a small phone.
    var shotHeight: CGFloat = 170
    let pick: (String) -> Void
    @State private var typing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    private static let green = Color(red: 0, green: 0.9, blue: 0.46)

    var body: some View {
        ZStack {
            // Dims the camera and takes every tap, so the card can't be dismissed by tapping away.
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(spacing: 12) {
                if let shot {
                    QuestionShotView(image: shot, height: shotHeight)
                } else {
                    Image(systemName: icon)
                        .font(.system(.title, weight: .semibold))
                        .foregroundStyle(Color(red: 0, green: 0.6, blue: 0.3))
                }
                Text(title)
                    .font(.system(.title2, weight: .bold))
                    .multilineTextAlignment(.center)
                if let words = detail {
                    Text(words)
                        .font(.system(.subheadline))
                        .foregroundStyle(Color(white: 0.35))
                        .multilineTextAlignment(.center)
                }
                if typing { typeRow } else { buttons }
            }
            .foregroundStyle(.black)
            .padding(20)
            .background(.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 24)
            .frame(maxWidth: 460)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            let wide = choices.count <= 4
            LazyVGrid(columns: wide ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(choices, id: \.self) { word in
                    choiceButton(word, height: wide ? 52 : 48)
                }
            }
            if somethingElse != nil {
                quietButton(TapName.somethingElse) {
                    if somethingElse?() == true {
                        typing = true
                        focused = true
                    }
                }
            }
            if let unsure = notSure { quietButton(unsure) { pick(unsure) } }
            if let close = cancel { quietButton("Cancel", action: close) }
        }
        .padding(.top, 4)
    }

    private func choiceButton(_ word: String, height: CGFloat) -> some View {
        let isGuess = word == marked
        let isRemove = word == LiveLabels.notThere
        return Button { pick(word) } label: {
            HStack(spacing: 6) {
                if isGuess { Image(systemName: "checkmark").font(.system(.subheadline, weight: .bold)) }
                Text(word).lineLimit(1).minimumScaleFactor(0.75)
            }
            .font(.system(.body, weight: .semibold))
            .foregroundStyle(isGuess ? Color.black : (isRemove ? Color(white: 0.3) : Color.white))
            .frame(maxWidth: .infinity, minHeight: height)
            .background(isGuess ? Self.green : (isRemove ? Color.white : Color.black),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.black.opacity(isRemove ? 0.2 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isGuess ? word + ", current guess" : word)
    }

    private func quietButton(_ word: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(word)
                .font(.system(.callout, weight: .medium))
                .foregroundStyle(Color(white: 0.3))
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.black.opacity(0.2)))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var typeRow: some View {
        VStack(spacing: 8) {
            TextField("What it is", text: $text)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(save)
                .padding(.horizontal, 12)
                .frame(height: 46)
                .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 8) {
                quietButton("Back") {
                    focused = false
                    typing = false
                }
                Button(action: save) {
                    Text("Done")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func save() {
        focused = false
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            typing = false
            return
        }
        typed?(words)
    }
}

/// The picture on a question card: what the question is about, outlined, from the camera when it was asked.
struct QuestionShotView: View {
    let image: UIImage
    let height: CGFloat

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("Picture of what is being asked about")
    }
}

import SwiftUI

/// Camera → review → address → new home. Calls `done` with the saved home, or nil if cancelled.
struct ScanFlowView: View {
    var done: (Project?) -> Void
    @EnvironmentObject private var store: ProjectStore
    @StateObject private var session = ScanSession()
    @State private var confirmCancel = false
    @State private var askAddress = false
    @State private var line1 = ""
    @State private var line2 = ""
    @State private var saveFailed = false

    var body: some View {
        ZStack {
            ScanCameraView(session: session).ignoresSafeArea()
            switch session.phase {
            case .scanning, .paused:
                scanningChrome
            case .processing:
                processing
            case .review:
                review
            case .failed(let message):
                failure(message)
            }
        }
        .statusBarHidden(session.phase == .scanning)
        .confirmationDialog("Stop this scan?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Discard scan", role: .destructive) {
                session.cancel()
                done(nil)
            }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("What you've scanned so far will be lost.")
        }
        .sheet(isPresented: $askAddress) { addressSheet }
        .onAppear {
            session.place.onPlace = { a, b, _ in
                if line1.isEmpty { line1 = a }
                if line2.isEmpty { line2 = b }
            }
        }
    }

    // MARK: Scanning

    private var scanningChrome: some View {
        VStack {
            HStack {
                FloatingIconButton(system: "xmark", label: "Stop scan") { confirmCancel = true }
                Spacer()
                HStack(spacing: 8) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(elapsed(ctx.date)).monospacedDigit()
                    }
                    if session.wallCount > 0 {
                        Text("· \(session.wallCount) walls")
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(.black.opacity(0.55), in: Capsule())
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            Spacer()

            if case .paused(let message) = session.phase {
                VStack(spacing: 12) {
                    Text(message).font(.headline).multilineTextAlignment(.center)
                    Text(CoachCopy.relocalize).foregroundStyle(.secondary)
                    Button("Resume scanning") { session.resume() }.buttonStyle(PrimaryButton())
                    Button("Finish with what I have") { session.complete() }.buttonStyle(SecondaryButton())
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(20)
            } else {
                VStack(spacing: 14) {
                    if !session.coach.isEmpty {
                        coachPill(session.coach)
                    }
                    if let warning = session.warning, warning != session.coach {
                        coachPill(warning)
                    }
                    Button("Finish scan") { session.complete() }
                        .buttonStyle(PrimaryButton(tint: Color(red: 0.32, green: 0.20, blue: 0.62)))
                        .padding(.horizontal, 20)
                }
                .padding(.bottom, 12)
            }
        }
    }

    private func coachPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
            .animation(.easeInOut, value: text)
    }

    private func elapsed(_ now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(session.startedAt)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: After the walk

    private var processing: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Joining up the rooms…").font(.headline)
        }
        .padding(30)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var review: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Check the plan").font(Theme.title(24))
                Text(reviewSummary).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            FloorPreview(floors: session.preview)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)

            VStack(spacing: 10) {
                Text("Missed a room? Keep scanning and it joins this plan.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                Button("Save this home") { askAddress = true }.buttonStyle(PrimaryButton())
                Button("Keep scanning") { session.resume() }.buttonStyle(SecondaryButton())
            }
            .padding(20)
        }
        .background(Theme.paper.ignoresSafeArea())
    }

    private var reviewSummary: String {
        let rooms = session.preview.reduce(0) { $0 + $1.rooms.count }
        let area = session.preview.reduce(0) { $0 + $1.internalArea }
        let levels = session.preview.count > 1 ? " on \(session.preview.count) levels" : ""
        return "\(rooms) rooms\(levels), about \(MeasureFormat.area(area)) inside."
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle)
            Text(message).multilineTextAlignment(.center)
            Button("Resume scanning") { session.resume() }.buttonStyle(PrimaryButton())
            Button("Discard") { session.cancel(); done(nil) }.buttonStyle(SecondaryButton())
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(20)
    }

    private var addressSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Street address", text: $line1).textContentType(.fullStreetAddress)
                    TextField("Suburb, state, postcode", text: $line2).textContentType(.addressCityAndState)
                } footer: {
                    Text("Filled from your location. It's printed on the plan and used to find the satellite image.")
                }
                if saveFailed {
                    Text("The plan couldn't be built from this scan. Keep scanning and try again.")
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Address")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { askAddress = false } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.bold() }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard let json = session.scanJSON,
              let project = store.createProject(scanJSON: json, usdz: session.usdz,
                                                addressLine1: line1.trimmingCharacters(in: .whitespaces),
                                                addressLine2: line2.trimmingCharacters(in: .whitespaces)) else {
            saveFailed = true
            return
        }
        askAddress = false
        done(project)
    }
}

/// Static preview of each level, side by side.
struct FloorPreview: View {
    var floors: [Floor]
    var template: PlanTemplate = .colour

    var body: some View {
        Canvas { context, size in
            guard !floors.isEmpty else { return }
            let gap: CGFloat = 16
            let width = (size.width - gap * CGFloat(floors.count - 1)) / CGFloat(floors.count)
            for (i, floor) in floors.enumerated() {
                guard let b = floor.bounds else { continue }
                let rect = CGRect(x: CGFloat(i) * (width + gap), y: 0, width: width, height: size.height)
                let vp = PlanViewport.fit(min: b.min, max: b.max, in: rect, margin: 20)
                context.withCGContext { cg in
                    var options = PlanDrawOptions()
                    options.minimumFontSize = 8
                    PlanRenderer.draw(floor, in: cg, viewport: vp, style: .make(template, accent: .systemTeal), options: options)
                }
            }
        }
    }
}

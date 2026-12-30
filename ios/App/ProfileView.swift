import PhotosUI
import SwiftUI

/// "Profile": rate your own Hinge profile. Rizzio scores it, says what to fix first, suggests a photo order
/// and rewrites your prompts in your own voice (Premium and Plus). Run it again after you update to see what's done.
struct ProfileView: View {
    @AppStorage("profileReview.goal") private var goal = "matches"
    @AppStorage("profileReview.context") private var context = ""
    @AppStorage("profileReview.answers") private var answers = ""

    @State private var items: [PhotosPickerItem] = []
    @State private var shots: [Data] = []
    @State private var review: ProfileReview?
    @State private var reviewedAt: Date?
    @State private var compare = true
    @State private var isRating = false
    @State private var isLoadingShots = false
    @State private var errorMessage: String?
    @State private var engine = SharedStore.shared.engine

    private static let maxShots = 12

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if let errorMessage {
                        Section { Text(errorMessage).foregroundStyle(.red) }
                    }
                    if engine == .free {
                        Section {
                            Text("Rating your profile needs Premium or Plus. You can switch in You → AI.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let review {
                        reviewSections(review)
                    } else {
                        inputSection
                    }
                    if review != nil {
                        inputSection
                    }
                }
                .themedList()
                .navigationTitle("Profile")
                .onChange(of: review) { _ in
                    withAnimation { proxy.scrollTo("score", anchor: .top) }
                }
            }
            .task { await load() }
            .onAppear { engine = SharedStore.shared.engine }
            .onChange(of: items) { newItems in
                Task { await loadShots(newItems) }
            }
        }
    }

    // MARK: Input

    @ViewBuilder private var inputSection: some View {
        Section {
            picker
            if isLoadingShots {
                ProgressView()
            } else if !shots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(shots.enumerated()), id: \.offset) { i, data in
                            if let image = UIImage(data: data) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 54, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(alignment: .topLeading) {
                                        Text("\(i + 1)")
                                            .font(.caption2.bold())
                                            .padding(4)
                                            .background(.ultraThinMaterial, in: Circle())
                                            .padding(3)
                                    }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Picker("Goal", selection: $goal) {
                Text("Most matches").tag("matches")
                Text("The right people").tag("right_people")
            }
            .pickerStyle(.segmented)
            TextField("Age, age range, city, what's going wrong (optional)", text: $context, axis: .vertical)
                .lineLimit(1...4)
            if review != nil {
                Toggle("Check what I changed since last time", isOn: $compare)
            }
            Button {
                Task { await rate() }
            } label: {
                HStack {
                    Label(isRating ? "Rating… this takes up to a minute" : (review == nil ? "Rate my profile" : "Rate again"), systemImage: "star.leadinghalf.filled")
                    if isRating {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(shots.isEmpty || isRating || isLoadingShots || engine == .free)
            .accessibilityIdentifier("rateProfile")
        } header: {
            Text(review == nil ? "Rate your Hinge" : "Updated your profile? Rate it again")
        } footer: {
            Text("On Hinge, open your profile in View mode and screenshot it top to bottom, then pick the screenshots in that order (up to \(Self.maxShots)). Rizzio rates the photos and prompts, never your looks. Screenshots aren't stored; only the review is kept so the next one can check what you changed.")
        }
    }

    @ViewBuilder private var picker: some View {
        let label = Label(shots.isEmpty ? "Add profile screenshots" : "\(shots.count) screenshot\(shots.count == 1 ? "" : "s") · change", systemImage: "photo.on.rectangle")
        if #available(iOS 17.0, *) {
            // Numbered badges while picking, so the order matches the profile.
            PhotosPicker(selection: $items, maxSelectionCount: Self.maxShots, selectionBehavior: .ordered, matching: .screenshots) { label }
        } else {
            PhotosPicker(selection: $items, maxSelectionCount: Self.maxShots, matching: .screenshots) { label }
        }
    }

    // MARK: Review

    @ViewBuilder private func reviewSections(_ r: ProfileReview) -> some View {
        Section {
            ProfileScoreCard(review: r, reviewedAt: reviewedAt)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .id("score")
        }

        if !r.progress.isEmpty {
            Section("Since last time") {
                ForEach(Array(r.progress.enumerated()), id: \.offset) { _, p in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: p.status == "done" ? "checkmark.circle.fill" : p.status == "partly" ? "circle.lefthalf.filled" : "circle")
                            .foregroundStyle(p.status == "done" ? Color.green : p.status == "partly" ? Color.orange : Color.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.item)
                            if !p.note.isEmpty { Text(p.note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }

        if !r.strengths.isEmpty {
            Section("What's working") {
                ForEach(r.strengths, id: \.self) { s in
                    Label(s, systemImage: "checkmark").foregroundStyle(Theme.ink)
                }
            }
        }

        if !r.fixes.isEmpty {
            Section("Fix these first") {
                ForEach(Array(r.fixes.enumerated()), id: \.offset) { i, f in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(i + 1). \(f.fix)").fontWeight(.semibold)
                        if !f.why.isEmpty { Text(f.why).font(.callout).foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 2)
                }
            }
        }

        if !r.prompts.isEmpty {
            Section {
                ForEach(Array(r.prompts.enumerated()), id: \.offset) { _, plan in
                    PromptPlanCard(plan: plan, limit: r.charLimit)
                }
            } header: {
                Text("Your prompts")
            } footer: {
                Text("Tap an option to copy it. ★ is the one Rizzio would use. \"Only if true\" means Rizzio guessed: use it only if it's really you.")
            }
        }

        if !r.photoOrder.isEmpty || !r.missingPhotos.isEmpty {
            Section("Photo order") {
                ForEach(Array(r.photoOrder.enumerated()), id: \.offset) { i, slot in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)").font(.headline).foregroundStyle(Theme.accent).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(slot.photo)
                            if !slot.job.isEmpty { Text(slot.job).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                if !r.missingPhotos.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Missing").fontWeight(.semibold)
                        Text(r.missingPhotos.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }

        if !r.audit.isEmpty {
            Section("Every part, rated") {
                ForEach(Array(r.audit.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 10) {
                        VerdictIcon(verdict: row.verdict)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.field).fontWeight(.semibold)
                            if !row.now.isEmpty { Text(row.now).font(.callout) }
                            if !row.why.isEmpty { Text(row.why).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }

        if !r.habits.isEmpty {
            Section("Hinge habits") {
                ForEach(r.habits, id: \.self) { h in
                    Label(h, systemImage: "lightbulb").foregroundStyle(Theme.ink)
                }
            }
        }

        if !r.questions.isEmpty {
            Section {
                ForEach(r.questions, id: \.self) { q in
                    Text("• \(q)")
                }
                TextField("Your answers (one line each is fine)", text: $answers, axis: .vertical)
                    .lineLimit(3...8)
                    .accessibilityIdentifier("profileAnswers")
                Button("Rewrite my prompts with these") { Task { await rate() } }
                    .disabled(shots.isEmpty || isRating || answers.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || engine == .free)
            } header: {
                Text("Give Rizzio better material")
            } footer: {
                Text(shots.isEmpty
                    ? "Add your screenshots again below to rate with your answers."
                    : "Your answers count as true facts about you, so Rizzio can use them in your prompts.")
            }
        }
    }

    // MARK: Actions

    private func load() async {
        do {
            let res = try await RizzAPI.profileReview()
            review = res.review
            reviewedAt = res.reviewedAt.flatMap(Self.parseDate)
            errorMessage = nil
        } catch RizzError.notConfigured {
            // No server yet: Setup says what to do.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor private func loadShots(_ picked: [PhotosPickerItem]) async {
        isLoadingShots = true
        defer { isLoadingShots = false }
        var out: [Data] = []
        for item in picked {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let jpeg = ImageTools.compressedJPEG(from: data, maxDimension: 1568, quality: 0.6) else { continue }
            out.append(jpeg)
        }
        shots = out
        errorMessage = out.count < picked.count ? "Couldn't read \(picked.count - out.count) of the screenshots." : nil
    }

    @MainActor private func rate() async {
        guard !shots.isEmpty else { return }
        isRating = true
        defer { isRating = false }
        do {
            let res = try await RizzAPI.reviewProfile(screenshots: shots, goal: goal, context: context, answers: answers, fresh: !compare)
            review = res.review
            reviewedAt = res.reviewedAt.flatMap(Self.parseDate)
            compare = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }
}

/// The overall score ring, the one-line verdict and the section scores.
struct ProfileScoreCard: View {
    let review: ProfileReview
    let reviewedAt: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Theme.hairline, lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: Double(review.score) / 10)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(review.score)").font(Theme.serif(.title2, weight: .bold))
                        Text("/10").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 76, height: 76)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Score \(review.score) out of 10")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your Hinge").font(Theme.serif(.title3, weight: .bold))
                    Text(review.headline).font(.callout)
                    if let reviewedAt {
                        Text("Rated \(reviewedAt.formatted(.relative(presentation: .named)))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if !review.sections.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(review.sections.enumerated()), id: \.offset) { _, s in
                        VStack(spacing: 2) {
                            Text("\(s.score)").font(.headline)
                            Text(s.name).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }
                ForEach(Array(review.sections.enumerated()), id: \.offset) { _, s in
                    if !s.note.isEmpty {
                        Text("\(s.name): \(s.note)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// One prompt slot: what's there now, the verdict, and options to copy (with Hinge's character count).
struct PromptPlanCard: View {
    let plan: ProfileReview.PromptPlan
    let limit: Int
    @State private var copied: Int?

    private var title: String { plan.newPrompt.isEmpty ? plan.prompt : plan.newPrompt }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                VerdictBadge(verdict: plan.verdict)
            }
            if plan.verdict == "swap" && !plan.prompt.isEmpty {
                Text("Instead of \"\(plan.prompt)\"").font(.caption).foregroundStyle(.secondary)
            }
            if !plan.current.isEmpty {
                Text("Now: \(plan.current)").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(plan.options.enumerated()), id: \.offset) { i, option in
                Button {
                    UIPasteboard.general.string = option.text
                    Haptics.success()
                    copied = i
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if copied == i { copied = nil } }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 6) {
                            if i + 1 == plan.pick {
                                Image(systemName: "star.fill").font(.caption).foregroundStyle(Theme.accent)
                            }
                            Text(option.text)
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                        }
                        HStack(spacing: 8) {
                            Text("\(option.chars)/\(limit)")
                                .foregroundStyle(option.chars > limit ? Color.red : Color.secondary)
                            if option.onlyIfTrue {
                                Text("only if true").foregroundStyle(.orange)
                            }
                            Text(copied == i ? "Copied" : option.why)
                                .foregroundStyle(copied == i ? Color.green : Color.secondary)
                                .lineLimit(1)
                        }
                        .font(.caption)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(i + 1 == plan.pick ? Theme.accent.opacity(0.10) : Theme.background)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

struct VerdictBadge: View {
    let verdict: String

    private var style: (label: String, color: Color) {
        switch verdict {
        case "keep": return ("Keep", .green)
        case "drop": return ("Drop", .red)
        case "swap": return ("Swap", .orange)
        case "add": return ("Add", .blue)
        default: return ("Fix", .orange)
        }
    }

    var body: some View {
        let (label, color) = style
        Text(label)
            .font(.caption.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct VerdictIcon: View {
    let verdict: String

    var body: some View {
        switch verdict {
        case "keep": Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case "drop": Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        default: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

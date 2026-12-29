import SwiftUI
import FoxBuddyKit

/// The den: Narmeset, his vitals, and today's habits.
struct DenView: View {
    @EnvironmentObject var den: DenModel
    @State private var editing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    stage
                    VitalsRow(vitals: den.vitals)
                    habits
                    restDay
                }
                .padding(.horizontal, 20).padding(.bottom, 32)
            }
            .background(DenBackground().ignoresSafeArea())
            .overlay(alignment: .top) {
                if let m = den.milestone {
                    MilestoneBanner(habit: m.habit, days: m.days) { withAnimation { den.milestone = nil } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task { try? await Task.sleep(for: .seconds(8)); withAnimation { den.milestone = nil } }
                }
            }
            .animation(.spring(duration: 0.4), value: den.milestone?.days)
            .navigationDestination(for: String.self) { HabitDetailView(habitID: $0) }
            .navigationTitle("Den")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Habits and settings")
                }
            }
            .sheet(isPresented: $editing) { HabitsView().environmentObject(den) }
            .refreshable { await den.syncHealth() }
        }
    }

    private var stage: some View {
        VStack(spacing: 10) {
            DenScene()
            Text(den.look.line)
                .font(.callout.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .padding(.top, 8)
    }

    private var habits: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Today").font(.headline).foregroundStyle(.white.opacity(0.9))
            ForEach(den.ledger.activeHabits) { h in
                HabitRow(habit: h, completion: den.ledger.completion(h, on: den.today),
                         progress: den.progressText(h), streak: den.ledger.streak(h, today: den.today)) { den.tap(h) }
            }
            if den.healthState == .notAsked, den.ledger.activeHabits.contains(where: \.fromHealth) {
                Button { Task { await den.connectHealth() } } label: {
                    Label("Connect Apple Health for steps, exercise and sleep", systemImage: "heart.text.square")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Color.foxOrange)
            }
        }
    }

    private var restDay: some View {
        Toggle(isOn: Binding(get: { den.isRestDay }, set: { den.setRestDay($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Rest day").font(.subheadline.weight(.semibold))
                Text("Today won't count against him.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(Color.foxOrange)
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct VitalsRow: View {
    var vitals: Vitals
    var body: some View {
        HStack(spacing: 10) {
            ForEach(vitals.meters, id: \.self) { m in
                let v = vitals[m] ?? 0
                VStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(.white.opacity(0.12), lineWidth: 6)
                        Circle().trim(from: 0, to: v).stroke(Color.meter(m), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeOut(duration: 0.6), value: v)
                        Image(systemName: m.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.meter(m))
                    }
                    .frame(width: 54, height: 54)
                    Text(m.title).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(m.title), \(Int((v * 100).rounded())) percent")
            }
        }
        .padding(.vertical, 14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct HabitRow: View {
    var habit: Habit
    var completion: Double
    var progress: String
    var streak: Int
    var onTap: () -> Void

    var body: some View {
        HStack(spacing: 14) {
          NavigationLink(value: habit.id) {
           HStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.meter(habit.meter).opacity(completion >= 1 ? 0.95 : 0.18))
                Image(systemName: habit.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(completion >= 1 ? Color.black.opacity(0.75) : Color.meter(habit.meter))
            }
            .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(habit.name).font(.body.weight(.semibold)).foregroundStyle(.white)
                Text(progress).font(.caption).foregroundStyle(.white.opacity(0.6))
                ProgressView(value: completion).tint(Color.meter(habit.meter)).padding(.top, 2)
            }
            Spacer(minLength: 8)
            if streak >= 2 {
                Label("\(streak)", systemImage: "flame.fill").font(.caption.weight(.semibold))
                    .foregroundStyle(Color.foxOrange).accessibilityLabel("\(streak) days in a row")
            }
           }
           .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
            if habit.source == .tap {
                Button(action: onTap) {
                    Image(systemName: habit.target <= 1 ? (completion >= 1 ? "checkmark.circle.fill" : "circle") : "plus.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(completion >= 1 ? Color.meter(habit.meter) : .white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(habit.target <= 1 ? (completion >= 1 ? "Mark \(habit.name) not done" : "Mark \(habit.name) done") : "Add one to \(habit.name)")
            } else {
                Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.white.opacity(0.35))
                    .accessibilityLabel("From Apple Health")
            }
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// His den at dusk: a deep, cool room with a warm glow behind him, so his glowing outline reads.
struct DenBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.10, blue: 0.14), Color(red: 0.11, green: 0.16, blue: 0.20)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.foxOrange.opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.2),
                           startRadius: 10, endRadius: 260)
        }
    }
}

extension Color {
    static let foxOrange = Color(red: 1.0, green: 0.48, blue: 0.27)
    static func meter(_ m: Meter) -> Color {
        switch m {
        case .energy: return Color(red: 1.0, green: 0.74, blue: 0.30)
        case .rest: return Color(red: 0.55, green: 0.66, blue: 1.0)
        case .focus: return Color(red: 0.46, green: 0.86, blue: 0.70)
        case .spirit: return Color(red: 1.0, green: 0.55, blue: 0.66)
        }
    }
}

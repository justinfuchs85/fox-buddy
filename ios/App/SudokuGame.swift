import SwiftUI
import FoxBuddyKit

/// Sudoku in the den: today's puzzle at three levels, no timer, no mistake counter. Clashes show quietly;
/// notes, erase and undo; progress is kept if you leave and come back.
struct SudokuGame: View {
    var end: (String) -> Void

    struct Save: Codable { var day: String; var level: Sudoku.Level; var puzzle: Sudoku; var grid: [Int]; var notes: [Int]; var done: Bool }
    @State private var save: Save
    @State private var selected: Int?
    @State private var noting = false
    @State private var undo: [([Int], [Int])] = []
    @State private var placed = 0

    init(end: @escaping (String) -> Void) {
        self.end = end
        let today = Day(Date()).key
        if let d = UserDefaults.standard.data(forKey: "sudoku.save"), let s = try? JSONDecoder().decode(Save.self, from: d), s.day == today {
            _save = State(initialValue: s)
        } else {
            let level = (UserDefaults.standard.string(forKey: "sudoku.level")).flatMap(Sudoku.Level.init) ?? .gentle
            _save = State(initialValue: Self.fresh(level))
        }
    }

    static func fresh(_ level: Sudoku.Level) -> Save {
        let p = Sudoku.daily(Day(Date()), level: level)
        return Save(day: Day(Date()).key, level: level, puzzle: p, grid: p.givens, notes: Array(repeating: 0, count: 81), done: false)
    }

    var body: some View {
        let clashes = Sudoku.conflicts(save.grid)
        VStack(spacing: 18) {
            HStack(spacing: 8) {
                ForEach(Sudoku.Level.allCases, id: \.self) { l in
                    Button(l.title) { pick(l) }
                        .font(.fg(12, .heavy, relativeTo: .caption)).textCase(.uppercase).tracking(1.2)
                        .foregroundStyle(l == save.level ? Color.fgSurface : Color.fgInk)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 2).fill(l == save.level ? Color.fgSage : Color.clear))
                        .overlay { if l != save.level { RoundedRectangle(cornerRadius: 2).stroke(Color.fgLine, lineWidth: 1) } }
                        .accessibilityAddTraits(l == save.level ? .isSelected : [])
                }
                Spacer()
                Text("Today's").font(.fgCaption).foregroundStyle(Color.fgMuted)
            }
            .padding(.top, 12)

            GeometryReader { g in
                let side = min(g.size.width, g.size.height), cell = side / 9
                ZStack(alignment: .topLeading) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 0), count: 9), spacing: 0) {
                        ForEach(0..<81, id: \.self) { i in cellView(i, size: cell, clash: clashes.contains(i)) }
                    }
                    Canvas { ctx, s in
                        for k in 0...9 {
                            let w: CGFloat = k % 3 == 0 ? 1.5 : 0.6, o: Double = k % 3 == 0 ? 0.85 : 0.25, p = CGFloat(k) * cell
                            var a = Path(); a.move(to: CGPoint(x: p, y: 0)); a.addLine(to: CGPoint(x: p, y: side))
                            var b = Path(); b.move(to: CGPoint(x: 0, y: p)); b.addLine(to: CGPoint(x: side, y: p))
                            ctx.stroke(a, with: .color(Color.fgInk.opacity(o)), lineWidth: w)
                            ctx.stroke(b, with: .color(Color.fgInk.opacity(o)), lineWidth: w)
                        }
                    }
                    .frame(width: side, height: side)
                    .allowsHitTesting(false)
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)

            HStack(spacing: 6) {
                ForEach(1...9, id: \.self) { d in
                    let left = 9 - save.grid.filter { $0 == d }.count
                    Button { enter(d) } label: {
                        VStack(spacing: 1) {
                            Text("\(d)").font(.fg(20, .bold, relativeTo: .title3))
                            Text(left > 0 ? "\(left)" : " ").font(.fg(9, .semibold, relativeTo: .caption2)).foregroundStyle(Color.fgMuted)
                        }
                        .foregroundStyle(left > 0 ? Color.fgInk : Color.fgLineStrong)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .overlay(DraftedEdges().stroke(Color.fgLine, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(d), \(left) left")
                }
            }
            HStack(spacing: 28) {
                Button(noting ? "Notes on" : "Notes") { noting.toggle() }
                    .buttonStyle(DraftedButtonStyle(kind: .link)).foregroundStyle(noting ? Color.fgSageText : Color.fgInk)
                    .accessibilityAddTraits(noting ? .isSelected : [])
                Button("Erase") { erase() }.buttonStyle(DraftedButtonStyle(kind: .link))
                Button("Undo") { back() }.buttonStyle(DraftedButtonStyle(kind: .link)).disabled(undo.isEmpty).opacity(undo.isEmpty ? 0.4 : 1)
                Spacer()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.impact(weight: .light), trigger: placed)
        .onChange(of: save.grid) { _, _ in keep() }
        .onChange(of: save.notes) { _, _ in keep() }
    }

    @ViewBuilder private func cellView(_ i: Int, size: CGFloat, clash: Bool) -> some View {
        let v = save.grid[i], given = save.puzzle.givens[i] != 0, on = selected == i
        let sel = selected.map { save.grid[$0] } ?? 0
        let peer = selected.map { Self.peers($0, i) } ?? false
        Button { selected = i } label: {
            ZStack {
                Rectangle().fill(on ? Color.fgSage.opacity(0.35) : (v != 0 && v == sel) ? Color.fgSage.opacity(0.18) : peer ? Color.fgRaised : Color.clear)
                if v != 0 {
                    Text("\(v)").font(.fg(size * 0.5, given ? .heavy : .semibold))
                        .foregroundStyle(clash && !given ? Color(hex: 0xFF94B6) : given ? Color.fgInk : Color.fgSageText)
                } else if save.notes[i] != 0 {
                    VStack(spacing: 0) {
                        ForEach(0..<3, id: \.self) { r in
                            HStack(spacing: 0) {
                                ForEach(1...3, id: \.self) { c in
                                    let d = r * 3 + c
                                    Text(save.notes[i] & (1 << d) != 0 ? "\(d)" : " ").font(.fg(size * 0.22, .semibold))
                                        .foregroundStyle(Color.fgMuted).frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                    .padding(2)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Row \(i / 9 + 1), column \(i % 9 + 1), \(v == 0 ? "empty" : "\(v)")\(given ? ", given" : "")\(clash && !given ? ", clashes" : "")")
    }

    static func peers(_ a: Int, _ b: Int) -> Bool {
        a / 9 == b / 9 || a % 9 == b % 9 || (a / 27 == b / 27 && a % 9 / 3 == b % 9 / 3)
    }

    private func enter(_ d: Int) {
        guard !save.done, let i = selected, save.puzzle.givens[i] == 0 else { return }
        undo.append((save.grid, save.notes))
        if noting {
            save.notes[i] ^= 1 << d
        } else {
            save.grid[i] = save.grid[i] == d ? 0 : d
            save.notes[i] = 0
            if save.grid[i] != 0 {
                placed += 1
                // a placed number clears it from the notes around it
                for j in 0..<81 where Self.peers(i, j) { save.notes[j] &= ~(1 << d) }
            }
            if save.puzzle.solved(save.grid) {
                save.done = true; keep()
                end(["Solved. He'd like the credit, but it was all you.", "Solved. That's a better use of ten minutes than most.", "Every box filled. He's taking a victory lap."].randomElement()!)
            }
        }
    }
    private func erase() {
        guard let i = selected, save.puzzle.givens[i] == 0, save.grid[i] != 0 || save.notes[i] != 0 else { return }
        undo.append((save.grid, save.notes)); save.grid[i] = 0; save.notes[i] = 0
    }
    private func back() { if let (g, n) = undo.popLast() { save.grid = g; save.notes = n } }
    private func pick(_ l: Sudoku.Level) {
        guard l != save.level else { return }
        UserDefaults.standard.set(l.rawValue, forKey: "sudoku.level")
        save = Self.fresh(l); selected = nil; undo = []
    }
    private func keep() { if let d = try? JSONEncoder().encode(save) { UserDefaults.standard.set(d, forKey: "sudoku.save") } }
}

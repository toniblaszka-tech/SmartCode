import SwiftData
import SwiftUI
import XCTest
import SmartCodeKit
@testable import SmartCode

@MainActor
final class WorkLogAppTests: XCTestCase {
    private func store(_ url: URL) throws -> ModelContainer {
        try ModelContainer(for: Persistence.schema, configurations: ModelConfiguration(schema: Persistence.schema, url: url))
    }

    func testTheSummaryIsStoredWithTheMessage() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).store")
        defer { for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + e) } }
        let began = Date(timeIntervalSince1970: 1_700_000_000)
        try {
            let container = try store(url)
            let context = container.mainContext
            let thread = ChatThread(title: "T")
            context.insert(thread)
            for (i, end) in [24.0, nil].enumerated() {
                let m = StoredMessage(role: .assistant, text: "A\(i)")
                m.createdAt = began.addingTimeInterval(Double(i))
                m.thread = thread
                context.insert(m)
                var log = WorkLog(startedAt: began)
                log.start(.search, now: began)
                log.aliveAt = began.addingTimeInterval(9)
                if let end { log.close(.done, now: began.addingTimeInterval(end)); m.isComplete = true }
                m.workLog = log
            }
            try context.save()
        }()
        // Another start of the app.
        let container = try store(url)
        let messages = try container.mainContext.fetch(FetchDescriptor<StoredMessage>(sortBy: [SortDescriptor(\.createdAt)]))
        XCTAssertEqual(messages[0].workLog?.elapsed(), 24)
        XCTAssertEqual(messages[0].workLog?.steps.map(\.stage), [.search])
        messages[1].markCutOff()
        XCTAssertEqual(messages[1].workLog?.outcome, .interrupted)
        XCTAssertEqual(messages[1].workLog?.elapsed(), 9, "until the app was ended, not until it was opened again")
        XCTAssertNotNil(messages[1].interruptedAt)
    }

    func testOneWorkingLinePerAnswerThatKeepsItsPlace() {
        let q1 = StoredMessage(role: .user, text: "1"), a1 = StoredMessage(role: .assistant, text: "1"), q2 = StoredMessage(role: .user, text: "2")
        a1.workLog = WorkLog()
        let sent = ChatRow.rows(of: [q1, a1, q2], live: true).map(\.id)
        XCTAssertEqual(sent, [q1.id.uuidString, "work-\(q1.id)", a1.id.uuidString, q2.id.uuidString, "work-\(q2.id)"])
        let a2 = StoredMessage(role: .assistant, text: "")
        let writing = ChatRow.rows(of: [q1, a1, q2, a2], live: true).map(\.id)
        XCTAssertEqual(Array(writing.prefix(5)), sent, "the line stays when the answer begins")
        a2.workLog = WorkLog()
        XCTAssertEqual(ChatRow.rows(of: [q1, a1, q2, a2], live: false).map(\.id), writing, "and when it ends")
        XCTAssertEqual(ChatRow.rows(of: [q1, StoredMessage(role: .assistant, text: "alt")], live: false).count, 2, "old answers without steps have none")
    }

    func testStatusTexts() {
        var log = WorkLog()
        var seen = [log.statusTitle]
        for s in [ActivityEntry.Stage.model, .think, .search, .plan, .check, .write] { log.start(s); seen.append(log.statusTitle) }
        for w in ["text", "code", "file"] { log.writing(w); seen.append(log.statusTitle) }
        XCTAssertEqual(Set(seen).count, seen.count - 1, "each stage has its own words (preparing the answer appears twice)")
        XCTAssertFalse(seen.contains(""))
        log.needsApproval(true)
        XCTAssertFalse(seen.contains(log.statusTitle))
        XCTAssertEqual(WorkLog.spoken(24, locale: Locale(identifier: "de_DE")), "24 Sekunden")
        XCTAssertEqual(WorkLog.clock(65), "1:05"); XCTAssertEqual(WorkLog.clock(3_725), "1:02:05")
    }

    /// Dots, check marks and meters: from the theme, and visible on its menu in light and dark mode.
    func testMarksAreVisibleInEveryTheme() {
        func luminance(_ c: Color, _ style: UIUserInterfaceStyle, on back: UIColor? = nil) -> Double {
            let ui = UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
            return AppTheme.luminance(String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255)))
        }
        // Own themes too, also ones whose accent equals the background.
        let own = [AppTheme(id: "custom", name: "", primaryHex: "101010", accentHex: "101114", backgroundHex: "101114"),
                   AppTheme(id: "custom", name: "", primaryHex: "FFFFFF", accentHex: "FFFFFF", backgroundHex: "FFFFFF"),
                   AppTheme(id: "custom", name: "", primaryHex: "FF00AA", accentHex: "FF00AA", backgroundHex: nil)]
        var tints = Set<String>()
        for theme in AppTheme.presets + own {
            let styles: [UIUserInterfaceStyle] = theme.forcedScheme.map { $0 == .dark ? [.dark] : [.light] } ?? [.light, .dark]
            for style in styles {
                let a = luminance(theme.markTint, style), b = luminance(theme.pageBackground, style)
                XCTAssertGreaterThan((max(a, b) + 0.05) / (min(a, b) + 0.05), 1.7, "\(theme.id) \(style.rawValue)")
            }
            tints.insert(theme.markTint.hexString)
        }
        XCTAssertGreaterThan(tints.count, 8, "the colour follows the theme")
    }
}

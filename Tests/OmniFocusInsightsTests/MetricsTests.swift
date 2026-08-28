import XCTest
@testable import OmniFocusInsights

final class MetricsTests: XCTestCase {
    func testCompletedAndOverdueTasksAreSeparated() {
        let now = Date(timeIntervalSince1970: 1_730_000_000)
        let folder = FolderItem(id: "f", name: "交付项目", parentID: "")
        let project = ProjectItem(id: "p", name: "项目管理", folderID: "f", completed: false, dropped: false, onHold: false, completedAt: nil, dueAt: nil)
        let group = TaskItem(id: "g", projectID: "p", projectName: "周例行", parentID: "", completed: false, dropped: false, repeating: false, hasChildren: true, completedAt: nil, dueAt: nil, createdAt: nil)
        let done = TaskItem(id: "a", projectID: "p", projectName: "动作", parentID: "g", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: now, dueAt: nil, createdAt: nil)
        let late = TaskItem(id: "b", projectID: "p", projectName: "动作", parentID: "g", completed: false, dropped: false, repeating: false, hasChildren: false, completedAt: nil, dueAt: now.addingTimeInterval(-60), createdAt: nil)
        let result = Metrics.make(Snapshot(tasks: [group, done, late], projects: [project], folders: [folder], inboxCount: 2), period: .year, now: now)
        XCTAssertEqual(result.completedActions, 1)
        XCTAssertEqual(result.overdue, 1)
        XCTAssertEqual(result.workProjects.first?.name, "动作")
        XCTAssertEqual(result.workProjects.first?.domain, "交付项目")
    }

    func testParserAcceptsAppleScriptCarriageReturnsAndFindsTopFolder() {
        let text = "F\tf\t交付项目\tdocument\rP\tp\t项目管理\tf\tfalse\tfalse\tfalse\t\t\rT\ta\t动作\tp\t\ttrue\tfalse\t0\t0\t2026-08-10T09:00:00\t\t\t\rI\t3\r"
        let snapshot = OmniFocusReader.parse(text)
        XCTAssertEqual(snapshot.folders.count, 1)
        XCTAssertEqual(snapshot.projects.count, 1)
        XCTAssertEqual(snapshot.tasks.count, 1)
        XCTAssertEqual(snapshot.inboxCount, 3)
        let dashboard = Metrics.make(snapshot, period: .year, now: Date(timeIntervalSince1970: 1_780_000_000))
        XCTAssertEqual(dashboard.completedActions, 1)
    }

    func testDuplicateTaskIDsAreMergedWithoutDoubleCounting() {
        let now = Date(timeIntervalSince1970: 1_730_000_000)
        let project = ProjectItem(id: "p", name: "项目", folderID: "", completed: false, dropped: false, onHold: false, completedAt: nil, dueAt: nil)
        let older = TaskItem(id: "repeat", projectID: "p", projectName: "阅读", parentID: "", completed: false, dropped: false, repeating: true, hasChildren: false, completedAt: nil, dueAt: nil, createdAt: now.addingTimeInterval(-86_400))
        let newer = TaskItem(id: "repeat", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: true, hasChildren: false, completedAt: now, dueAt: nil, createdAt: now)
        let result = Metrics.make(Snapshot(tasks: [older, newer], projects: [project], folders: [], inboxCount: 0), period: .year, now: now)
        XCTAssertEqual(result.completedActions, 1)
        XCTAssertEqual(result.completedProjects, 1)
        XCTAssertEqual(result.workProjects.first?.completedInPeriod, 1)
    }

    func testQuickSyncMergesRecentDataWithoutDiscardingHistory() {
        let oldDate = Date(timeIntervalSince1970: 1_600_000_000)
        let newDate = Date(timeIntervalSince1970: 1_730_000_000)
        let project = ProjectItem(id: "p", name: "项目", folderID: "", completed: false, dropped: false, onHold: false, completedAt: nil, dueAt: nil)
        let historical = TaskItem(id: "history", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: oldDate, dueAt: nil, createdAt: oldDate)
        let oldCurrent = TaskItem(id: "current", projectID: "p", projectName: "阅读", parentID: "", completed: false, dropped: false, repeating: false, hasChildren: false, completedAt: nil, dueAt: nil, createdAt: oldDate)
        let refreshedCurrent = TaskItem(id: "current", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: newDate, dueAt: nil, createdAt: oldDate)
        let cached = Snapshot(tasks: [historical, oldCurrent], projects: [project], folders: [], inboxCount: 1)
        let update = Snapshot(tasks: [refreshedCurrent], projects: [project], folders: [], inboxCount: 3)
        let merged = Snapshot.merging(cached: cached, update: update)
        XCTAssertEqual(merged.tasks.count, 2)
        XCTAssertEqual(merged.tasks.first(where: { $0.id == "current" })?.completedAt, newDate)
        XCTAssertEqual(merged.inboxCount, 3)
    }

    func testFrequencyCountComparesAdjacentPeriods() {
        let calendar = Calendar.current
        let anchor = Date(timeIntervalSince1970: 1_730_000_000)
        let thisMonth = calendar.dateInterval(of: .month, for: anchor)!
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: anchor)!
        let lastMonthStart = calendar.dateInterval(of: .month, for: lastMonth)!.start
        let project = ProjectItem(id: "p", name: "项目", folderID: "", completed: false, dropped: false, onHold: false, completedAt: nil, dueAt: nil)
        let recent = TaskItem(id: "recent", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: true, hasChildren: false, completedAt: thisMonth.start, dueAt: nil, createdAt: nil)
        let previous = TaskItem(id: "previous", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: true, hasChildren: false, completedAt: lastMonthStart, dueAt: nil, createdAt: nil)
        let work = Metrics.make(Snapshot(tasks: [recent, previous], projects: [project], folders: [], inboxCount: 0), period: .month, now: anchor).workProjects[0]
        XCTAssertEqual(Metrics.completionCount(work, period: .month, anchor: anchor), 1)
        XCTAssertEqual(Metrics.completionCount(work, period: .month, anchor: lastMonth), 1)
    }

    func testDashboardFrequencyAggregatesAllCompletedActions() {
        let calendar = Calendar.current
        let anchor = Date(timeIntervalSince1970: 1_730_000_000)
        let month = calendar.dateInterval(of: .month, for: anchor)!
        let project = ProjectItem(id: "p", name: "项目", folderID: "", completed: false, dropped: false, onHold: false, completedAt: nil, dueAt: nil)
        let firstWeek = TaskItem(id: "first", projectID: "p", projectName: "写作", parentID: "", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: month.start, dueAt: nil, createdAt: nil)
        let secondWeek = TaskItem(id: "second", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: calendar.date(byAdding: .day, value: 8, to: month.start), dueAt: nil, createdAt: nil)
        let dashboard = Metrics.make(Snapshot(tasks: [firstWeek, secondWeek], projects: [project], folders: [], inboxCount: 0), period: .month, now: anchor)

        let points = Metrics.frequency(dashboard, period: .month, anchor: anchor)

        XCTAssertEqual(points.reduce(0) { $0 + $1.count }, 2)
        XCTAssertEqual(points.filter { $0.count > 0 }.count, 2)
    }

    func testStatusCountsExcludeHistoricalCompletedActions() {
        let calendar = Calendar.current
        let anchor = Date(timeIntervalSince1970: 1_730_000_000)
        let month = calendar.dateInterval(of: .month, for: anchor)!
        let project = ProjectItem(id: "p", name: "项目", folderID: "", completed: false, dropped: false, onHold: false, completedAt: nil, dueAt: nil)
        let old = TaskItem(id: "old", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: calendar.date(byAdding: .month, value: -1, to: month.start), dueAt: nil, createdAt: nil)
        let current = TaskItem(id: "current", projectID: "p", projectName: "阅读", parentID: "", completed: true, dropped: false, repeating: false, hasChildren: false, completedAt: month.start, dueAt: nil, createdAt: nil)
        let dashboard = Metrics.make(Snapshot(tasks: [old, current], projects: [project], folders: [], inboxCount: 0), period: .month, now: anchor)

        let completed = Metrics.statusCounts(dashboard, period: .month, anchor: anchor).first(where: { $0.label == "已完成" })?.count

        XCTAssertEqual(completed, 1)
    }
}

import SwiftUI
import Charts
import AppKit

enum Period: String, CaseIterable, Identifiable, Codable { case week = "周", month = "月", year = "年"; var id: String { rawValue } }

struct TaskItem: Identifiable, Codable, Sendable {
    let id, projectID, projectName, parentID: String
    let completed, dropped, repeating, hasChildren: Bool
    let completedAt, dueAt, createdAt: Date?
}
struct ProjectItem: Identifiable, Codable, Sendable { let id, name, folderID: String; let completed, dropped, onHold: Bool; let completedAt, dueAt: Date? }
struct FolderItem: Identifiable, Codable, Sendable { let id, name, parentID: String }
struct Snapshot: Codable, Sendable {
    let tasks: [TaskItem]
    let projects: [ProjectItem]
    let folders: [FolderItem]
    let inboxCount: Int

    /// 快速同步只返回未完成事项和近 12 个月完成记录；历史快照保留其余已完成记录。
    static func merging(cached: Snapshot?, update: Snapshot) -> Snapshot {
        guard let cached else { return update }
        var tasks = Dictionary(cached.tasks.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for task in update.tasks { tasks[task.id] = task }
        return Snapshot(tasks: Array(tasks.values), projects: update.projects, folders: update.folders, inboxCount: update.inboxCount)
    }
}

struct FrequencyPoint: Identifiable { let date: Date; let label: String; let count: Int; var id: Date { date } }
struct CountPoint: Identifiable { let label: String; let count: Int; var id: String { label } }
struct WorkProject: Identifiable {
    let id, name, path: String, domain: String
    let actions: [TaskItem]
    let completedInPeriod, openCount, overdueCount: Int
    let latestCompletion, oldestOverdue: Date?
    let averageInterval, longestGap: Int?
    var completionEvents: [TaskItem] { actions.filter { $0.completedAt != nil } }
}
struct Dashboard {
    let completedActions, completedProjects, overdue, inbox: Int
    let workProjects: [WorkProject]
    var completedWorkProjects: [WorkProject] { workProjects.filter { $0.completedInPeriod > 0 } }
    var overdueProjects: [WorkProject] { workProjects.filter { $0.overdueCount > 0 }.sorted { ($0.oldestOverdue ?? .distantFuture) < ($1.oldestOverdue ?? .distantFuture) } }
}

enum Metrics {
    static func isWithin(_ date: Date, _ interval: DateInterval) -> Bool {
        date >= interval.start && date < interval.end
    }

    /// OmniFocus 在同步、完成重复事项等短暂状态下可能返回同一任务的多个记录。
    /// 统计前按 ID 合并，优先保留完成/创建时间较新的记录，避免重复计数和字典断言崩溃。
    static func deduplicatedTasks(_ tasks: [TaskItem]) -> [TaskItem] {
        var result: [String: TaskItem] = [:]
        for task in tasks {
            guard let existing = result[task.id] else {
                result[task.id] = task
                continue
            }
            let existingDate = existing.completedAt ?? existing.createdAt ?? .distantPast
            let candidateDate = task.completedAt ?? task.createdAt ?? .distantPast
            if candidateDate >= existingDate { result[task.id] = task }
        }
        return Array(result.values)
    }

    static func bounds(_ period: Period, _ now: Date) -> DateInterval {
        let calendar = Calendar.current
        switch period { case .week: return calendar.dateInterval(of: .weekOfYear, for: now)!; case .month: return calendar.dateInterval(of: .month, for: now)!; case .year: return calendar.dateInterval(of: .year, for: now)! }
    }

    // “工作项目”只取任务树中最深的一层容器；上层项目仅作为路径和筛选。
    static func make(_ snapshot: Snapshot, period: Period, now: Date = .now) -> Dashboard {
        let interval = bounds(period, now)
        let activeProjectIDs = Set(snapshot.projects.filter { !$0.dropped && !$0.onHold }.map(\.id))
        let usable = deduplicatedTasks(snapshot.tasks.filter { activeProjectIDs.contains($0.projectID) && !$0.dropped })
        let taskByID = Dictionary(usable.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let projectByID = Dictionary(snapshot.projects.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let folders = Dictionary(snapshot.folders.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

        func folderPath(_ id: String) -> [String] {
            var current = id; var result: [String] = []; var seen = Set<String>()
            while let folder = folders[current], !seen.contains(current) { result.append(folder.name); seen.insert(current); current = folder.parentID }
            return result.reversed()
        }
        func ancestorNames(_ task: TaskItem) -> [String] {
            var current = task.parentID; var names: [String] = []; var seen = Set<String>()
            while let parent = taskByID[current], !seen.contains(current) { names.append(parent.projectName); seen.insert(current); current = parent.parentID }
            return names.reversed()
        }
        // 统计单元是没有下级的末端事项，不再把“英语”“暑期作业”等分类容器作为项目。
        // 同一路径、同名的重复事项合并为一个频率序列，避免每次重复生成后被拆散。
        let leaves = usable.filter { !$0.hasChildren }
        func pathParts(_ task: TaskItem) -> [String] {
            folderPath(projectByID[task.projectID]?.folderID ?? "") + ancestorNames(task) + [task.projectName]
        }
        let groups = Dictionary(grouping: leaves, by: { pathParts($0).joined(separator: "\u{1F}") })
        let work = groups.values.compactMap { actions -> WorkProject? in
            guard let seed = actions.first else { return nil }
            guard !actions.isEmpty else { return nil }
            let done = actions.filter { $0.completedAt.map { isWithin($0, interval) } == true }.count
            let open = actions.filter { !$0.completed }.count
            let overdue = actions.filter { !$0.completed && $0.dueAt.map { $0 < now } == true }.count
            let dates = actions.compactMap(\.completedAt).sorted()
            let gaps = zip(dates, dates.dropFirst()).map { Calendar.current.dateComponents([.day], from: $0, to: $1).day ?? 0 }
            let parts = pathParts(seed)
            let oldestOverdue = actions.compactMap { !$0.completed && $0.dueAt.map({ $0 < now }) == true ? $0.dueAt : nil }.min()
            return WorkProject(id: seed.id, name: seed.projectName, path: parts.joined(separator: " / "), domain: parts.first ?? "未归类", actions: actions, completedInPeriod: done, openCount: open, overdueCount: overdue, latestCompletion: dates.last, oldestOverdue: oldestOverdue, averageInterval: gaps.isEmpty ? nil : Int((Double(gaps.reduce(0, +)) / Double(gaps.count)).rounded()), longestGap: gaps.max())
        }.sorted { lhs, rhs in
            if lhs.completedInPeriod != rhs.completedInPeriod { return lhs.completedInPeriod > rhs.completedInPeriod }
            if lhs.overdueCount != rhs.overdueCount { return lhs.overdueCount > rhs.overdueCount }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        let allDone = usable.filter { $0.completedAt.map { isWithin($0, interval) } == true }.count
        return Dashboard(completedActions: allDone, completedProjects: work.filter { $0.completedInPeriod > 0 }.count, overdue: work.reduce(0) { $0 + $1.overdueCount }, inbox: snapshot.inboxCount, workProjects: work)
    }

    static func frequency(_ project: WorkProject, period: Period, anchor: Date) -> [FrequencyPoint] {
        frequency(project.actions, period: period, anchor: anchor)
    }

    static func frequency(_ dashboard: Dashboard, period: Period, anchor: Date) -> [FrequencyPoint] {
        frequency(dashboard.workProjects.flatMap(\.actions), period: period, anchor: anchor)
    }

    private static func frequency(_ actions: [TaskItem], period: Period, anchor: Date) -> [FrequencyPoint] {
        let calendar = Calendar.current; let interval = bounds(period, anchor)
        let start: Date; let component: Calendar.Component
        switch period { case .week: start = interval.start; component = .day; case .month: start = interval.start; component = .weekOfYear; case .year: start = interval.start; component = .month }
        let count = period == .week ? 7 : (period == .month ? max(1, calendar.dateComponents([.weekOfYear], from: start, to: interval.end).weekOfYear ?? 4) : 12)
        return (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: component, value: offset, to: start) else { return nil }
            let next = calendar.date(byAdding: component, value: 1, to: date) ?? interval.end
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = period == .year ? "M月" : (period == .month ? "M/d" : "E")
            return FrequencyPoint(date: date, label: formatter.string(from: date), count: actions.filter { $0.completedAt.map { $0 >= date && $0 < next } == true }.count)
        }
    }

    static func completionCount(_ project: WorkProject, period: Period, anchor: Date) -> Int {
        let interval = bounds(period, anchor)
        return project.actions.filter { $0.completedAt.map { isWithin($0, interval) } == true }.count
    }

    static func projectCounts(_ dashboard: Dashboard) -> [CountPoint] {
        Array(dashboard.workProjects.filter { $0.completedInPeriod > 0 }.sorted { $0.completedInPeriod > $1.completedInPeriod }.prefix(6)).map { CountPoint(label: $0.name, count: $0.completedInPeriod) }
    }

    static func domainCounts(_ dashboard: Dashboard) -> [CountPoint] {
        let grouped = Dictionary(grouping: dashboard.completedWorkProjects, by: \.domain)
        return grouped.map { CountPoint(label: $0.key, count: $0.value.reduce(0) { $0 + $1.completedInPeriod }) }.sorted { $0.count > $1.count }
    }

    static func statusCounts(_ dashboard: Dashboard, period: Period, anchor: Date) -> [CountPoint] {
        let actions = dashboard.workProjects.flatMap(\.actions)
        let interval = bounds(period, anchor)
        let overdue = actions.filter { !$0.completed && $0.dueAt.map { $0 < .now } == true }.count
        let open = actions.filter { !$0.completed && !($0.dueAt.map { $0 < .now } == true) }.count
        let completed = actions.filter { $0.completedAt.map { isWithin($0, interval) } == true }.count
        return [CountPoint(label: "已完成", count: completed), CountPoint(label: "进行中", count: open), CountPoint(label: "逾期", count: overdue)].filter { $0.count > 0 }
    }

    static func weekdayCounts(_ dashboard: Dashboard, period: Period, anchor: Date) -> [CountPoint] {
        let interval = bounds(period, anchor)
        let calendar = Calendar.current
        let names = calendar.weekdaySymbols
        var counts = Array(repeating: 0, count: 7)
        for task in dashboard.workProjects.flatMap(\.actions) {
            guard let date = task.completedAt, isWithin(date, interval) else { continue }
            counts[calendar.component(.weekday, from: date) - 1] += 1
        }
        return counts.enumerated().map { CountPoint(label: String(names[$0.offset].prefix(1)), count: $0.element) }
    }
}

enum SnapshotStore {
    static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("OmniFocusInsights/snapshot.json") }
    static func load() -> Snapshot? { guard let data = try? Data(contentsOf: file) else { return nil }; return try? JSONDecoder.omni.decode(Snapshot.self, from: data) }
    static func save(_ snapshot: Snapshot) { try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); if let data = try? JSONEncoder.omni.encode(snapshot) { try? data.write(to: file, options: .atomic) } }
}
extension JSONEncoder { static var omni: JSONEncoder { let x = JSONEncoder(); x.dateEncodingStrategy = .iso8601; return x } }
extension JSONDecoder { static var omni: JSONDecoder { let x = JSONDecoder(); x.dateDecodingStrategy = .iso8601; return x } }

enum OmniFocusReader {
    static func loadAsync(fullHistory: Bool) async throws -> Snapshot {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do { continuation.resume(returning: try load(fullHistory: fullHistory)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    static func load(fullHistory: Bool) throws -> Snapshot {
        let script = #"""
        set readAllTasks to \#(fullHistory ? "true" : "false")
        set cutoffDate to (current date) - (366 * days)
        on cleanText(v)
          if v is missing value then return ""
          set s to v as text
          set AppleScript's text item delimiters to {tab, return, linefeed, "|"}
          set xs to text items of s
          set AppleScript's text item delimiters to " "
          set s to xs as text
          set AppleScript's text item delimiters to ""
          return s
        end cleanText
        on pad(n)
          if n < 10 then return "0" & n
          return n as text
        end pad
        on stamp(v)
          if v is missing value then return ""
          return (year of v as text) & "-" & pad(month of v as integer) & "-" & pad(day of v) & "T" & pad(hours of v) & ":" & pad(minutes of v) & ":" & pad(seconds of v)
        end stamp
        tell application "OmniFocus"
          set d to default document
          set out to {}
          repeat with f in flattened folders of d
            set parentID to ""
            try
              set parentID to id of container of f
            end try
            set end of out to "F" & tab & id of f & tab & my cleanText(name of f) & tab & parentID
          end repeat
          repeat with p in flattened projects of d
            set fid to ""
            try
              set fid to id of folder of p
            end try
            set end of out to "P" & tab & id of p & tab & my cleanText(name of p) & tab & fid & tab & completed of p & tab & dropped of p & tab & (status of p is on hold status) & tab & my stamp(completion date of p) & tab & my stamp(due date of p)
          end repeat
          repeat with t in flattened tasks of d
            set includeTask to readAllTasks
            if includeTask is false then
              try
                if completed of t is false then set includeTask to true
                if completion date of t is not missing value and completion date of t ≥ cutoffDate then set includeTask to true
              end try
            end if
            if includeTask then
              set pid to ""
              set parentID to ""
              try
                set pid to id of containing project of t
              end try
              try
                set parentID to id of parent task of t
              end try
              set rep to "0"
              try
                if repetition rule of t is not missing value then set rep to "1"
              end try
              set hasKids to "0"
              try
                if (count of tasks of t) > 0 then set hasKids to "1"
              end try
              set end of out to "T" & tab & id of t & tab & my cleanText(name of t) & tab & pid & tab & parentID & tab & completed of t & tab & dropped of t & tab & rep & tab & hasKids & tab & my stamp(completion date of t) & tab & my stamp(due date of t) & tab & my stamp(creation date of t)
            end if
          end repeat
          -- 只统计真正需要处理的 Inbox：未完成且未丢弃；完成／丢弃记录不应占用待整理数量。
          set inboxTotal to count of (inbox tasks of d whose completed is false and dropped is false)
          set AppleScript's text item delimiters to return
          return (out as text) & return & "I" & tab & inboxTotal
        end tell
        """#
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); process.arguments = ["-l", "AppleScript", "-e", script]
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe; try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else { throw NSError(domain: "OmniFocus", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "读取失败" : text]) }
        return parse(text)
    }
    static func parse(_ text: String) -> Snapshot {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = .current; formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var tasks: [TaskItem] = []; var projects: [ProjectItem] = []; var folders: [FolderItem] = []; var inbox = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let x = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init); guard let kind = x.first else { continue }
            func date(_ i: Int) -> Date? { i < x.count ? formatter.date(from: x[i]) : nil }; func flag(_ i: Int) -> Bool { i < x.count && (x[i] == "true" || x[i] == "1") }
            if kind == "F", x.count > 3 { folders.append(.init(id: x[1], name: x[2], parentID: x[3])) }
            if kind == "P", x.count > 8 { projects.append(.init(id: x[1], name: x[2], folderID: x[3], completed: flag(4), dropped: flag(5), onHold: flag(6), completedAt: date(7), dueAt: date(8))) }
            if kind == "T", x.count > 11 { tasks.append(.init(id: x[1], projectID: x[3], projectName: x[2], parentID: x[4], completed: flag(5), dropped: flag(6), repeating: flag(7), hasChildren: flag(8), completedAt: date(9), dueAt: date(10), createdAt: date(11))) }
            if kind == "I", x.count > 1 { inbox = Int(x[1]) ?? 0 }
        }
        let roots = Set(projects.map(\.id)); return Snapshot(tasks: tasks.filter { !roots.contains($0.id) }, projects: projects, folders: folders, inboxCount: inbox)
    }
}

@MainActor final class Model: ObservableObject {
    @Published var period: Period = .month; @Published var anchor = Date(); @Published var dashboard: Dashboard?; @Published var selected: WorkProject?; @Published var error: String?; @Published var recovery: String?; @Published var loading = false; @Published var refreshing = false; @Published var syncLabel = ""
    private var snapshot: Snapshot?
    private var refreshQueued = false
    private var queuedFullHistory = false
    private var lastRefreshWasFullHistory = false

    init() { snapshot = SnapshotStore.load(); syncLabel = snapshot == nil ? "" : "已加载本地缓存"; rebuild() }
    func start() { refresh(fullHistory: snapshot == nil, silent: snapshot != nil) }
    func refresh(fullHistory: Bool = false, silent: Bool = false) {
        if refreshing {
            refreshQueued = true
            queuedFullHistory = queuedFullHistory || fullHistory
            return
        }
        if !silent && snapshot == nil { loading = true }
        refreshing = true; error = nil; recovery = nil; lastRefreshWasFullHistory = fullHistory
        syncLabel = fullHistory ? "正在完整重新索引 OmniFocus…" : "正在快速同步 OmniFocus…"
        let cached = snapshot
        Task { [weak self, cached] in
            do {
                let update = try await OmniFocusReader.loadAsync(fullHistory: fullHistory)
                let value = fullHistory ? update : Snapshot.merging(cached: cached, update: update)
                SnapshotStore.save(value)
                self?.finishRefresh(value, fullHistory: fullHistory)
            } catch {
                self?.finishRefresh(error: error, fullHistory: fullHistory)
            }
        }
    }
    private func finishRefresh(_ value: Snapshot, fullHistory: Bool) {
        snapshot = value; rebuild(); loading = false; refreshing = false
        syncLabel = fullHistory ? "已完成完整重新索引" : "已完成快速同步"
        runQueuedRefreshIfNeeded()
    }
    private func finishRefresh(error: Error, fullHistory: Bool) {
        let text = error.localizedDescription.lowercased()
        if text.contains("-1743") || text.contains("not authorized") || text.contains("not permitted") {
            self.error = "没有获得读取 OmniFocus 的自动化权限"
            recovery = "请在“系统设置 → 隐私与安全性 → 自动化”中允许 OmniFocus Insights 控制 OmniFocus，然后重试。"
        } else if text.contains("not running") || text.contains("can't get application") || text.contains("application isn’t running") {
            self.error = "无法连接 OmniFocus"
            recovery = "请先打开 OmniFocus，再重新读取。"
        } else {
            self.error = "读取 OmniFocus 失败"
            recovery = "现有缓存仍可继续查看；请确认 OmniFocus 可用后重试。"
        }
        loading = false; refreshing = false; syncLabel = "同步未完成，正在显示缓存"
        runQueuedRefreshIfNeeded()
    }
    private func runQueuedRefreshIfNeeded() {
        guard refreshQueued else { return }
        let fullHistory = queuedFullHistory
        refreshQueued = false; queuedFullHistory = false
        refresh(fullHistory: fullHistory, silent: true)
    }
    func retry() { refresh(fullHistory: lastRefreshWasFullHistory) }
    func rebuild() {
        let selectedID = selected?.id
        if let snapshot { dashboard = Metrics.make(snapshot, period: period, now: anchor) }
        if let selectedID { selected = dashboard?.workProjects.first(where: { $0.id == selectedID }) }
    }
    func shift(_ value: Int) { let unit: Calendar.Component = period == .week ? .weekOfYear : (period == .month ? .month : .year); anchor = Calendar.current.date(byAdding: unit, value: value, to: anchor) ?? anchor; rebuild() }
    func today() { anchor = Date(); rebuild() }
    var month: Int { Calendar.current.component(.month, from: anchor) }
    var year: Int { Calendar.current.component(.year, from: anchor) }
    var availableYears: [Int] { Array((max(2020, Calendar.current.component(.year, from: Date()) - 10)...Calendar.current.component(.year, from: Date())).reversed()) }
    func selectMonth(_ month: Int) {
        var components = Calendar.current.dateComponents([.year], from: anchor)
        components.month = month; components.day = 1
        anchor = Calendar.current.date(from: components) ?? anchor
        rebuild()
    }
    func selectYear(_ year: Int) {
        var components = Calendar.current.dateComponents([.month], from: anchor)
        components.year = year; components.day = 1
        anchor = Calendar.current.date(from: components) ?? anchor
        rebuild()
    }
    var label: String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN")
        guard period == .week else {
            formatter.dateFormat = period == .year ? "yyyy年" : "yyyy年M月"
            return formatter.string(from: anchor)
        }
        let interval = Metrics.bounds(.week, anchor)
        let end = Calendar.current.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        formatter.dateFormat = "yyyy年M月d日"
        let startLabel = formatter.string(from: interval.start)
        formatter.dateFormat = "M月d日"
        return startLabel + "–" + formatter.string(from: end)
    }
}

@main struct InsightsApp: App { @StateObject private var model = Model(); var body: some Scene { WindowGroup { ContentView().environmentObject(model).task { model.start() }.onOpenURL { _ in model.refresh() } }.defaultSize(width: 1333, height: 703).windowStyle(.hiddenTitleBar).commands { CommandGroup(after: .toolbar) { Button("快速同步 OmniFocus") { model.refresh() }.keyboardShortcut("r"); Button("完整重新索引 OmniFocus") { model.refresh(fullHistory: true) }.keyboardShortcut("r", modifiers: [.command, .option]) } } } }

struct ContentView: View {
    @EnvironmentObject var model: Model
    @AppStorage("detailPaneWidthRatio") private var storedDetailPaneWidthRatio = 0.5156
    @State private var detailPaneWidth: CGFloat = 520
    @State private var dragStartWidth: CGFloat?
    var body: some View {
        GeometryReader { proxy in
            let minRight: CGFloat = 300
            let maxRight = max(minRight, proxy.size.width - 390)
            let leftWidth = max(0, proxy.size.width - detailPaneWidth - 10)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) { header(compact: leftWidth < 700); Divider(); mainContent }
                    .frame(width: leftWidth).frame(maxHeight: .infinity)
                Divider()
                    .frame(width: 10)
                    .overlay(Color.secondary.opacity(0.18).frame(width: 1))
                    .contentShape(Rectangle())
                    .onHover { isHovering in
                        if isHovering { NSCursor.resizeLeftRight.push() }
                        else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragStartWidth == nil { dragStartWidth = detailPaneWidth }
                            let start = dragStartWidth ?? detailPaneWidth
                            detailPaneWidth = min(maxRight, max(minRight, start - value.translation.width))
                        }
                        .onEnded { _ in
                            storedDetailPaneWidthRatio = Double(detailPaneWidth / max(1, proxy.size.width))
                            dragStartWidth = nil
                        })
                DetailPanel(project: model.selected, dashboard: model.dashboard, period: model.period, anchor: model.anchor) { model.selected = nil }
                    .frame(width: detailPaneWidth).frame(maxHeight: .infinity)
                    .background(Color(red: 0.92, green: 0.91, blue: 0.88))
            }
            .onAppear { detailPaneWidth = min(maxRight, max(minRight, proxy.size.width * CGFloat(storedDetailPaneWidthRatio))) }
            .onChange(of: proxy.size.width) { _, newWidth in
                detailPaneWidth = min(maxRight, max(minRight, newWidth * CGFloat(storedDetailPaneWidthRatio)))
            }
        }
        .frame(minWidth: 820, minHeight: 620)
        .background(Color(red: 0.95, green: 0.94, blue: 0.91))
    }
    @ViewBuilder func header(compact: Bool) -> some View {
        if compact {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) { titleBlock; Spacer(); periodPicker.frame(width: 150) }
                HStack(spacing: 8) { previousPeriodButton; periodSelector; nextPeriodButton; todayButton; Spacer(); syncButton }
            }.padding(.horizontal, 20).padding(.vertical, 16)
        } else {
        HStack(alignment: .center) {
            titleBlock
            Spacer()
            periodPicker.frame(width: 205)
            previousPeriodButton
            periodSelector
            nextPeriodButton
            todayButton
            syncButton
        }.padding(.horizontal, 26).padding(.vertical, 20)
        }
    }
    var titleBlock: some View { VStack(alignment: .leading, spacing: 3) { Text("项目复盘").font(.system(size: 28, weight: .bold)); Text(model.label).font(.caption).foregroundStyle(.secondary) } }
    var periodPicker: some View { Picker("复盘周期", selection: $model.period) { ForEach(Period.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().pickerStyle(.segmented).onChange(of: model.period) { _, _ in model.rebuild() } }
    var previousPeriodButton: some View { Button { model.shift(-1) } label: { Image(systemName: "chevron.left") }.help("上一个复盘周期") }
    var nextPeriodButton: some View { Button { model.shift(1) } label: { Image(systemName: "chevron.right") }.help("下一个复盘周期") }
    var todayButton: some View { Button { model.today() } label: { Image(systemName: "calendar") }.help("回到今天") }
    var syncButton: some View { Button { model.refresh() } label: { Image(systemName: model.refreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise") }.help("快速同步 OmniFocus；右键可完整重新索引").contextMenu { Button("完整重新索引") { model.refresh(fullHistory: true) } } }
    @ViewBuilder var periodSelector: some View {
        switch model.period {
        case .week:
            DatePicker("日期", selection: $model.anchor, displayedComponents: .date)
                .labelsHidden().frame(width: 105)
                .onChange(of: model.anchor) { _, _ in model.rebuild() }
        case .month:
            Picker("月份", selection: Binding(get: { model.month }, set: { model.selectMonth($0) })) {
                ForEach(1...12, id: \.self) { Text("\($0)月").tag($0) }
            }.labelsHidden().pickerStyle(.menu).frame(width: 72)
        case .year:
            Picker("年份", selection: Binding(get: { model.year }, set: { model.selectYear($0) })) {
                ForEach(model.availableYears, id: \.self) { Text("\($0)年").tag($0) }
            }.labelsHidden().pickerStyle(.menu).frame(width: 86)
        }
    }
    @ViewBuilder var mainContent: some View {
        if let dashboard = model.dashboard { ScrollView { VStack(alignment: .leading, spacing: 26) { conclusion(dashboard); riskList(dashboard); completedList(dashboard); HStack { Label("Inbox 待整理 \(dashboard.inbox)", systemImage: "tray").font(.caption).foregroundStyle(.secondary); Spacer(); Text(model.syncLabel.isEmpty ? "本地缓存已加载" : model.syncLabel).font(.caption2).foregroundStyle(.secondary) } }.padding(26) } }
        else { Spacer(); ProgressView(model.loading ? "首次正在读取 OmniFocus…" : "准备统计数据"); Spacer() }
        if let error = model.error { HStack(spacing: 10) { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange); if let recovery = model.recovery { Text(recovery).font(.caption).foregroundStyle(.secondary) }; Spacer(); Button("重试") { model.retry() } }.padding(.horizontal, 26).padding(.bottom, 16) }
    }
    func conclusion(_ d: Dashboard) -> some View { HStack(alignment: .firstTextBaseline, spacing: 30) { VStack(alignment: .leading, spacing: 8) { Text("这个周期，你完成了 \(d.completedProjects) 个工作项目").font(.system(size: 25, weight: .semibold)); Text("共完成 \(d.completedActions) 个动作；每一项都可在右侧查看真实的项目频率。") .foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading); Stat(title: "完成项目", value: d.completedProjects, tint: .green); Stat(title: "逾期动作", value: d.overdue, tint: d.overdue == 0 ? .secondary : .orange) }.padding(.bottom, 4) }
    func completedList(_ d: Dashboard) -> some View { VStack(alignment: .leading, spacing: 10) { Text("本期完成的工作项目").font(.headline); Text("按本期完成动作数排序；上层分类保留在路径中。") .font(.caption).foregroundStyle(.secondary); VStack(spacing: 0) { ForEach(d.completedWorkProjects) { workRow($0) } }.background(.white.opacity(0.46)) } }
    func riskList(_ d: Dashboard) -> some View { VStack(alignment: .leading, spacing: 10) { Text("需要处理").font(.headline); if d.overdueProjects.isEmpty { Text("这个周期没有未完成的逾期动作。") .font(.callout).foregroundStyle(.secondary).padding(.vertical, 10) } else { VStack(spacing: 0) { ForEach(d.overdueProjects) { workRow($0) } }.background(.white.opacity(0.46)) } } }
    func workRow(_ work: WorkProject) -> some View { Button { model.selected = work } label: { HStack(spacing: 14) { Circle().fill(work.overdueCount > 0 ? .orange : .green).frame(width: 7, height: 7); VStack(alignment: .leading, spacing: 4) { Text(work.name).fontWeight(.medium); Text(work.path).font(.caption).foregroundStyle(.secondary).lineLimit(1) }; Spacer(); VStack(alignment: .trailing, spacing: 4) { Text("完成 \(work.completedInPeriod)").font(.subheadline.weight(.semibold)); Text(statusText(for: work)).font(.caption).foregroundStyle(work.overdueCount > 0 ? .orange : .secondary) }; Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }.padding(.horizontal, 14).padding(.vertical, 12); Divider().padding(.leading, 14) }.buttonStyle(.plain) }
    func statusText(for work: WorkProject) -> String { guard let due = work.oldestOverdue else { return "未完成 \(work.openCount)" }; let days = max(1, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: due), to: Calendar.current.startOfDay(for: Date())).day ?? 1); return "逾期 \(days) 天 · \(work.overdueCount) 项" }
}

struct Stat: View { let title: String; let value: Int; let tint: Color; var body: some View { VStack(alignment: .trailing, spacing: 2) { Text("\(value)").font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(tint); Text(title).font(.caption).foregroundStyle(.secondary) } } }

struct DetailPanel: View {
    let project: WorkProject?; let dashboard: Dashboard?; let period: Period; let anchor: Date
    let clearSelection: () -> Void
    @State private var observationPeriod: Period = .month
    @State private var observationAnchor = Date()
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                Group { if let project { detail(project, compact: proxy.size.width < 500) } else { overview(compact: proxy.size.width < 500) } }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(Color(red: 0.12, green: 0.13, blue: 0.12)).padding(26)
            .onAppear { resetObservation() }
            .onChange(of: project?.id) { _, _ in resetObservation() }
    }
    @ViewBuilder func overview(compact: Bool) -> some View {
        if let dashboard {
            let trend = Metrics.frequency(dashboard, period: period, anchor: anchor)
            let projects = Metrics.projectCounts(dashboard)
            let domains = Metrics.domainCounts(dashboard)
            let statuses = Metrics.statusCounts(dashboard, period: period, anchor: anchor)
            let weekdays = Metrics.weekdayCounts(dashboard, period: period, anchor: anchor)
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("整体概览").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text("本期工作统计").font(.system(size: 25, weight: .bold))
                    Text(overviewLabel).font(.caption).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    overviewMetric("完成动作", "\(dashboard.completedActions)", .green)
                    overviewMetric("完成项目", "\(dashboard.completedProjects)", .purple)
                    overviewMetric("逾期动作", "\(dashboard.overdue)", dashboard.overdue == 0 ? .secondary : .orange)
                    overviewMetric("Inbox 待整理", "\(dashboard.inbox)", .secondary)
                }
                overviewCard("完成趋势 · 按\(overviewGranularity)") {
                    Chart(trend) { point in
                        LineMark(x: .value("时间段", point.date), y: .value("完成次数", point.count)).foregroundStyle(.purple).lineStyle(StrokeStyle(lineWidth: 2.5))
                        PointMark(x: .value("时间段", point.date), y: .value("完成次数", point.count)).foregroundStyle(.purple).symbolSize(18)
                    }
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: compact ? 4 : 6)) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel().font(.caption2) } }
                    .chartYAxis { AxisMarks(position: .leading) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel().font(.caption2) } }
                    .frame(height: compact ? 150 : 180)
                }
                overviewCard("本期完成最多的项目") {
                    if projects.isEmpty { emptyChart("本期暂无完成记录") } else {
                        Chart(projects) { point in
                            BarMark(x: .value("完成次数", point.count), y: .value("项目", point.label)).foregroundStyle(.purple).cornerRadius(3)
                        }.chartXAxis { AxisMarks { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel().font(.caption2) } }.chartYAxis { AxisMarks { AxisValueLabel().font(.caption2) } }.frame(height: CGFloat(max(130, projects.count * 24)))
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    overviewCard("分类分布") { donutChart(domains, total: dashboard.completedActions, color: .purple) }
                    overviewCard("当前状态") { donutChart(statuses, total: statuses.reduce(0) { $0 + $1.count }, color: .green) }
                }
                overviewCard("星期分布") {
                    Chart(weekdays) { point in BarMark(x: .value("星期", point.label), y: .value("完成次数", point.count)).foregroundStyle(.green).cornerRadius(3) }
                        .chartXAxis { AxisMarks { AxisValueLabel().font(.caption2) } }.chartYAxis { AxisMarks(position: .leading) { AxisValueLabel().font(.caption2) } }.frame(height: 130)
                }
                Text("选择左侧任一最底层工作项目，可查看它的单独完成频率与间隔。").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) { Text("整体趋势").font(.title2.bold()); ProgressView("正在准备统计数据") }
        }
    }
    func overviewMetric(_ title: String, _ value: String, _ tint: Color) -> some View { VStack(alignment: .leading, spacing: 3) { Text(value).font(.title2.bold()).foregroundStyle(tint); Text(title).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.white.opacity(0.42), in: RoundedRectangle(cornerRadius: 8)) }
    @ViewBuilder func overviewCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View { VStack(alignment: .leading, spacing: 8) { Text(title).font(.caption.weight(.medium)); content() }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(.white.opacity(0.34), in: RoundedRectangle(cornerRadius: 10)) }
    @ViewBuilder func donutChart(_ values: [CountPoint], total: Int, color: Color) -> some View {
        if values.isEmpty {
            emptyChart("暂无数据")
        } else {
            HStack(alignment: .center, spacing: 10) {
                Chart(values) { value in
                    SectorMark(angle: .value("数量", value.count), innerRadius: .ratio(0.58), angularInset: 2)
                        .foregroundStyle(by: .value("类别", value.label))
                }
                .chartLegend(.hidden)
                .chartPlotStyle { $0.overlay { Text("\(total)").font(.headline.weight(.semibold)) } }
                .frame(width: 150, height: 150)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(values) { value in
                        HStack(spacing: 6) {
                            Circle().fill(donutColor(for: value.label)).frame(width: 8, height: 8)
                            Text(value.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 2)
                            Text("\(value.count)").font(.caption.weight(.semibold)).monospacedDigit()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, minHeight: 150)
        }
    }
    func donutColor(for label: String) -> Color {
        switch label { case "已完成": return .blue; case "进行中": return .green; case "逾期": return .orange; default: return .purple }
    }
    func emptyChart(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 100, alignment: .center) }
    func detail(_ p: WorkProject, compact: Bool) -> some View {
        let points = Metrics.frequency(p, period: observationPeriod, anchor: observationAnchor)
        let currentCount = points.reduce(0) { $0 + $1.count }
        let unit: Calendar.Component = observationPeriod == .week ? .weekOfYear : (observationPeriod == .month ? .month : .year)
        let previousAnchor = Calendar.current.date(byAdding: unit, value: -1, to: observationAnchor) ?? observationAnchor
        let previousCount = Metrics.completionCount(p, period: observationPeriod, anchor: previousAnchor)
        let delta = currentCount - previousCount
        return VStack(alignment: .leading, spacing: 20) {
            Text("项目频率").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if compact {
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.name).font(.system(size: 25, weight: .bold)).lineLimit(2)
                    Button("返回整体概览", action: clearSelection).buttonStyle(.borderless).foregroundStyle(.secondary)
                    Button("在 OmniFocus 中打开") {
                        if let url = URL(string: "omnifocus:///task/\(p.id)") { NSWorkspace.shared.open(url) }
                    }.buttonStyle(.bordered)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(p.name).font(.system(size: 25, weight: .bold)).lineLimit(2)
                    Spacer()
                    Button("返回整体概览", action: clearSelection).buttonStyle(.borderless).foregroundStyle(.secondary)
                    Button("在 OmniFocus 中打开") {
                        if let url = URL(string: "omnifocus:///task/\(p.id)") { NSWorkspace.shared.open(url) }
                    }.buttonStyle(.bordered)
                }
            }
            Text(p.path).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            if compact {
                VStack(alignment: .leading, spacing: 8) {
                    observationPeriodPicker.frame(width: 150)
                    HStack(spacing: 8) { previousObservationButton; Text(observationLabel).font(.subheadline.weight(.medium)).monospacedDigit(); nextObservationButton; resetObservationButton }
                }
            } else {
                HStack(spacing: 8) {
                    observationPeriodPicker.frame(width: 172)
                    Spacer()
                    previousObservationButton
                    Text(observationLabel).font(.subheadline.weight(.medium)).monospacedDigit().frame(minWidth: 76)
                    nextObservationButton
                    resetObservationButton
                }
            }
            Text("按\(observationGranularity)完成次数：\(currentCount) 次 · 较上周期 \(delta == 0 ? "持平" : (delta > 0 ? "+\(delta) 次" : "\(delta) 次"))")
                .font(.caption.weight(.medium))
                .foregroundStyle(delta < 0 ? .orange : .secondary)
            Chart(points) { point in
                BarMark(x: .value("时间段", point.label), y: .value("完成次数", point.count))
                    .foregroundStyle(Color(red: 0.38, green: 0.28, blue: 0.76))
                    .cornerRadius(4)
                    .annotation(position: .top) { if point.count > 0 { Text("\(point.count)").font(.caption2).foregroundStyle(.secondary) } }
            }
            .chartXAxis { AxisMarks { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel().font(.caption2) } }
            .chartYAxis { AxisMarks(position: .leading) { AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)); AxisValueLabel().font(.caption2) } }
            .chartXAxisLabel(observationXAxisTitle, position: .bottom, alignment: .center)
            .chartYAxisLabel("完成次数", position: .leading, alignment: .center)
            .chartPlotStyle { $0.padding(.top, 6).padding(.trailing, 4) }
            .frame(height: 360)
            Divider()
            metric("\(observationLabel)完成", "\(currentCount) 次"); metric("平均间隔", p.averageInterval.map { "\($0) 天" } ?? "样本不足"); metric("最长中断", p.longestGap.map { "\($0) 天" } ?? "暂无"); metric("最近完成", p.latestCompletion.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "暂无")
            if p.overdueCount > 0 { Label("当前有 \(p.overdueCount) 个逾期动作", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
            Spacer()
        }
    }
    func metric(_ title: String, _ value: String) -> some View { HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(value).fontWeight(.semibold) } }
    var observationPeriodPicker: some View { Picker("项目观察周期", selection: $observationPeriod) { ForEach(Period.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().pickerStyle(.segmented) }
    var previousObservationButton: some View { Button { shiftObservation(-1) } label: { Image(systemName: "chevron.left") }.help("上一个项目观察周期") }
    var nextObservationButton: some View { Button { shiftObservation(1) } label: { Image(systemName: "chevron.right") }.help("下一个项目观察周期") }
    var resetObservationButton: some View { Button { resetObservation() } label: { Image(systemName: "calendar") }.help("回到左侧复盘周期") }
    func resetObservation() { observationPeriod = period; observationAnchor = anchor }
    func shiftObservation(_ value: Int) {
        let unit: Calendar.Component = observationPeriod == .week ? .weekOfYear : (observationPeriod == .month ? .month : .year)
        observationAnchor = Calendar.current.date(byAdding: unit, value: value, to: observationAnchor) ?? observationAnchor
    }
    var observationLabel: String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = observationPeriod == .year ? "yyyy年" : (observationPeriod == .month ? "yyyy年M月" : "M月d日")
        return formatter.string(from: observationAnchor)
    }
    var observationGranularity: String { observationPeriod == .week ? "每天" : (observationPeriod == .month ? "每周" : "每月") }
    var observationXAxisTitle: String { observationPeriod == .week ? "日期" : (observationPeriod == .month ? "周起始日" : "月份") }
    var overviewLabel: String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = period == .year ? "yyyy年" : (period == .month ? "yyyy年M月" : "yyyy年M月d日")
        return formatter.string(from: anchor)
    }
    var overviewGranularity: String { period == .week ? "每天" : (period == .month ? "每周" : "每月") }
    var overviewXAxisTitle: String { period == .week ? "日期" : (period == .month ? "周起始日" : "月份") }
}

import Charts
import SwiftUI

/// Everything about the work in one scrolling panel: shared-file warnings, running instances (who works, who
/// waits for you, tokens, context, CPU, RAM), the weekly forecast, today's timeline, lines changed, charts of tokens
/// per day and per hour, when you work, turn length, tool calls, API errors, permission prompts and sessions.
/// Figures the usage bar already shows (plan usage, token totals, top models and projects, CPU / RAM, account) are
/// not repeated here.
struct ActivityPanel: View {
    let projectPath: String
    @Environment(AppModel.self) private var model
    @AppStorage("activityScopeAll") private var allProjects = false
    @State private var work = WorkToday()

    var body: some View {
        let st = model.usage.stats(project: allProjects ? nil : projectPath)
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    scopeBar
                    conflictsSection
                    InstancesTable(instances: model.instances.filter { inScope($0.cwd) })
                    if let w = model.plan.week, !w.hasReset {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Weekly forecast").font(.headline)
                            WeekForecastLine(week: w)
                        }
                    }
                    timelineSection(now: ctx.date)
                    workSection
                    DailyTokensChart(stats: st)
                    HourlyTokensChart(stats: st)
                    HeatmapView(cells: st.heat)
                    turnSection(st)
                    BarList(title: "Tool calls, last 7 days", items: Array(st.tools7d.prefix(10)), format: { "\(Int($0))" },
                            footer: "\(st.editedFiles7d) files edited in the last 7 days")
                    ErrorsList(stats: st)
                    permissionsSection
                    sessionsSection(st)
                    Text("Tokens, turns, tools, errors and sessions come from your Claude Code transcripts in ~/.claude/projects (cache reads included); the timeline, waiting times, permission prompts and summaries from Maestro's own instances.")
                        .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: projectPath) {
            while !Task.isCancelled {
                work = await WorkToday.load(project: projectPath)
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private var scopeBar: some View {
        HStack {
            Picker("", selection: $allProjects) {
                Text("This project").tag(false)
                Text("All projects").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("This project: instances, sessions and tokens in this folder and its subfolders. All projects: everything on this Mac")
            Spacer()
            if model.usage.isIndexing {
                ProgressView().controlSize(.small)
                Text("Reading transcripts…").font(.caption).foregroundStyle(.secondary)
            } else if let t = model.usage.snapshot.lastScan {
                Text("\(model.usage.snapshot.files) transcripts · \(Fmt.since(t))").font(.caption).foregroundStyle(.tertiary)
                    .help("Claude Code transcripts read; they are re-read every 5 seconds")
            }
        }
    }

    private func inScope(_ project: String) -> Bool {
        allProjects || project == projectPath || project.hasPrefix(projectPath + "/")
    }

    // MARK: Shared files

    @ViewBuilder private var conflictsSection: some View {
        let list = model.conflicts.filter { inScope($0.file) }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("Same file changed by several instances", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(.orange)
                ForEach(list) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(relative(c.file)).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                        Text(c.instances.map { "\($0.name) \(Fmt.since($0.time))" }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .contextMenu {
                        ForEach(c.instances, id: \.id) { i in
                            Button("Go to \(i.name)") { if let inst = model.instances.first(where: { $0.id == i.id }) { model.focus(inst) } }
                        }
                    }
                }
                Text("Edits in the last 10 minutes. They share the folder, so one may overwrite the other's work: check the file, or tell one of them.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func relative(_ path: String) -> String {
        path.hasPrefix(projectPath + "/") ? String(path.dropFirst(projectPath.count + 1)) : path
    }

    // MARK: Waiting

    private func todaySpans(now: Date) -> [StatusSpan] {
        let start = Calendar.current.startOfDay(for: now)
        var spans = model.activity.spans.filter { $0.end > start && inScope($0.project) }
        // Current, still open, state of each running instance.
        for i in model.instances where inScope(i.cwd) {
            let state: StatusSpan.State? = i.status == .working ? .working : (i.status == .waiting || i.status == .idle) ? .waiting : nil
            if let state { spans.append(StatusSpan(instance: i.id, name: i.name, project: i.cwd, state: state, start: i.statusSince, end: now)) }
        }
        return spans.map { var s = $0; s.start = max(s.start, start); return s }
    }

    // MARK: Timeline

    private func timelineSection(now: Date) -> some View {
        let spans = todaySpans(now: now).filter { $0.seconds >= 5 }
        let names = Array(Set(spans.map(\.name))).sorted()
        let first = spans.map(\.start).min() ?? now.addingTimeInterval(-3600)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Timeline of today").font(.headline)
            if spans.isEmpty {
                Text("Fills in as Maestro's instances work and wait for you.").font(.caption).foregroundStyle(.secondary)
            } else {
                Chart(spans) { s in
                    BarMark(xStart: .value("Start", s.start), xEnd: .value("End", s.end),
                            y: .value("Instance", s.name), height: .fixed(12))
                        .foregroundStyle(by: .value("State", s.state == .working ? "Working" : "Waiting for you"))
                        .cornerRadius(2)
                }
                .chartForegroundStyleScale(["Working": Palette.working, "Waiting for you": Palette.waiting])
                .chartXScale(domain: min(first, now.addingTimeInterval(-1800))...now)
                .chartXAxis {
                    // Few, round ticks so the labels never overlap in a narrow panel.
                    let span = now.timeIntervalSince(min(first, now.addingTimeInterval(-1800)))
                    let hours = span <= 3 * 3600 ? 1 : span <= 8 * 3600 ? 2 : span <= 14 * 3600 ? 4 : 6
                    AxisMarks(values: .stride(by: .hour, count: hours)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour(), collisionResolution: .greedy)
                    }
                }
                .chartLegend(position: .top, alignment: .leading)
                .frame(height: CGFloat(names.count) * 26 + 50)
                Text("Gaps: the instance was starting, closed, or Maestro wasn't running.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: Lines

    private var workSection: some View {
        let start = Calendar.current.startOfDay(for: Date())
        let byClaude = model.live.lines(since: start, project: allProjects ? nil : projectPath)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Lines changed today" + (allProjects ? "" : " in this project")).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                StatTile(title: "Written by Claude", value: "+\(byClaude.added) −\(byClaude.removed)",
                         detail: "\(byClaude.sessions) sessions active today")
                if !allProjects {
                    StatTile(title: "Committed today", value: "+\(work.committedAdded) −\(work.committedRemoved)",
                             detail: "\(work.commits) commits")
                    StatTile(title: "Not committed", value: "+\(work.uncommittedAdded) −\(work.uncommittedRemoved)",
                             detail: work.uncommittedFiles == 0 ? "clean" :
                                "\(work.uncommittedFiles) files" + (work.uncommittedSince.map { " · for \(Fmt.duration(Date().timeIntervalSince($0)))" } ?? ""))
                }
            }
            if !allProjects, work.isStale {
                Label("\(work.uncommittedAdded + work.uncommittedRemoved) lines have been uncommitted for \(Fmt.duration(Date().timeIntervalSince(work.uncommittedSince ?? Date()))) — worth a commit.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
            Text("Claude's lines come from Claude Code: the whole session, so a session started yesterday includes yesterday's lines. Sessions in Maestro always count; your other sessions when tracking all sessions is on. Uncommitted lines exclude new files git doesn't track yet.")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Turns

    private func turnSection(_ st: UsageStats) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Turn length").font(.headline)
            Text("From your message to Claude's final answer, all Claude Code sessions.").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                StatTile(title: "Today, average", value: st.turnsToday.count > 0 ? Fmt.duration(st.turnsToday.average) : "—",
                         detail: st.turnsToday.count > 0 ? "\(st.turnsToday.count) turns · median \(Fmt.duration(st.turnsToday.median))" : "no turns yet today")
                StatTile(title: "Longest today", value: st.turnsToday.count > 0 ? Fmt.duration(st.turnsToday.longest) : "—",
                         detail: st.turns7d.count > 0 ? "7 days: avg \(Fmt.duration(st.turns7d.average))" : "no turns in 7 days")
            }
            if allProjects, st.turnsByProject.count > 1 {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    GridRow { Text("Project, 7 days"); Text("Turns"); Text("Average"); Text("Longest") }
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(st.turnsByProject.prefix(8)) { t in
                        GridRow {
                            Text(t.project).lineLimit(1)
                            Text("\(t.count)").gridColumnAlignment(.trailing)
                            Text(Fmt.duration(t.average)).gridColumnAlignment(.trailing)
                            Text(Fmt.duration(t.longest)).gridColumnAlignment(.trailing)
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
            }
            if st.turnsToday.longest > 1200 {
                Text("Turns over 20 minutes often mean a broad task: splitting it or giving more precise instructions usually helps.")
                    .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Permissions

    private var permissionsSection: some View {
        let since = Date().addingTimeInterval(-7 * 86400)
        let events = model.activity.permissions.filter { $0.time >= since && inScope($0.project) }
        let byRule = Dictionary(grouping: events, by: { "\($0.project)|\($0.rule)" })
            .map { (key: $0.key, events: $0.value) }
            .sorted { $0.events.count > $1.events.count }
        let byInstance = Dictionary(grouping: events, by: \.instanceName).mapValues(\.count).sorted { $0.value > $1.value }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Permission prompts").font(.headline)
                Spacer()
                Text("\(events.count) in 7 days").font(.caption).foregroundStyle(.secondary)
            }
            if events.isEmpty {
                Text("Each time a Maestro instance stops to ask for permission, it's counted here.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if byInstance.count > 1 {
                    Text(byInstance.map { "\($0.key): \($0.value)" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(byRule.prefix(12), id: \.key) { g in
                    PermissionRow(rule: g.events[0].rule, project: g.events[0].project, count: g.events.count,
                                  example: g.events.last?.detail ?? "", showProject: allProjects)
                }
            }
        }
    }

    // MARK: Sessions

    /// Recent sessions from the transcripts (every Claude Code session), with the summary Maestro wrote when one
    /// of its instances ended: files, commits and lines.
    private func sessionsSection(_ st: UsageStats) -> some View {
        let summaries = Dictionary(model.activity.summaries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: "Sessions", trailing: "\(st.sessions.filter { $0.last > Date().addingTimeInterval(-86400) }.count) active in 24 h")
            if st.sessions.isEmpty {
                Text("Claude Code sessions appear here, newest first.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(st.sessions.prefix(15)) { s in
                let sum = summaries[s.id]
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title ?? sum?.instanceName ?? "Session \(s.id.prefix(8))").lineLimit(1)
                        Text(([allProjects ? (s.project as NSString).lastPathComponent : nil, ModelNames.display(s.model),
                               "\(s.toolCalls) tool calls", sum.map { "\($0.files.count) files · \($0.commits) commits" },
                               sum.flatMap { $0.linesAdded + $0.linesRemoved > 0 ? "+\($0.linesAdded) −\($0.linesRemoved)" : nil },
                               Fmt.since(s.last)] as [String?]).compactMap { $0 }.joined(separator: " · "))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(Fmt.tokens(s.tokens)).font(.caption.monospacedDigit())
                }
                .help(sum.map { s in s.instanceName + (s.files.isEmpty ? "" : "\n" + s.files.map { relative($0) }.joined(separator: "\n")) }
                      ?? "Right-click to resume this conversation or copy its ID")
                .contextMenu {
                    Button("Resume in a New Instance") { resume(id: s.id, name: s.title ?? sum?.instanceName ?? "Resumed", project: s.project) }
                    Button("Copy Session ID") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(s.id, forType: .string)
                    }
                }
            }
        }
    }

    private func resume(id: String, name: String, project: String) {
        guard let w = model.openWindows.first(where: { model.config($0).projectPath == project && model.config($0).role == .terminals })
                ?? model.openWindows.first(where: { model.config($0).role == .terminals }) ?? model.openWindows.first else { return }
        model.newInstance(in: w, resume: SavedInstance(id: UUID(), name: name, cwd: project, windowID: w, sessionID: id))
    }
}

private struct PermissionRow: View {
    let rule: String
    let project: String
    let count: Int
    let example: String
    let showProject: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        // No rule (the request had no command or file) or a bare tool name, from older versions: nothing to offer,
        // since it would allow every command or file.
        let offerable = !rule.isEmpty && rule.contains("(")
        let allowed = model.activity.allowedRules.contains("\(project)|\(rule)") || PermissionRules.isAllowed(rule, project: project)
        HStack(alignment: .firstTextBaseline) {
            Text("\(count)×").font(.callout.monospacedDigit()).frame(minWidth: 28, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.isEmpty ? "(request without details)" : rule).font(.callout.monospaced()).lineLimit(1)
                Text((showProject ? (project as NSString).lastPathComponent + " · " : "") + example)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer()
            if !offerable {
                EmptyView()
            } else if allowed {
                Label("Allowed", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
            } else {
                Button("Always allow…") {
                    if PermissionRules.allowWithConfirmation(rule, project: project) {
                        model.activity.markAllowed("\(project)|\(rule)")
                    }
                }
                .controlSize(.small)
                .help("Add \(rule) to this project's .claude/settings.local.json so Claude stops asking")
            }
        }
    }
}

/// Git numbers for "Lines changed today".
struct WorkToday {
    var commits = 0
    var committedAdded = 0, committedRemoved = 0
    var uncommittedAdded = 0, uncommittedRemoved = 0
    var uncommittedFiles = 0
    /// Oldest change not committed yet (file modification time, not before the last commit).
    var uncommittedSince: Date?

    var isStale: Bool {
        guard let s = uncommittedSince else { return false }
        return Date().timeIntervalSince(s) > 3600 && uncommittedAdded + uncommittedRemoved >= 100
    }

    /// Only the project folder counts, even when it is a subfolder of the repository: log and diff are limited to
    /// `.`, and the diff's paths are made folder-relative (`--relative`) so their files can be found.
    static func load(project: String) async -> WorkToday {
        var w = WorkToday()
        let midnight = ISO8601DateFormatter().string(from: Calendar.current.startOfDay(for: Date()))
        let log = await Git.run(["log", "--since=\(midnight)", "--numstat", "--format=@%h", "--", "."], in: project)
        for line in log.out.split(separator: "\n") {
            if line.hasPrefix("@") { w.commits += 1; continue }
            let f = line.split(separator: "\t")
            if f.count >= 2 { w.committedAdded += Int(f[0]) ?? 0; w.committedRemoved += Int(f[1]) ?? 0 }
        }
        let diff = await Git.run(["diff", "HEAD", "--numstat", "--relative", "--", "."], in: project)
        var paths: [String] = []
        for line in diff.out.split(separator: "\n") {
            let f = line.split(separator: "\t", maxSplits: 2)
            guard f.count == 3 else { continue }
            w.uncommittedAdded += Int(f[0]) ?? 0; w.uncommittedRemoved += Int(f[1]) ?? 0
            paths.append(String(f[2]))
        }
        let untracked = await Git.run(["ls-files", "--others", "--exclude-standard"], in: project)
        paths += untracked.out.split(separator: "\n").map(String.init)
        w.uncommittedFiles = paths.count
        let last = await Git.run(["log", "-1", "--format=%ct"], in: project)
        let lastCommit = Double(last.out.trimmingCharacters(in: .whitespacesAndNewlines)).map { Date(timeIntervalSince1970: $0) } ?? .distantPast
        let fm = FileManager.default
        let mtimes = paths.prefix(500).compactMap {
            (try? fm.attributesOfItem(atPath: (project as NSString).appendingPathComponent($0)))?[.modificationDate] as? Date
        }
        if let oldest = mtimes.min() { w.uncommittedSince = max(oldest, lastCommit) }
        return w
    }
}

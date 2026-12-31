import AppIntents
import Flutter
import Foundation
import UniformTypeIdentifiers

// Siri, Shortcuts and Apple Intelligence actions. This file only collects
// parameters and speaks the reply; the work happens in Dart
// (lib/services/siri/siri_actions.dart) on the app's own controllers.

// MARK: - Bridge to Dart

/// Sends a call to the running app, or to a windowless engine when the app
/// has no UI. Used on the main thread only.
final class SiriBridge {
  static let shared = SiriBridge()

  private var appChannel: FlutterMethodChannel?
  private var appReady = false
  private var engine: FlutterEngine?
  private var engineChannel: FlutterMethodChannel?
  private var engineReady = false
  private var engineCalls = 0

  private static let channelName = "nudge/siri"

  func attachApp(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.appReady = true
      self?.stopIdleEngine()
      if #available(iOS 17.0, *) {
        NudgeShortcuts.updateAppShortcutParameters()
      }
      result(nil)
    }
    appChannel = channel
  }

  @MainActor
  func send(
    _ method: String, _ arguments: [String: Any], needsApp: Bool
  ) async throws -> [String: Any] {
    if needsApp {
      try await wait { self.appReady }
    }
    if appReady, let app = appChannel {
      return try await invoke(app, method, arguments)
    }
    try startEngine()
    engineCalls += 1
    defer {
      engineCalls -= 1
      if appReady { stopIdleEngine() }
    }
    try await wait { self.engineReady }
    guard let headless = engineChannel else { throw SiriError("Open Nudge and try again.") }
    return try await invoke(headless, method, arguments)
  }

  @MainActor
  private func invoke(
    _ channel: FlutterMethodChannel, _ method: String, _ arguments: [String: Any]
  ) async throws -> [String: Any] {
    try await withCheckedThrowingContinuation { continuation in
      channel.invokeMethod(method, arguments: arguments) { value in
        if let reply = value as? [String: Any] {
          continuation.resume(returning: reply)
        } else {
          continuation.resume(throwing: SiriError("Nudge could not do that. Open the app."))
        }
      }
    }
  }

  private func startEngine() throws {
    if engine != nil { return }
    let newEngine = FlutterEngine(name: "nudge-siri", project: nil, allowHeadlessExecution: true)
    guard
      newEngine.run(
        withEntrypoint: "siriMain",
        libraryURI: "package:todo_list/services/siri/siri_bridge.dart")
    else {
      throw SiriError("Open Nudge and try again.")
    }
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: newEngine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "ready" { self?.engineReady = true }
      result(nil)
    }
    GeneratedPluginRegistrant.register(with: newEngine)
    engine = newEngine
    engineChannel = channel
  }

  private func stopIdleEngine() {
    guard engineCalls == 0, let old = engine else { return }
    old.destroyContext()
    engine = nil
    engineChannel = nil
    engineReady = false
  }

  @MainActor
  private func wait(for ready: () -> Bool) async throws {
    for _ in 0..<200 {
      if ready() { return }
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    throw SiriError("Nudge took too long to start. Try again.")
  }
}

struct SiriError: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

@available(iOS 16.0, *)
extension SiriError: CustomLocalizedStringResourceConvertible {
  var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// Runs an action and returns the sentence to speak.
@MainActor
private func siri(
  _ method: String, _ arguments: [String: Any] = [:], needsApp: Bool = false
) async throws -> String {
  let reply = try await SiriBridge.shared.send(method, arguments, needsApp: needsApp)
  let message = reply["message"] as? String ?? ""
  guard reply["ok"] as? Bool == true else { throw SiriError(message) }
  return message
}

private typealias SiriRow = (id: String, title: String, subtitle: String)

@MainActor
private func siriRows(_ method: String, _ query: String = "") async throws -> [SiriRow] {
  let reply = try await SiriBridge.shared.send(method, ["query": query], needsApp: false)
  let items = reply["items"] as? [[String: Any]] ?? []
  return items.map {
    (
      id: $0["id"] as? String ?? "",
      title: $0["title"] as? String ?? "",
      subtitle: $0["subtitle"] as? String ?? ""
    )
  }
}

private func dayString(_ date: Date) -> String {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .current
  let parts = calendar.dateComponents([.year, .month, .day], from: date)
  return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

// MARK: - Things Siri can pick from

@available(iOS 17.0, *)
struct TaskEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Task"
  static var defaultQuery = TaskQuery()

  let id: String
  let title: String
  let subtitle: String

  var displayRepresentation: DisplayRepresentation {
    subtitle.isEmpty
      ? DisplayRepresentation(title: "\(title)")
      : DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
  }
}

@available(iOS 17.0, *)
struct TaskQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [TaskEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [TaskEntity] {
    try await siriRows("listTasks", string).map {
      TaskEntity(id: $0.id, title: $0.title, subtitle: $0.subtitle)
    }
  }

  func suggestedEntities() async throws -> [TaskEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct CompletedTaskEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Completed Task"
  static var defaultQuery = CompletedTaskQuery()

  let id: String
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct CompletedTaskQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [CompletedTaskEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [CompletedTaskEntity] {
    try await siriRows("listCompletedTasks", string).map {
      CompletedTaskEntity(id: $0.id, title: $0.title)
    }
  }

  func suggestedEntities() async throws -> [CompletedTaskEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct HabitEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
  static var defaultQuery = HabitQuery()

  let id: String
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct HabitQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [HabitEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [HabitEntity] {
    try await siriRows("listHabits", string).map { HabitEntity(id: $0.id, title: $0.title) }
  }

  func suggestedEntities() async throws -> [HabitEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
struct GoalEntity: AppEntity {
  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Goal"
  static var defaultQuery = GoalQuery()

  let id: String
  let title: String

  var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
}

@available(iOS 17.0, *)
struct GoalQuery: EntityStringQuery {
  func entities(for identifiers: [String]) async throws -> [GoalEntity] {
    try await suggestedEntities().filter { identifiers.contains($0.id) }
  }

  func entities(matching string: String) async throws -> [GoalEntity] {
    try await siriRows("listGoals", string).map { GoalEntity(id: $0.id, title: $0.title) }
  }

  func suggestedEntities() async throws -> [GoalEntity] {
    try await entities(matching: "")
  }
}

@available(iOS 17.0, *)
enum PriorityOption: String, AppEnum {
  case none, low, medium, high

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Priority"
  static var caseDisplayRepresentations: [PriorityOption: DisplayRepresentation] = [
    .none: "None", .low: "Low", .medium: "Medium", .high: "High",
  ]
}

@available(iOS 17.0, *)
enum ScreenOption: String, AppEnum {
  case focus, calendar, habits, goals, quickAdd, completed, search, settings

  static var typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
  static var caseDisplayRepresentations: [ScreenOption: DisplayRepresentation] = [
    .focus: "Focus", .calendar: "Calendar", .habits: "Habits", .goals: "Goals",
    .quickAdd: "Quick Add", .completed: "Completed", .search: "Search", .settings: "Settings",
  ]
}

// MARK: - Task actions

@available(iOS 17.0, *)
struct AddTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Task"
  static var description = IntentDescription(
    "Adds a task. Understands dates like \"tomorrow 5pm\" and #tags.")

  @Parameter(title: "Task", requestValueDialog: "What should I add?")
  var text: String

  @Parameter(title: "Priority")
  var priority: PriorityOption?

  static var parameterSummary: some ParameterSummary {
    Summary("Add \(\.$text)") { \.$priority }
  }

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri(
      "addTask", ["text": text, "priority": priority?.rawValue ?? ""])
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct AgendaIntent: AppIntent {
  static var title: LocalizedStringResource = "What's Due"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri("agenda")
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SearchTasksIntent: AppIntent {
  static var title: LocalizedStringResource = "Search Tasks"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Search for", requestValueDialog: "What should I look for?")
  var query: String

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri("searchTasks", ["query": query])
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct CompleteTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Complete Task"

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  static var parameterSummary: some ParameterSummary { Summary("Complete \(\.$task)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("completeTask", ["id": task.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct RestoreTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Restore Completed Task"

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: CompletedTaskEntity

  static var parameterSummary: some ParameterSummary { Summary("Restore \(\.$task)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("restoreTask", ["id": task.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SnoozeTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Snooze Task"

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  @Parameter(title: "Minutes", default: 15)
  var minutes: Int

  static var parameterSummary: some ParameterSummary {
    Summary("Snooze \(\.$task) for \(\.$minutes) minutes")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("snoozeTask", ["id": task.id, "minutes": minutes])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct DeferTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Move Task"
  static var description = IntentDescription("Moves a task to another day (tomorrow by default).")

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  @Parameter(title: "Day")
  var day: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("Move \(\.$task)") { \.$day }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri(
      "deferTask", ["id": task.id, "date": day.map(dayString) ?? ""])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct EditTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Edit Task"

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  @Parameter(title: "New title")
  var newTitle: String?

  @Parameter(title: "Priority")
  var priority: PriorityOption?

  @Parameter(title: "Due date")
  var day: Date?

  static var parameterSummary: some ParameterSummary {
    Summary("Edit \(\.$task)") {
      \.$newTitle
      \.$priority
      \.$day
    }
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri(
      "editTask",
      [
        "id": task.id, "title": newTitle ?? "", "priority": priority?.rawValue ?? "",
        "date": day.map(dayString) ?? "",
      ])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct DeleteTaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Delete Task"
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  static var parameterSummary: some ParameterSummary { Summary("Delete \(\.$task)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    try await requestConfirmation(result: .result(dialog: "Delete \(task.title)?"))
    let message = try await siri("deleteTask", ["id": task.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct AddSubtaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Subtask"

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  @Parameter(title: "Subtask", requestValueDialog: "What is the subtask?")
  var name: String

  static var parameterSummary: some ParameterSummary { Summary("Add \(\.$name) to \(\.$task)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addSubtask", ["id": task.id, "title": name])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct CompleteSubtaskIntent: AppIntent {
  static var title: LocalizedStringResource = "Complete Subtask"

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  @Parameter(title: "Subtask", requestValueDialog: "Which subtask?")
  var name: String

  static var parameterSummary: some ParameterSummary { Summary("Tick \(\.$name) in \(\.$task)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("completeSubtask", ["id": task.id, "title": name])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct StartFocusIntent: AppIntent {
  static var title: LocalizedStringResource = "Start Focus Timer"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "Task", requestValueDialog: "Which task?")
  var task: TaskEntity

  static var parameterSummary: some ParameterSummary { Summary("Focus on \(\.$task)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("startFocus", ["id": task.id], needsApp: true)
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - Habit actions

@available(iOS 17.0, *)
struct AddHabitIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Habit"

  @Parameter(title: "Habit", requestValueDialog: "What habit?")
  var name: String

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addHabit", ["title": name])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct CheckHabitIntent: AppIntent {
  static var title: LocalizedStringResource = "Check Off Habit"

  @Parameter(title: "Habit", requestValueDialog: "Which habit?")
  var habit: HabitEntity

  static var parameterSummary: some ParameterSummary { Summary("Check off \(\.$habit)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("checkHabit", ["id": habit.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct StartHabitTimerIntent: AppIntent {
  static var title: LocalizedStringResource = "Start Habit Timer"

  @Parameter(title: "Habit", requestValueDialog: "Which habit?")
  var habit: HabitEntity

  static var parameterSummary: some ParameterSummary { Summary("Start timer for \(\.$habit)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("startHabitTimer", ["id": habit.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct PauseHabitTimerIntent: AppIntent {
  static var title: LocalizedStringResource = "Pause Habit Timer"

  @Parameter(title: "Habit", requestValueDialog: "Which habit?")
  var habit: HabitEntity

  static var parameterSummary: some ParameterSummary { Summary("Pause timer for \(\.$habit)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("pauseHabitTimer", ["id": habit.id])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct HabitStatusIntent: AppIntent {
  static var title: LocalizedStringResource = "Habits Left Today"

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri("habitStatus")
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - Goal actions

@available(iOS 17.0, *)
struct AddGoalIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Goal"

  @Parameter(title: "Goal", requestValueDialog: "What is the goal?")
  var name: String

  @Parameter(title: "Target date", requestValueDialog: "By when?")
  var day: Date

  static var parameterSummary: some ParameterSummary { Summary("Add goal \(\.$name) by \(\.$day)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addGoal", ["title": name, "date": dayString(day)])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct SetGoalProgressIntent: AppIntent {
  static var title: LocalizedStringResource = "Set Goal Progress"

  @Parameter(title: "Goal", requestValueDialog: "Which goal?")
  var goal: GoalEntity

  @Parameter(title: "Percent", inclusiveRange: (0, 100), requestValueDialog: "What percent?")
  var percent: Int

  static var parameterSummary: some ParameterSummary {
    Summary("Set \(\.$goal) to \(\.$percent) percent")
  }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("setGoalProgress", ["id": goal.id, "percent": percent])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct AddGoalCheckpointIntent: AppIntent {
  static var title: LocalizedStringResource = "Add Goal Checkpoint"

  @Parameter(title: "Goal", requestValueDialog: "Which goal?")
  var goal: GoalEntity

  @Parameter(title: "Checkpoint", requestValueDialog: "What is the checkpoint?")
  var name: String

  static var parameterSummary: some ParameterSummary { Summary("Add \(\.$name) to \(\.$goal)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("addGoalCheckpoint", ["id": goal.id, "title": name])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct CompleteGoalCheckpointIntent: AppIntent {
  static var title: LocalizedStringResource = "Complete Goal Checkpoint"

  @Parameter(title: "Goal", requestValueDialog: "Which goal?")
  var goal: GoalEntity

  @Parameter(title: "Checkpoint", requestValueDialog: "Which checkpoint?")
  var name: String

  static var parameterSummary: some ParameterSummary { Summary("Tick \(\.$name) in \(\.$goal)") }

  func perform() async throws -> some IntentResult & ProvidesDialog {
    let message = try await siri("completeGoalCheckpoint", ["id": goal.id, "title": name])
    return .result(dialog: IntentDialog(stringLiteral: message))
  }
}

@available(iOS 17.0, *)
struct GoalStatusIntent: AppIntent {
  static var title: LocalizedStringResource = "Goal Progress"

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let message = try await siri("goalStatus")
    return .result(value: message, dialog: IntentDialog(stringLiteral: message))
  }
}

// MARK: - Export

/// Returns the data as a file, for a shortcut to save or send wherever the
/// user's own report tool can read it.
@available(iOS 17.0, *)
struct ExportNudgeDataIntent: AppIntent {
  static var title: LocalizedStringResource = "Export Nudge Data"
  static var description = IntentDescription("Returns your tasks, habits and goals as a file.")
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
    let reply = try await SiriBridge.shared.send("exportData", [:], needsApp: false)
    guard reply["ok"] as? Bool == true, let data = reply["data"] as? String else {
      throw SiriError(reply["message"] as? String ?? "Nudge could not export. Open the app.")
    }
    return .result(
      value: IntentFile(data: Data(data.utf8), filename: "nudge.json", type: .json))
  }
}

// MARK: - Open the app

@available(iOS 17.0, *)
struct OpenScreenIntent: AppIntent {
  static var title: LocalizedStringResource = "Open Screen"
  static var openAppWhenRun: Bool = true

  @Parameter(title: "Screen", requestValueDialog: "Which screen?")
  var screen: ScreenOption

  static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

  func perform() async throws -> some IntentResult {
    _ = try await siri("openScreen", ["screen": screen.rawValue], needsApp: true)
    return .result()
  }
}

// MARK: - Phrases Siri knows without any setup (Apple allows ten)

@available(iOS 17.0, *)
struct NudgeShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: AddTaskIntent(),
      phrases: ["Add a task in \(.applicationName)", "Add to \(.applicationName)"],
      shortTitle: "Add Task", systemImageName: "plus.circle")
    AppShortcut(
      intent: AgendaIntent(),
      phrases: ["What's due in \(.applicationName)", "What's next in \(.applicationName)"],
      shortTitle: "What's Due", systemImageName: "list.bullet")
    AppShortcut(
      intent: CompleteTaskIntent(),
      phrases: [
        "Complete a task in \(.applicationName)",
        "Complete \(\.$task) in \(.applicationName)",
      ],
      shortTitle: "Complete Task", systemImageName: "checkmark.circle")
    AppShortcut(
      intent: SnoozeTaskIntent(),
      phrases: ["Snooze a task in \(.applicationName)"],
      shortTitle: "Snooze Task", systemImageName: "clock")
    AppShortcut(
      intent: DeferTaskIntent(),
      phrases: ["Move a task in \(.applicationName)"],
      shortTitle: "Move Task", systemImageName: "calendar")
    AppShortcut(
      intent: CheckHabitIntent(),
      phrases: [
        "Check off a habit in \(.applicationName)",
        "Check off \(\.$habit) in \(.applicationName)",
      ],
      shortTitle: "Check Habit", systemImageName: "repeat")
    AppShortcut(
      intent: StartHabitTimerIntent(),
      phrases: ["Start a habit timer in \(.applicationName)"],
      shortTitle: "Habit Timer", systemImageName: "timer")
    AppShortcut(
      intent: StartFocusIntent(),
      phrases: ["Start focus in \(.applicationName)"],
      shortTitle: "Focus Timer", systemImageName: "scope")
    AppShortcut(
      intent: HabitStatusIntent(),
      phrases: ["Which habits are left in \(.applicationName)"],
      shortTitle: "Habits Left", systemImageName: "checklist")
    AppShortcut(
      intent: OpenScreenIntent(),
      phrases: ["Open \(\.$screen) in \(.applicationName)"],
      shortTitle: "Open Screen", systemImageName: "square.grid.2x2")
  }
}

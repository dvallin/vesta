import SwiftData
import XCTest

@testable import Vesta

/// Locks the todo list filter semantics, especially the default
/// `todayAndOverdue` mode which surfaces overdue tasks next to today's.
@MainActor
final class TodoListFilteringTests: XCTestCase {
    private var viewModel: TodoListViewModel!
    private var owner: User!

    private let calendar = DateUtils.calendar

    override func setUp() {
        super.setUp()
        viewModel = TodoListViewModel()
        owner = Fixtures.createUser()
        owner.uid = "filter-tests-user"
        owner.isOnHoliday = false
    }

    override func tearDown() {
        viewModel = nil
        owner = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeItem(
        title: String,
        dueDate: Date?,
        ignoreTimeComponent: Bool = true,
        isCompleted: Bool = false,
        category: TodoItemCategory? = nil
    ) -> TodoItem {
        TodoItem(
            title: title,
            details: "",
            dueDate: dueDate,
            isCompleted: isCompleted,
            ignoreTimeComponent: ignoreTimeComponent,
            category: category,
            owner: owner
        )
    }

    private func days(_ offset: Int) -> Date {
        calendar.startOfDay(for: Date()).addingTimeInterval(Double(offset) * 86400)
    }

    private func titles(_ items: [TodoItem]) -> Set<String> {
        Set(items.map(\.title))
    }

    // MARK: - todayAndOverdue

    func testTodayAndOverdueIncludesTodayAndOverdue() {
        let timedToday = makeItem(
            title: "timed today", dueDate: Date().addingTimeInterval(2 * 3600),
            ignoreTimeComponent: false)
        let allDayToday = makeItem(title: "all day today", dueDate: days(0))
        let overdue = makeItem(title: "overdue", dueDate: days(-1))
        let overdueTimed = makeItem(
            title: "overdue timed", dueDate: Date().addingTimeInterval(-7200),
            ignoreTimeComponent: false)
        let tomorrow = makeItem(title: "tomorrow", dueDate: days(1))
        let noDueDate = makeItem(title: "no due date", dueDate: nil)
        let completedToday = makeItem(
            title: "completed today", dueDate: days(0), isCompleted: true)

        viewModel.filterMode = .todayAndOverdue
        let result = titles(
            viewModel.filterItems(todoItems: [
                timedToday, allDayToday, overdue, overdueTimed, tomorrow, noDueDate,
                completedToday,
            ]))

        XCTAssertEqual(result, ["timed today", "all day today", "overdue", "overdue timed"])
    }

    func testTodayAndOverdueExcludesHolidayFrozenOverdueItems() {
        let freezableCategory = TodoItemCategory(name: "Freezable", isFreezable: true)
        let frozenOverdue = makeItem(
            title: "frozen overdue", dueDate: days(-3), category: freezableCategory)
        let frozenToday = makeItem(
            title: "frozen today", dueDate: days(0), category: freezableCategory)
        owner.isOnHoliday = true

        viewModel.filterMode = .todayAndOverdue
        let result = titles(viewModel.filterItems(todoItems: [frozenOverdue, frozenToday]))

        // Freezing suppresses overdue nagging only (isOverdue is false while frozen),
        // so the frozen overdue task is hidden while a task due today still shows —
        // same as the plain Today filter.
        XCTAssertEqual(result, ["frozen today"])
    }

    func testTodayAndOverdueExcludesRescheduledToToday() {
        // A task that was overdue but already rescheduled to today is not overdue
        // any more (isToday), so it appears exactly once, as today's task.
        let item = makeItem(title: "rescheduled", dueDate: days(-2))
        item.rescheduleDate = days(0)

        viewModel.filterMode = .todayAndOverdue
        let result = viewModel.filterItems(todoItems: [item])

        XCTAssertEqual(result.count, 1)
    }

    // MARK: - Defaults & neutral filters

    func testTodayAndOverdueIsTheDefaultMode() {
        XCTAssertEqual(TodoListViewModel().filterMode, .todayAndOverdue)
    }

    func testResetRestoresDefaultMode() {
        viewModel.filterMode = .all
        viewModel.selectedPriority = 2
        viewModel.searchText = "abc"

        viewModel.reset()

        XCTAssertEqual(viewModel.filterMode, .todayAndOverdue)
        XCTAssertNil(viewModel.selectedPriority)
        XCTAssertEqual(viewModel.searchText, "")
    }

    func testDefaultModeIsNotAnActiveFilter() {
        let fresh = TodoListViewModel()
        XCTAssertFalse(
            fresh.hasActiveFilters, "the default mode must not show the Clear chip on launch")

        fresh.filterMode = .next3Days
        XCTAssertTrue(fresh.hasActiveFilters)
    }

    func testPresetsTodayDueDateOnlyForDefaultMode() {
        XCTAssertTrue(FilterMode.todayAndOverdue.presetsTodayDueDate)
        XCTAssertFalse(FilterMode.all.presetsTodayDueDate)
        XCTAssertFalse(FilterMode.next3Days.presetsTodayDueDate)
        XCTAssertFalse(FilterMode.completed.presetsTodayDueDate)
        XCTAssertFalse(FilterMode.noDueDate.presetsTodayDueDate)
    }

    func testShowsRescheduleActionOnlyInDefaultMode() {
        XCTAssertTrue(FilterMode.todayAndOverdue.showsRescheduleAction)
        XCTAssertFalse(FilterMode.all.showsRescheduleAction)
        XCTAssertFalse(FilterMode.next3Days.showsRescheduleAction)
        XCTAssertFalse(FilterMode.noDueDate.showsRescheduleAction)
        XCTAssertFalse(FilterMode.completed.showsRescheduleAction)
    }

    func testRescheduleActionOnlyOfferedWhenOverdueTasksExist() {
        let today = makeItem(title: "today", dueDate: days(0))
        viewModel.filterMode = .todayAndOverdue
        XCTAssertFalse(
            viewModel.hasRescheduleOverdueTasks(todoItems: [today]),
            "no overdue tasks → no banner")

        let overdue = makeItem(title: "overdue", dueDate: days(-1))
        XCTAssertTrue(viewModel.hasRescheduleOverdueTasks(todoItems: [today, overdue]))
    }
}

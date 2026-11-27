import SwiftUI
import os

/// View representing a list of todo items.
struct TodoList: View {
    private let logger = Logger(subsystem: "com.yourapp.Vesta", category: "TodoList")

    @Bindable var viewModel: TodoListViewModel

    var todoItems: [TodoItem]

    var body: some View {
        List {
            ForEach(filteredTodoItems) { item in
                TodoListItem(
                    viewModel: viewModel,
                    item: item
                )
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    // Quick reschedule to preset or custom dates
                    Button {
                        viewModel.rescheduleTarget = item
                    } label: {
                        Label(
                            NSLocalizedString("Reschedule", comment: "Reschedule swipe action"),
                            systemImage: "calendar")
                    }
                    .tint(.blue)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    // Delete action
                    Button(role: .destructive) {
                        deleteTodoItem(item)
                    } label: {
                        Label(NSLocalizedString("Delete", comment: "Delete swipe action"), systemImage: "trash")
                    }
                    // Skip action for recurring todos
                    if item.recurrenceFrequency != nil {
                        Button {
                            skipTodoItem(item)
                        } label: {
                            Label(NSLocalizedString("Skip", comment: "Skip swipe action"), systemImage: "forward.end")
                        }
                        .tint(.yellow)
                    }
                }
            }
            .onDelete(perform: deleteTodoItems)
        }
        .overlay {
            if filteredTodoItems.isEmpty {
                ContentUnavailableView(
                    label: {
                        Label(
                            NSLocalizedString("No Todo Items", comment: "Empty todo list title"),
                            systemImage: "checklist"
                        )
                    },
                    description: {
                        Text(
                            NSLocalizedString(
                                "No items visible right now.",
                                comment: "Empty todo list description"
                            )
                        )
                    },
                    actions: {
                        HStack {
                            if viewModel.filterMode != .all || viewModel.selectedPriority != nil {
                                Button(
                                    NSLocalizedString("Show All", comment: "Show all todos button")
                                ) {
                                    logger.info("Show All button tapped")
                                    viewModel.filterMode = .all
                                    viewModel.selectedPriority = nil
                                    viewModel.selectedCategory = nil
                                }
                            }
                        }
                    }
                )
            }
        }
        .onAppear {
            logger.info("TodoList appeared with \(todoItems.count) items")
        }
        .confirmationDialog(
            NSLocalizedString("Reschedule task", comment: "Title of the reschedule dialog"),
            isPresented: Binding(
                get: { viewModel.rescheduleTarget != nil },
                set: { if !$0 { viewModel.rescheduleTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let item = viewModel.rescheduleTarget {
                Button(NSLocalizedString("Today", comment: "Reschedule to today")) {
                    viewModel.rescheduleItem(item, to: DateUtils.todayStartOfday())
                    viewModel.rescheduleTarget = nil
                }
                Button(NSLocalizedString("Tomorrow", comment: "Reschedule to tomorrow")) {
                    viewModel.rescheduleItem(item, to: DateUtils.tomorrow())
                    viewModel.rescheduleTarget = nil
                }
                Button(NSLocalizedString("This Weekend", comment: "Reschedule to this weekend")) {
                    viewModel.rescheduleItem(item, to: DateUtils.thisWeekendSaturday())
                    viewModel.rescheduleTarget = nil
                }
                Button(NSLocalizedString("Next Week", comment: "Reschedule to next week")) {
                    viewModel.rescheduleItem(item, to: DateUtils.nextWeekMonday())
                    viewModel.rescheduleTarget = nil
                }
                Button(
                    NSLocalizedString(
                        "Pick Date…", comment: "Choose a custom reschedule date")
                ) {
                    viewModel.beginCustomReschedule(item)
                    viewModel.rescheduleTarget = nil
                }
                Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {
                    viewModel.rescheduleTarget = nil
                }
            }
        }
        .sheet(item: $viewModel.customRescheduleItem) { item in
            NavigationStack {
                DatePicker(
                    NSLocalizedString("Date", comment: "Reschedule date picker label"),
                    selection: $viewModel.customRescheduleDate,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle(
                    NSLocalizedString("Reschedule", comment: "Reschedule sheet title")
                )
                #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(NSLocalizedString("Cancel", comment: "Cancel button")) {
                            viewModel.customRescheduleItem = nil
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(
                            NSLocalizedString("Reschedule", comment: "Confirm reschedule")
                        ) {
                            viewModel.rescheduleItem(item, to: viewModel.customRescheduleDate)
                            viewModel.customRescheduleItem = nil
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private var filteredTodoItems: [TodoItem] {
        viewModel.filterItems(todoItems: todoItems)
    }

    private func deleteTodoItems(offsets: IndexSet) {
        withAnimation {
            for index in offsets {
                deleteTodoItem(filteredTodoItems[index])
            }
        }
    }

    private func deleteTodoItem(_ item: TodoItem) {
        withAnimation {
            viewModel.deleteItem(item) { item, id in
                viewModel.undoDeleteItem(item, id: id)
            }
        }
    }

    private func skipTodoItem(_ item: TodoItem) {
        withAnimation {
            viewModel.skip(item) { item, id in
                viewModel.undoLastEvent(item, id: id)
            }
        }
    }
}

// MARK: - Previews
#Preview {
    let todoItems = [
        Fixtures.todoItem(
            title: "Buy groceries",
            details: "Milk, Bread, Eggs",
            dueDate: Date().addingTimeInterval(3600),
            recurrenceFrequency: .daily,
            recurrenceType: .fixed
        ),
        Fixtures.completedTodoItem(
            title: "Call John",
            details: "Discuss the project details",
            dueDate: Date().addingTimeInterval(-3600),
            recurrenceFrequency: .weekly
        ),
        Fixtures.todoItem(
            title: "Workout",
            details: "Go for a run"
        ),
        Fixtures.todayTodoItem(
            title: "Read a book",
            details: "Chapter 1-3"
        ),
    ]

    return NavigationStack {
        TodoList(
            viewModel: TodoListViewModel(),
            todoItems: todoItems
        )
    }
}

#Preview("With Search") {
    let todoItems = [
        Fixtures.todoItem(
            title: "Buy groceries",
            details: "Milk, Bread, Eggs",
            dueDate: Date().addingTimeInterval(3600)
        ),
        Fixtures.todoItem(
            title: "Buy new phone",
            details: "Compare prices",
            dueDate: Date().addingTimeInterval(7200)
        ),
    ]

    return NavigationStack {
        TodoList(
            viewModel: TodoListViewModel(),
            todoItems: todoItems
        )
    }
}

#Preview("Today's Tasks") {
    let todoItems = [
        Fixtures.todayTodoItem(
            title: "Morning workout",
            details: "30 minutes cardio"
        ),
        Fixtures.todayTodoItem(
            title: "Team meeting",
            details: "Sprint planning",
            hoursFromNow: 4
        ),
        Fixtures.upcomingTodoItem(
            title: "Future task",
            details: "Not for today",
            daysFromNow: 2
        ),
    ]

    return NavigationStack {
        TodoList(
            viewModel: TodoListViewModel(),
            todoItems: todoItems
        )
    }
}

#Preview("Empty List") {
    return NavigationStack {
        TodoList(
            viewModel: TodoListViewModel(),
            todoItems: []
        )
    }
}

#Preview("All Filtered") {
    let todoItems = [
        Fixtures.completedTodoItem(
            title: "Completed task",
            details: "This is done",
            dueDate: Date()
        ),
        Fixtures.completedTodoItem(
            title: "Another completed task",
            details: "This is also done",
            dueDate: Date()
        ),
    ]

    let viewModel = TodoListViewModel()

    return NavigationStack {
        TodoList(
            viewModel: viewModel,
            todoItems: todoItems
        )
    }
}

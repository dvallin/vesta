import SwiftData
import SwiftUI

struct CompletedTodoListView: View {
    var viewModel: TodoListViewModel
    @Query<TodoItem>(
        sort: [
            SortDescriptor(\TodoItem.priority, order: .forward),
            SortDescriptor(\TodoItem.dueDate, order: .forward),
            SortDescriptor(\TodoItem.title, order: .forward),
        ]) var allTodoItems: [TodoItem]

    // Filter in computed property to avoid #Predicate macro issues in Release builds
    private var todoItems: [TodoItem] {
        allTodoItems.filter { $0.isCompleted == true && $0.deletedAt == nil }
    }

    var body: some View {
        TodoListViewInner(viewModel: viewModel, todoItems: todoItems)
    }
}

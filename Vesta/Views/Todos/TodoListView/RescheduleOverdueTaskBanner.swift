import SwiftUI

struct RescheduleOverdueTaskBanner: View {
    var viewModel: TodoListViewModel

    let todoItems: [TodoItem]

    var body: some View {
        // The bulk action only appears in the default view, where the overdue
        // items are visible in the list — never acting on off-screen tasks.
        if viewModel.hasRescheduleOverdueTasks(todoItems: todoItems),
            viewModel.filterMode.showsRescheduleAction
        {
            Button(action: {
                viewModel.rescheduleOverdueTasks(todoItems: todoItems)
                HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
            }) {
                HStack {
                    Image(systemName: "calendar.badge.plus")
                    Text(
                        NSLocalizedString(
                            "Reschedule all overdue tasks to today",
                            comment: "Button to reschedule overdue tasks"))
                }
                .foregroundColor(.white)
                .padding()
                .frame(maxWidth: .infinity)
                .background(Color.blue)
            }
            .padding(.top, 4)
        }
    }
}

#Preview {
    let viewModel = TodoListViewModel()
    RescheduleOverdueTaskBanner(
        viewModel: viewModel,
        todoItems: [
            TodoItem(
                title: "Overdue Task 1",
                details: "This task is overdue",
                dueDate: Calendar.current.date(byAdding: .day, value: -2, to: Date())!,
                owner: Fixtures.createUser()
            ),
            TodoItem(
                title: "Overdue Task 2",
                details: "This task is also overdue",
                dueDate: Calendar.current.date(byAdding: .day, value: -1, to: Date())!,
                owner: Fixtures.createUser()
            ),
        ]
    )
    .padding()
}

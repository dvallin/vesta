import SwiftData
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

struct TodoListView: View {
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var deepLinkManager: DeepLinkManager

    @State var viewModel = TodoListViewModel()

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            if viewModel.filterMode == .completed {
                CompletedTodoListView(viewModel: viewModel)
            } else {
                ActiveTodoListView(viewModel: viewModel)
            }
        }
        .sheet(item: $viewModel.selectedTodoItem) { item in
            TodoItemDetailView(item: item)
        }
        .sheet(isPresented: $viewModel.isPresentingAddTodoItemView) {
            AddTodoItemView(
                selectedCategory: viewModel.selectedCategory,
                selectedPriority: viewModel.selectedPriority ?? 4,
                presetDueDate: viewModel.filterMode.presetsTodayDueDate
                    ? DateUtils.calendar.startOfDay(for: Date()) : nil
            )
        }
        .toast(messages: $viewModel.toastMessages)
        .onAppear {
            viewModel.configureContext(modelContext, auth, syncService)
            viewModel.reset()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .active {
                viewModel.updateCurrentDay()
            }
        }
        #if canImport(UIKit)
            // Day rollover while the app stays open (plus DST/carrier time
            // changes): SwiftUI cannot observe `Date()` on its own, so
            // re-anchor the view model's reference day to refresh all
            // date-dependent views.
            .onReceive(
                NotificationCenter.default.publisher(
                    for: UIApplication.significantTimeChangeNotification)
            ) { _ in
                viewModel.updateCurrentDay()
            }
        #endif
        .onReceive(deepLinkManager.$pendingTodoItemUID) { uid in
            guard let uid = uid else { return }
            // Fetch without predicate to avoid #Predicate macro issues in Release builds
            let descriptor = FetchDescriptor<TodoItem>()
            if let allItems = try? modelContext.fetch(descriptor),
               let item = allItems.first(where: { $0.uid == uid }) {
                viewModel.selectedTodoItem = item
            }
            deepLinkManager.pendingTodoItemUID = nil
        }
    }
}

#Preview {
    do {
        let container = try ModelContainerHelper.createModelContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext

        let d = Date()
        // Sample items with different dates and titles
        let todoItems = [
            TodoItem(
                title: "Z Task", details: "Details", dueDate: nil,
                owner: Fixtures.createUser()),
            TodoItem(
                title: "A Task", details: "Details", dueDate: d.addingTimeInterval(3600),
                owner: Fixtures.createUser()),
            TodoItem(
                title: "B Task", details: "Details", dueDate: d.addingTimeInterval(3600),
                owner: Fixtures.createUser()),
            TodoItem(
                title: "D Task", details: "Details", dueDate: d.addingTimeInterval(3600),
                priority: 2, owner: Fixtures.createUser()),
            TodoItem(
                title: "B Task", details: "Details", dueDate: d.addingTimeInterval(-24 * 3600),
                owner: Fixtures.createUser()),
            TodoItem(
                title: "C Task", details: "Details", dueDate: nil, owner: Fixtures.createUser()),
        ]

        for item in todoItems {
            context.insert(item)
        }

        return TodoListView()
            .modelContainer(container)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}

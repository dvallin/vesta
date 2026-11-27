import SwiftUI

struct NextMealView: View {
    let meal: Meal
    let onSelect: () -> Void

    var body: some View {
        Section {
            Button(action: {
                HapticFeedbackManager.shared.generateSelectionFeedback()
                onSelect()
            }) {
                VStack(alignment: .leading) {
                    Text(meal.recipe?.title ?? meal.cachedRecipeTitle ?? NSLocalizedString("Recipe Deleted", comment: "Placeholder for deleted recipe"))
                        .font(.headline)
                    if let dueDate = meal.todoItem?.dueDate {
                        Text(dueDate.formattedForDisplay(includeTime: false))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    Text(meal.mealType.displayName)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
        } header: {
            Text(NSLocalizedString("Next Meal", comment: "Next meal section header"))
                .font(.title2)
                .foregroundColor(.primary)
        }
    }
}

#Preview {
    let user = Fixtures.createUser()

    List {
        NextMealView(
            meal: Meal(
                scalingFactor: 1.0,
                todoItem: TodoItem(
                    title: "Cook Spaghetti Carbonara",
                    details: "Make dinner",
                    dueDate: Date().addingTimeInterval(3600),
                    owner: user
                ),
                recipe: Fixtures.bolognese(owner: user),
                mealType: .dinner,
                owner: user
            )
        ) {}
    }
}

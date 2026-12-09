import SwiftData
import SwiftUI

struct UserProfileView: View {
    @EnvironmentObject private var auth: UserAuthService
    @EnvironmentObject private var syncService: SyncService
    @EnvironmentObject private var inviteService: UserInviteService
    @Environment(\.modelContext) private var modelContext
    @Query private var categories: [TodoItemCategory]

    @State var viewModel = UserProfileViewModel()

    @State private var apiKeyInput: String = ""
    @State private var hasAPIKey: Bool = false

    var body: some View {
        @Bindable var viewModel = viewModel
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    userInfoSection

                    Divider()

                    friendsSection

                    Divider()

                    sharingPreferencesSection

                    Divider()

                    privacySection

                    Divider()

                    if FeatureFlags.aiRecipeGeneration {
                        aiConfigurationSection

                        Divider()
                    }

                    systemSection
                }
                .padding()
            }
            .navigationTitle(NSLocalizedString("Profile", comment: "User profile screen title"))
            .toolbar {
                #if os(iOS)
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: {
                            viewModel.save()
                        }) {
                            Text(NSLocalizedString("Save", comment: "Save button"))
                        }
                    }
                #endif
            }
        }
        .sheet(isPresented: $viewModel.isPresentingAddFriendView) {
            AddFriendView()
        }
        .sheet(isPresented: $viewModel.isPresentingInvitesView) {
            InvitesView()
        }
        .alert(
            NSLocalizedString("Delete Account?", comment: "Account deletion confirmation title"),
            isPresented: $viewModel.isPresentingDeleteAccountConfirmation
        ) {
            Button(
                NSLocalizedString("Delete Account", comment: "Confirm account deletion"),
                role: .destructive
            ) {
                viewModel.isPresentingDeleteAccountSheet = true
            }
            Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {}
        } message: {
            Text(
                NSLocalizedString(
                    "This permanently deletes your account and all associated data. This action cannot be undone.",
                    comment: "Account deletion confirmation message"
                ))
        }
        .sheet(isPresented: $viewModel.isPresentingDeleteAccountSheet) {
            DeleteAccountSheet(viewModel: viewModel)
        }
        .alert(
            NSLocalizedString("Remove Friend?", comment: "Remove friend confirmation title"),
            isPresented: $viewModel.isPresentingRemoveFriendConfirmation
        ) {
            Button(
                NSLocalizedString("Remove", comment: "Confirm remove friend"),
                role: .destructive
            ) {
                viewModel.removeConfirmedFriend()
            }
            Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {
                viewModel.friendToRemove = nil
            }
        } message: {
            Text(
                String(
                    format: NSLocalizedString(
                        "Are you sure you want to remove %@ from your friends? Shared items from this friend will no longer appear on your device.",
                        comment: "Remove friend confirmation message"),
                    viewModel.friendToRemove?.displayName
                        ?? viewModel.friendToRemove?.email
                        ?? NSLocalizedString("this user", comment: "Fallback friend name")
                ))
        }
        .alert(
            NSLocalizedString(
                "Unsynced Changes", comment: "Unsynced changes sign-out alert title"),
            isPresented: $viewModel.isPresentingUnsyncedChangesAlert
        ) {
            Button(
                NSLocalizedString(
                    "Discard & Sign Out", comment: "Discard changes and sign out button"),
                role: .destructive
            ) {
                Task { await viewModel.confirmDiscardAndSignOut() }
            }
            Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {
                viewModel.isPresentingUnsyncedChangesAlert = false
            }
        } message: {
            Text(
                NSLocalizedString(
                    "Some changes could not be synced. Signing out will discard them permanently. Stay signed in to retry, or discard and sign out.",
                    comment: "Unsynced changes sign-out alert message"))
        }
        .toast(messages: $viewModel.toastMessages)
        .onAppear {
            viewModel.configureContext(
                modelContext,
                auth,
                syncService: syncService,
                inviteService: inviteService
            )
            hasAPIKey = APIKeyManager.hasAPIKey
        }
    }

    private var userInfoSection: some View {
        VStack(alignment: .center, spacing: 10) {
            if let currentUser = auth.currentUser {
                if let photoURL = currentUser.photoURL, !photoURL.isEmpty {
                    AsyncImage(url: URL(string: photoURL)) { phase in
                        switch phase {
                        case .empty:
                            ProgressView()
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                                .frame(width: 100, height: 100)
                                .clipShape(Circle())
                        case .failure:
                            Image(systemName: "person.circle.fill")
                                .resizable()
                                .frame(width: 100, height: 100)
                                .foregroundColor(.gray)
                        @unknown default:
                            EmptyView()
                        }
                    }
                } else {
                    Image(systemName: "person.circle.fill")
                        .resizable()
                        .frame(width: 100, height: 100)
                        .foregroundColor(.gray)
                }

                Text(
                    currentUser.displayName
                        ?? NSLocalizedString("No Name", comment: "Default display name")
                )
                .font(.title)
                .fontWeight(.bold)

                Text(currentUser.email ?? "")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                VStack(alignment: .center) {
                    Toggle(
                        NSLocalizedString("On Holiday", comment: "On holiday status toggle"),
                        isOn: Binding(
                            get: { viewModel.isOnHoliday },
                            set: { viewModel.updateHolidayStatus(isOnHoliday: $0) }
                        )
                    )
                    .toggleStyle(SwitchToggleStyle(tint: .accentColor))
                    .frame(width: 200)

                    if viewModel.isOnHoliday, let holidayStartDate = viewModel.holidayStartDate {
                        Text(
                            String(
                                format: NSLocalizedString(
                                    "Holiday since: %@", comment: "Holiday start date"),
                                holidayStartDate.formatted(date: .abbreviated, time: .omitted)
                            )
                        )
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.top, 2)
                    }
                }
                .padding(.top, 10)
            } else {
                Text(NSLocalizedString("Not signed in", comment: "Not signed in status"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var friendsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(NSLocalizedString("Friends", comment: "Friends section header"))
                    .font(.headline)

                Spacer()

                Button(action: {
                    HapticFeedbackManager.shared.generateSelectionFeedback()
                    viewModel.isPresentingInvitesView = true
                }) {
                    Label(
                        NSLocalizedString("Invites", comment: "View invites button"),
                        systemImage: "envelope"
                    )
                }

                Button(action: {
                    HapticFeedbackManager.shared.generateSelectionFeedback()
                    viewModel.isPresentingAddFriendView = true
                }) {
                    Label(
                        NSLocalizedString("Add Friend", comment: "Add friend button"),
                        systemImage: "person.badge.plus"
                    )
                }
            }

            if let currentUser = auth.currentUser, !currentUser.friends.isEmpty {
                ForEach(currentUser.friends) { friend in
                    FriendRowView(friend: friend) {
                        viewModel.confirmRemoveFriend(friend)
                    }
                }
            } else {
                Text(
                    NSLocalizedString("No friends added yet", comment: "Empty friends list message")
                )
                .foregroundColor(.secondary)
                .italic()
                .padding()
            }
        }
    }

    private var sharingPreferencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                NSLocalizedString(
                    "Sharing Preferences", comment: "Sharing preferences section header")
            )
            .font(.headline)

            Toggle(
                NSLocalizedString("Share Meal Plans", comment: "Share meal plans toggle"),
                isOn: $viewModel.shareMeals
            )
            .padding(.vertical, 5)

            Toggle(
                NSLocalizedString("Share Shopping List", comment: "Share shopping list toggle"),
                isOn: $viewModel.shareShoppingItems
            )
            .padding(.vertical, 5)

            Text(
                NSLocalizedString("Share Todo Categories", comment: "Share todo categories section")
            )
            .font(.subheadline)
            .padding(.top, 10)

            if categories.isEmpty {
                Text(
                    NSLocalizedString(
                        "No categories available", comment: "Empty todo categories message")
                )
                .foregroundColor(.secondary)
                .italic()
                .padding(.vertical, 5)
            } else {
                ForEach(categories) { category in
                    CategoryToggleView(
                        category: category,
                        isSelected: isCategorySelected(category),
                        onToggle: { isSelected in
                            toggleCategory(category, isSelected: isSelected)
                        }
                    )
                }
            }
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                NSLocalizedString(
                    "Privacy", comment: "Privacy section header")
            )
            .font(.headline)

            Toggle(
                NSLocalizedString(
                    "Allow others to find me by email",
                    comment: "Discoverable toggle"),
                isOn: $viewModel.discoverable
            )
            .padding(.vertical, 5)

            Text(
                NSLocalizedString(
                    "When enabled, other signed-in users can find you by searching for your email address. When disabled, you can only be added by friends who already know your user ID.",
                    comment: "Discoverable toggle description")
            )
            .font(.caption)
            .foregroundColor(.secondary)
        }
    }

    private var aiConfigurationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(NSLocalizedString("AI Configuration", comment: "AI config section header"))
                .font(.headline)

            // Status indicator
            HStack {
                Image(systemName: hasAPIKey ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundColor(hasAPIKey ? .green : .secondary)
                Text(
                    hasAPIKey
                        ? NSLocalizedString("API Key Configured", comment: "API key status")
                        : NSLocalizedString("API Key Not Configured", comment: "API key status")
                )
                .font(.subheadline)
                .foregroundColor(.secondary)
            }

            // Input field
            SecureField(
                NSLocalizedString("Enter Anthropic API Key", comment: "API key placeholder"),
                text: $apiKeyInput
            )
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)

            // Buttons
            HStack(spacing: 12) {
                Button {
                    let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    APIKeyManager.saveAPIKey(trimmed)
                    apiKeyInput = ""
                    hasAPIKey = true
                    HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
                } label: {
                    Label(
                        NSLocalizedString("Save Key", comment: "Save API key button"),
                        systemImage: "key.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if hasAPIKey {
                    Button(role: .destructive) {
                        APIKeyManager.deleteAPIKey()
                        hasAPIKey = false
                        apiKeyInput = ""
                        HapticFeedbackManager.shared.generateNotificationFeedback(type: .success)
                    } label: {
                        Label(
                            NSLocalizedString("Remove Key", comment: "Remove API key button"),
                            systemImage: "trash"
                        )
                    }
                    .buttonStyle(.bordered)
                }
            }

            Text(
                NSLocalizedString(
                    "Your API key is stored locally on this device and never synced to the cloud.",
                    comment: "API key storage info")
            )
            .font(.caption)
            .foregroundColor(.secondary)
        }
    }

    private var systemSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                NSLocalizedString("System", comment: "System section header")
            )
            .font(.headline)

            Link(destination: AppConstants.privacyPolicyURL) {
                HStack {
                    Image(systemName: "doc.text")
                        .foregroundColor(.accentColor)
                    Text(
                        NSLocalizedString(
                            "Privacy Policy", comment: "Privacy policy link")
                    )
                    Spacer()
                    Image(systemName: "arrow.up.right.square")
                        .foregroundColor(.secondary)
                        .font(.caption)
                }
                .padding(.vertical, 5)
            }
            .buttonStyle(PlainButtonStyle())

            NavigationLink(destination: TrashBinView()) {
                HStack {
                    Image(systemName: "trash.circle")
                        .foregroundColor(.orange)
                    Text(
                        NSLocalizedString(
                            "Trash Bin", comment: "Trash Bin navigation link")
                    )
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundColor(.secondary)
                        .font(.caption)
                }
                .padding(.vertical, 5)
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: {
                Task { await viewModel.signOut() }
            }) {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundColor(.accentColor)
                    Text(
                        NSLocalizedString("Sign Out", comment: "Sign out button")
                    )
                    Spacer()
                }
                .padding(.vertical, 5)
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: {
                viewModel.isPresentingDeleteAccountConfirmation = true
            }) {
                HStack {
                    Image(systemName: "person.crop.circle.badge.minus")
                        .foregroundColor(.red)
                    Text(
                        NSLocalizedString("Delete Account", comment: "Delete account button")
                    )
                    .foregroundColor(.red)
                    Spacer()
                }
                .padding(.vertical, 5)
            }
            .buttonStyle(PlainButtonStyle())
        }
    }

    private func isCategorySelected(_ category: TodoItemCategory) -> Bool {
        viewModel.selectedCategories.contains { $0.id == category.id }
    }

    private func toggleCategory(_ category: TodoItemCategory, isSelected: Bool) {
        if isSelected {
            if !viewModel.selectedCategories.contains(where: { $0.id == category.id }) {
                viewModel.selectedCategories.append(category)
            }
        } else {
            viewModel.selectedCategories.removeAll { $0.id == category.id }
        }
    }
}

struct FriendRowView: View {
    let friend: User
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack {
            if let photoURL = friend.photoURL, !photoURL.isEmpty {
                AsyncImage(url: URL(string: photoURL)) { phase in
                    switch phase {
                    case .empty:
                        ProgressView()
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: 40, height: 40)
                            .clipShape(Circle())
                    case .failure:
                        Image(systemName: "person.circle.fill")
                            .resizable()
                            .frame(width: 40, height: 40)
                            .foregroundColor(.gray)
                    @unknown default:
                        EmptyView()
                    }
                }
                .frame(width: 40, height: 40)
            } else {
                Image(systemName: "person.circle.fill")
                    .resizable()
                    .frame(width: 40, height: 40)
                    .foregroundColor(.gray)
            }

            VStack(alignment: .leading) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(
                            friend.displayName
                                ?? NSLocalizedString(
                                    "No Name", comment: "Default friend display name")
                        )
                        .font(.body)

                        if friend.isOnHoliday {
                            Image(systemName: "airplane.circle.fill")
                                .foregroundColor(.blue)
                                .font(.caption)
                        }
                    }

                    if friend.isOnHoliday, let holidayStartDate = friend.holidayStartDate {
                        Text(
                            String(
                                format: NSLocalizedString(
                                    "Since %@", comment: "Friend's holiday start date"),
                                holidayStartDate.formatted(date: .abbreviated, time: .omitted)
                            )
                        )
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    }
                }

                Text(friend.email ?? "")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if let onRemove = onRemove {
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "person.badge.minus")
                        .foregroundColor(.red)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(
                    NSLocalizedString("Remove Friend", comment: "Remove friend accessibility label")
                )
            }
        }
        .padding(.vertical, 5)
    }
}

struct CategoryToggleView: View {
    let category: TodoItemCategory
    let isSelected: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        Toggle(
            isOn: Binding(
                get: { isSelected },
                set: { onToggle($0) }
            )
        ) {
            HStack {
                if let colorHex = category.color, let color = Color(hex: colorHex) {
                    Circle()
                        .fill(color)
                        .frame(width: 16, height: 16)
                }

                Text(category.name)
                    .font(.body)
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    do {
        let services = try AppServices.make(isStoredInMemoryOnly: true)
        let context = services.container.mainContext

        let user = Fixtures.createUser()

        // Add some friends
        let friend1 = User(uid: "friend1", email: "friend1@example.com", displayName: "Friend One")
        friend1.isOnHoliday = true
        friend1.holidayStartDate = Date().addingTimeInterval(-86400 * 5)  // 5 days ago
        let friend2 = User(uid: "friend2", email: "friend2@example.com", displayName: "Friend Two")
        user.friends = [friend1, friend2]

        // Add some categories
        let categories = [
            TodoItemCategory(name: "Work", color: "#FF0000"),
            TodoItemCategory(name: "Personal", color: "#00FF00"),
            TodoItemCategory(name: "Shopping", color: "#0000FF"),
        ]

        for category in categories {
            context.insert(category)
        }

        context.insert(user)

        // Set user on holiday status for preview
        user.isOnHoliday = true
        user.holidayStartDate = Date().addingTimeInterval(-86400 * 3)  // 3 days ago
        services.auth.setCurrentUser(user: user)

        return UserProfileView()
            .modelContainer(services.container)
            .environmentObject(services.auth)
            .environmentObject(services.syncService)
            .environmentObject(services.inviteService)
    } catch {
        return Text("Failed to create ModelContainer")
    }
}

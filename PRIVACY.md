# Privacy Policy for Vesta

**Last updated:** 2026-11-26

## 1. Responsible Party & Contact

The party responsible for data processing in the Vesta app ("the App") is:

> **Maximilian Stribeck**
> **Email:** max@stribeck.de

If you have questions about this policy or want to exercise your data-protection
rights, contact us at the email address above.

## 2. Data We Collect

### 2.1 Account Data
When you create an account we store:

- **Email address** — used for authentication and to let friends find you (only
  if you use the friend feature).
- **Display name** — shown in the app and to your friends.
- **Profile photo URL** — only if one is provided by your sign-in profile.
- **User ID (UID)** — a Firebase-generated identifier that links your data to
  your account.

### 2.2 User Content
To provide the App's functionality we store the content you create:

- Todo items (titles, details, due dates, categories, completion status)
- Meal plans and meals
- Recipes (ingredients, steps, notes, source URLs)
- Shopping list items

### 2.3 Social Features (optional)
If you use the friend/sharing features we additionally store:

- Your friend list (references to other users' UIDs)
- Invites you send or receive (including the email address, display name and
  photo URL of sender and recipient)
- Your sharing preferences (which data categories you share with friends)

A public, minimal **user directory** entry (UID, email, display name, photo URL)
is created when you sign up. By default, this entry is **not visible** to other
users. You can opt in to being discoverable in your profile settings. When
enabled, other signed-in users can find you by searching for your email address.
The entry is deleted together with your account.

### 2.4 Data Stored Locally Only
The following data never leaves your device (except as part of your device's
own backups):

- App preferences and synchronization timestamps (stored in UserDefaults)
- Local cache of your content (on-device database)
- Local notification schedules for task reminders

## 3. How We Use Your Data

All data is used exclusively to provide the App's core functionality:

- Authentication and account management
- Synchronizing your content between your devices
- Sharing content with friends you explicitly connected with
- Local reminders for tasks with a due time

We do **not** use your data for advertising, analytics, or tracking. We do not
sell your data. The App does not use Apple's App Tracking Transparency because
no tracking takes place.

## 4. Third-Party Processors

| Service | Purpose | Data processed |
| --- | --- | --- |
| **Google Firebase Authentication** | Account sign-in | Email address, UID, authentication metadata |
| **Google Cloud Firestore** | Cloud storage & sync | All data listed in sections 2.1–2.3 |

Google processes this data on our behalf as a data processor. Data may be
stored on servers outside your country of residence; see
[Google's Firebase privacy documentation](https://firebase.google.com/support/privacy)
for details.

**Note on AI features:** The App contains experimental, currently disabled
recipe-assistance functionality that would send recipe content to the Anthropic
API using an API key stored only on your device. This feature is inactive in
the current release; no data is sent to Anthropic. This policy will be updated
before the feature is enabled.

## 5. Legal Basis (GDPR)

Processing is based on Art. 6(1)(b) GDPR (performance of a contract — providing
the App's functionality) and, for optional friend features, Art. 6(1)(a) GDPR
(your consent, given by using the feature).

## 6. Data Retention and Deletion

We keep your data for as long as your account exists.

**You can delete your account at any time directly in the App** under
*Profile → System → Delete Account*. This permanently deletes:

- your Firebase account (email, UID),
- your user profile and public directory entry,
- all content you created (todos, meals, recipes, shopping items),
- all data stored locally on the device.

Residual references to your user ID can remain in friends' accounts (e.g. an
entry in their friend list) until they remove you; these references contain no
personal details beyond the identifier.

**Invitation cleanup:** When you delete your account, any invitations you sent
or received are removed from your friends' records. This prevents your email
address and display name from persisting in their invite lists after deletion.

## 7. Your Rights

Under the GDPR you have the right to access, rectification, erasure
(self-service via in-app account deletion), restriction, data portability, and
objection. Contact us (section 1) to exercise them. You also have the right to
lodge a complaint with your local data-protection authority.

## 8. Security

Data is transmitted encrypted (TLS) and stored encrypted at rest by Google
Firebase. Cloud data is protected by security rules that restrict access to
you and — for shared content — your friends.

## 9. Children

The App is not directed at children under 13 (or the minimum age in your
jurisdiction) and we do not knowingly collect data from them.

## 10. Changes to This Policy

We may update this policy when the App changes. The current version is always
available at the URL referenced in App Store Connect; material changes are
announced in the App.

# BillSense

A cross-platform Flutter application that extracts billing-related data from Gmail emails for machine learning model training.

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                              BillSenseApp                                   │
│                     (Material 3 Theme & Navigation)                         │
└─────────────────────────────────────┬───────────────────────────────────────┘
                                      │
                    ┌─────────────────┴─────────────────┐
                    │                                   │
                    ▼                                   ▼
        ┌───────────────────┐               ┌───────────────────┐
        │   UI Layer        │               │  Service Layer    │
        │   (Screens)       │               │                   │
        └───────┬───────────┘               └─────────┬─────────┘
                │                                     │
    ┌───────────┼───────────┐             ┌───────────┼───────────┐
    │           │           │             │           │           │
    ▼           ▼           ▼             ▼           ▼           ▼
┌───────┐ ┌─────────┐ ┌─────────┐   ┌─────────┐ ┌────────────┐ ┌───────────┐
│Landing│ │ SignIn/ │ │  Email  │   │ Gmail   │ │Notification│ │  Shared   │
│Screen │ │ SignUp  │ │ Screens │   │ Service │ │  Service   │ │Preferences│
└───────┘ └─────────┘ └─────────┘   └────┬────┘ └─────┬──────┘ └───────────┘
                                         │           │
                                         │           │
                    ┌────────────────────┴───────────┴────────────────────┐
                    │                External Services                    │
                    │  ┌────────────────┐    ┌─────────────────────────┐  │
                    │  │  Google OAuth  │    │       Gmail API         │  │
                    │  │   (Sign-In)    │    │   (Read-Only Access)    │  │
                    │  └────────────────┘    └─────────────────────────┘  │
                    └─────────────────────────────────────────────────────┘
```

## Data Flow

```
┌──────────────┐    OAuth 2.0     ┌──────────────┐
│    User      │ ───────────────► │   Google     │
│              │ ◄─────────────── │   Sign-In    │
└──────┬───────┘   Access Token   └──────────────┘
       │
       │ Authenticated
       ▼
┌──────────────┐                  ┌──────────────┐
│ GmailService │ ◄──────────────► │  Gmail API   │
│              │   Fetch Emails   │   (v1)       │
└──────┬───────┘                  └──────────────┘
       │
       │ EmailMessage[]
       ▼
┌──────────────┐                  ┌──────────────┐
│EmailListScreen│                 │Notification  │
│              │ ───────────────► │  Service     │
└──────┬───────┘   New Messages   └──────┬───────┘
       │                                 │
       │ Select Email                    │ Store Seen IDs
       ▼                                 ▼
┌──────────────┐                  ┌──────────────┐
│EmailDetail   │                  │   Shared     │
│   Screen     │                  │ Preferences  │
└──────┬───────┘                  └──────────────┘
       │
       │ Transform
       ▼
┌──────────────┐
│  ML Model    │
│   Input      │
│  (Formatted) │
└──────────────┘
```

## Component Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                        lib/main.dart                            │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  ┌─────────────────────────────────────────────────────────┐    │
│  │                    BillSenseApp                         │    │
│  │  - Material 3 Theme Configuration                       │    │
│  │  - Google Fonts (Space Grotesk)                         │    │
│  │  - Custom Color Scheme (Primary: #1D4ED8)             │    │
│  └─────────────────────────────────────────────────────────┘    │
│                                                                 │
│  ┌───────────────────┐  ┌───────────────────────────────────┐   │
│  │    SCREENS        │  │           SERVICES                │   │
│  ├───────────────────┤  ├───────────────────────────────────┤   │
│  │ • LandingScreen   │  │ • GmailService                    │   │
│  │ • SignInScreen    │  │   - signIn() / signOut()          │   │
│  │ • SignUpScreen    │  │   - fetchLatest()                 │   │
│  │ • EmailListScreen │  │   - refresh()                     │   │
│  │ • EmailDetailScreen│ │                                   │   │
│  └───────────────────┘  │ • NotificationService             │   │
│                         │   - initialize()                  │   │
│  ┌───────────────────┐  │   - showNotification()            │   │
│  │    MODELS         │  └───────────────────────────────────┘   │
│  ├───────────────────┤                                          │
│  │ • EmailMessage    │  ┌───────────────────────────────────┐   │
│  │   - id            │  │         UTILITIES                 │   │
│  │   - subject       │  ├───────────────────────────────────┤   │
│  │   - fromName      │  │ • parseFromHeader()               │   │
│  │   - fromEmail     │  │ • parseMessageDate()              │   │
│  │   - snippet       │  │ • extractPlainText()              │   │
│  │   - receivedAt    │  │ • decodeBase64Url()               │   │
│  │   - bodyPlain     │  │ • buildModelInput()               │   │
│  │   - rawJson       │  └───────────────────────────────────┘   │
│  └───────────────────┘                                          │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

## Platform Support

```
                    ┌─────────────────┐
                    │   Flutter SDK   │
                    │    (^3.10.7)    │
                    └────────┬────────┘
                             │
      ┌──────────┬───────────┼───────────┬──────────┬──────────┐
      │          │           │           │          │          │
      ▼          ▼           ▼           ▼          ▼          ▼
┌─────────┐ ┌─────────┐ ┌─────────┐ ┌─────────┐ ┌────────┐ ┌────────┐
│ Android │ │   iOS   │ │  macOS  │ │ Windows │ │ Linux  │ │  Web   │
│ (Gradle)│ │ (Xcode) │ │ (Xcode) │ │ (CMake) │ │(CMake) │ │ (HTML) │
└─────────┘ └─────────┘ └─────────┘ └─────────┘ └────────┘ └────────┘
```

## Tech Stack

| Layer | Technology |
|-------|------------|
| Framework | Flutter (Dart) |
| UI Design | Material Design 3 |
| Typography | Google Fonts (Space Grotesk) |
| Authentication | Google Sign-In (OAuth 2.0) |
| Email API | Gmail API v1 (Read-Only) |
| Local Storage | SharedPreferences |
| Notifications | Flutter Local Notifications |
| HTTP Client | http package |

## Key Features

- **Gmail Integration**: Read-only access to inbox emails via Gmail API
- **ML Data Extraction**: Format emails as structured input for machine learning models
- **Real-time Sync**: Auto-refresh every 60 seconds with pull-to-refresh
- **Push Notifications**: Local notifications for new email arrivals
- **Cross-Platform**: Single codebase for 6 platforms
- **Privacy-First**: No backend server, all processing done locally

## Project Structure

```
billsense/
├── lib/
│   └── main.dart          # Application source code
├── android/               # Android platform code
├── ios/                   # iOS platform code
├── macos/                 # macOS platform code
├── windows/               # Windows platform code
├── linux/                 # Linux platform code
├── web/                   # Web platform code
├── test/                  # Unit & widget tests
├── pubspec.yaml           # Dependencies & project config
└── README.md              # This file
```

## Getting Started

### Prerequisites

- Flutter SDK (^3.10.7)
- Google Cloud Project with Gmail API enabled
- OAuth 2.0 credentials configured

### Installation

1. Clone the repository
2. Install dependencies:
   ```bash
   flutter pub get
   ```
3. Configure Google Sign-In credentials for your platform
4. Run the app:
   ```bash
   flutter run
   ```

## Security

- **Read-Only Access**: Application only requests `gmail.readonly` scope
- **No Credential Storage**: OAuth tokens managed by platform-native Google Sign-In
- **Local Processing**: No email data sent to external servers

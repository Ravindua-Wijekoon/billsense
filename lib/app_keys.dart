import 'package:flutter/material.dart';

// App-level navigation keys shared between main.dart, notification_banner_service.dart,
// and notifications_screen.dart.
//
// WHY callbacks instead of GlobalKey<MainShellState>:
// A typed GlobalKey would require services to import main.dart, but main.dart also
// imports those services — creating a circular dependency. Instead, _MainShellState
// registers these callbacks on mount and clears them on dispose. The behaviour is
// identical to calling mainShellKey.currentState?.switchToTab() but without the
// circular import. The untyped mainShellKey is still kept for any code that only
// needs the State identity (e.g. future platform-channel integrations).

/// Used as MaterialApp.scaffoldMessengerKey so the banner service can show
/// banners and snackbars from outside the widget tree.
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Untyped shell key — wired in MaterialApp > MainShell for identity tracking.
final mainShellKey = GlobalKey();

/// Registered by _MainShellState.initState(); switches the bottom-nav tab.
/// Cleared in dispose() to avoid stale references after sign-out.
void Function(int tabIndex)? onSwitchTab;

/// Registered by _MainShellState.initState(); handles subscription:{docId}
/// deep links by fetching the doc and pushing SubscriptionDetailScreen.
/// Cleared in dispose().
void Function(String docId)? onPushSubscriptionDetail;

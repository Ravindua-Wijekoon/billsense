import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'firebase_options.dart';
import 'services/sync_service.dart';

const kBgSyncTaskName = 'billsense.email.sync';
const kBgSyncUserIdKey = 'bg_sync_user_id';

/// Called by the OS in a separate isolate when the background task fires.
/// Must be a top-level function annotated with @pragma('vm:entry-point').
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();

      // This runs in a fresh isolate, so dotenv must be loaded here too —
      // the main isolate's load does not carry over. Non-fatal if missing.
      try {
        await dotenv.load(fileName: '.env');
      } catch (_) {}

      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );

      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString(kBgSyncUserIdKey);
      if (userId == null || userId.isEmpty) return true;

      // Use the cached Google account — no UI interaction needed.
      final googleSignIn = GoogleSignIn(
        scopes: ['https://www.googleapis.com/auth/gmail.readonly'],
        serverClientId:
            '933138532033-3bte4hungmig8s165jik6dckm7jfbf28.apps.googleusercontent.com',
      );
      final account = await googleSignIn.signInSilently();
      if (account == null) return true;

      // Re-auth Firebase if the session expired.
      try {
        if (FirebaseAuth.instance.currentUser == null) {
          final auth = await account.authentication;
          if (auth.idToken != null) {
            await FirebaseAuth.instance.signInWithCredential(
              GoogleAuthProvider.credential(
                idToken: auth.idToken,
                accessToken: auth.accessToken,
              ),
            );
          }
        }
      } catch (_) {}

      await SyncService().silentSync(account: account, userId: userId);
      return true;
    } catch (e) {
      print('[bg_sync] task failed: $e');
      return false;
    }
  });
}

/// Register (or replace) the periodic background sync task.
Future<void> registerBackgroundSync(String userId) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(kBgSyncUserIdKey, userId);

  await Workmanager().registerPeriodicTask(
    kBgSyncTaskName,
    kBgSyncTaskName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    backoffPolicy: BackoffPolicy.linear,
    backoffPolicyDelay: const Duration(minutes: 5),
  );
}

/// Cancel the background task (call on sign-out).
Future<void> cancelBackgroundSync() async {
  await Workmanager().cancelByUniqueName(kBgSyncTaskName);
  final prefs = await SharedPreferences.getInstance();
  await prefs.remove(kBgSyncUserIdKey);
}

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../main.dart' show HomePage;

/// Signs the user out of Supabase and returns to the landing page,
/// clearing the whole navigation stack so Back cannot re-enter the app.
Future<void> logout(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await Supabase.instance.client.auth.signOut();
  } catch (e) {
    messenger?.showSnackBar(
      const SnackBar(content: Text('Could not log out cleanly. Signed out locally.')),
    );
  }
  navigator.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const HomePage()),
    (route) => false,
  );
}

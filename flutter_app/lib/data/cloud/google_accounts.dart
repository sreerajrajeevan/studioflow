import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart' as google;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'push_service.dart' show firebaseOptionsFromEnvironment;

/// A Google account the person just picked, with the Firebase ID token
/// the StudioFlow server checks.
@immutable
class GoogleToken {
  const GoogleToken({
    required this.idToken,
    required this.email,
    this.name = '',
  });

  final String idToken;
  final String email;
  final String name;
}

class GoogleSignInException implements Exception {
  GoogleSignInException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Google sign-in for owners and team members.
abstract class GoogleAccounts {
  /// False when this build has no Firebase project.
  bool get available;

  /// Opens the Google account picker. Null when the person backs out.
  Future<GoogleToken?> pick();

  /// Forgets the Google account on this phone (the next [pick] asks again).
  Future<void> signOut();
}

/// Firebase Authentication with the Google provider. The account picker
/// uses Android Credential Manager.
class FirebaseGoogleAccounts implements GoogleAccounts {
  @override
  bool get available =>
      firebaseOptionsFromEnvironment() != null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  Future<FirebaseAuth> _auth() async {
    final options = firebaseOptionsFromEnvironment();
    if (options == null) {
      throw GoogleSignInException('Google sign-in isn’t set up in this build.');
    }
    if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
    return FirebaseAuth.instance;
  }

  static Future<void>? _initialization;
  static const _clientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '460722170267-h02avl76vh6njo6t15b6c79aaoceodah.apps.googleusercontent.com',
  );

  @override
  Future<GoogleToken?> pick() async {
    try {
      final auth = await _auth();
      final googleAuth = google.GoogleSignIn.instance;
      await (_initialization ??= googleAuth.initialize(
        serverClientId: _clientId,
      ));
      await googleAuth.signOut();
      final selected = await googleAuth.authenticate();
      final id = selected.authentication.idToken;
      if (id == null)
        throw GoogleSignInException('Google did not return an identity.');
      final result = await auth.signInWithCredential(
        GoogleAuthProvider.credential(idToken: id),
      );
      final user = result.user;
      final token = await user?.getIdToken();
      if (user == null || token == null) return null;
      return GoogleToken(
        idToken: token,
        email: user.email ?? '',
        name: user.displayName ?? '',
      );
    } on google.GoogleSignInException catch (e) {
      if (e.code == google.GoogleSignInExceptionCode.canceled) return null;
      throw GoogleSignInException(
        'Google sign-in failed (${e.code.name}). Check your connection and app version.',
      );
    } on FirebaseAuthException catch (e) {
      throw GoogleSignInException(_message(e));
    } on FirebaseException catch (e) {
      throw GoogleSignInException('Firebase unavailable (${e.code}).');
    }
  }

  @override
  Future<void> signOut() async {
    if (Firebase.apps.isEmpty) return;
    await FirebaseAuth.instance.signOut();
  }

  static String _message(FirebaseAuthException e) => switch (e.code) {
    'network-request-failed' =>
      'No internet connection. Connect and try again.',
    'operation-not-allowed' =>
      'Google sign-in is turned off for this studio app.',
    'app-not-authorized' || 'invalid-cert-hash' =>
      'This copy of the app isn’t registered for Google sign-in yet.',
    _ => e.message ?? 'Google sign-in failed (${e.code}).',
  };
}

/// Overridden with a fake in tests.
final googleAccountsProvider = Provider<GoogleAccounts>(
  (ref) => FirebaseGoogleAccounts(),
);

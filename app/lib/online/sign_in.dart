import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

import 'api.dart';

/// From server/signin/ids.env, through tools/build.sh. Not secret.
const _googleWeb = String.fromEnvironment('GOOGLE_WEB'), _googleIos = String.fromEnvironment('GOOGLE_IOS');

enum Way { google, apple }

/// Asks the phone for a token that tells our server who somebody is.
abstract interface class SignIn {
  /// What this phone offers. Empty while there are no ids: then a name is enough.
  List<Way> get ways;

  /// Null if the person changed their mind.
  Future<String?> ask(Way way);

  /// Browsers only let Google's own button ask. Its answers arrive here.
  Stream<String> get fromButton;

  /// The next [ask] offers every account again.
  Future<void> forget();
}

class PhoneSignIn implements SignIn {
  Future<void>? _ready;

  /// Once per start of the app, and not before somebody is about to sign in.
  Future<void> _google() => _ready ??= GoogleSignIn.instance
      .initialize(
        clientId: kIsWeb ? _googleWeb : (defaultTargetPlatform == TargetPlatform.iOS ? _googleIos : null),
        serverClientId: kIsWeb ? null : _googleWeb,
      )
      .onError<Object>((e, _) {
        _ready = null;
        throw e;
      });

  @override
  List<Way> get ways => switch (defaultTargetPlatform) {
        _ when _googleWeb == '' => const [],
        _ when kIsWeb => const [Way.google],
        TargetPlatform.android => const [Way.google],
        TargetPlatform.iOS => const [Way.apple, if (_googleIos != '') Way.google],
        _ => const [],
      };

  @override
  Future<String?> ask(Way way) async {
    try {
      switch (way) {
        case Way.google:
          await _google();
          return (await GoogleSignIn.instance.authenticate()).authentication.idToken;
        case Way.apple:
          // Neither a name nor an email address: the game needs none.
          return (await SignInWithApple.getAppleIDCredential(scopes: const [])).identityToken;
      }
    } on GoogleSignInException catch (e) {
      // Android says "canceled" as well when the app is not registered with Google.
      final really = e.code == GoogleSignInExceptionCode.canceled && !'${e.description}'.contains('reauth');
      if (really) return null;
      debugPrint('google: $e');
      throw Refused('google', 'google did not let you in. (${e.code.name})');
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) return null;
      debugPrint('apple: $e');
      // Mostly a phone without an Apple account. iOS has said so itself by then.
      if (e.code == AuthorizationErrorCode.unknown) {
        throw const Refused('apple', 'apple did not let you in. is this iphone signed in to apple, in settings?');
      }
      throw Refused('apple', 'apple did not let you in. (${e.code.name})');
    } on Exception catch (e) {
      debugPrint('$e');
      throw Refused(way.name, '${way.name} did not let you in. try again.');
    }
  }

  @override
  Stream<String> get fromButton async* {
    if (!kIsWeb || ways.isEmpty) return;
    await _google();
    await for (final e in GoogleSignIn.instance.authenticationEvents) {
      if (e case GoogleSignInAuthenticationEventSignIn(:final user)) {
        if (user.authentication.idToken case final token?) yield token;
      }
    }
  }

  @override
  Future<void> forget() async {
    if (!ways.contains(Way.google)) return;
    try {
      await _google();
      await GoogleSignIn.instance.signOut();
    } on Exception catch (e) {
      debugPrint('$e'); // then the same account is offered first next time
    }
  }
}

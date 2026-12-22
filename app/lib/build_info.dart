import 'package:flutter/foundation.dart';

const appBuild = String.fromEnvironment('BUILD', defaultValue: '0.2.0-dev');

/// The Mechanic Lab ships in debug builds and in playtest builds made with
/// `--dart-define=LAB=true`. A plain release build does not contain it.
const labEnabled = kDebugMode || bool.fromEnvironment('LAB');

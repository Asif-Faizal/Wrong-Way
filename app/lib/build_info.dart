import 'package:flutter/foundation.dart';

const appBuild = String.fromEnvironment('BUILD', defaultValue: '0.8.3-dev');

/// The Mechanic Lab ships in debug builds and in playtest builds made with
/// `--dart-define=LAB=true`. A plain release build does not contain it.
/// Raised with every build. The server can ask apps that are too old to update.
const appNumber = 18;

/// Where the multiplayer server is. Empty until there is one: then only lab
/// builds offer playing with friends, and ask for the address.
const defaultServer = String.fromEnvironment('SERVER');

const labEnabled = kDebugMode || bool.fromEnvironment('LAB');

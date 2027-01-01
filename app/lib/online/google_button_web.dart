import 'package:flutter/widgets.dart';
import 'package:google_sign_in_web/web_only.dart';

/// Drawn by Google. It may not be wider than 400.
Widget googleButton(double width) => renderButton(
    configuration: GSIButtonConfiguration(
        text: GSIButtonText.continueWith, size: GSIButtonSize.large, shape: GSIButtonShape.rectangular, minimumWidth: width.clamp(200, 400)));

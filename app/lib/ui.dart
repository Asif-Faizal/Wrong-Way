import 'package:material_ui/material_ui.dart';

const black = Color(0xFF000000);
const white = Color(0xFFFFFFFF);
const silver = Color(0xFF8C8C94);
const charcoal = Color(0xFF1A1A1D);

TextStyle display(double size) => TextStyle(
    fontFamily: 'Syne', fontSize: size, height: 1, color: white, fontWeight: FontWeight.w800, fontVariations: const [FontVariation('wght', 800)]);

final theme = ThemeData(
  brightness: Brightness.dark,
  scaffoldBackgroundColor: black,
  splashFactory: NoSplash.splashFactory,
  colorScheme: const ColorScheme.dark(
      primary: white, onPrimary: black, secondary: silver, surface: black, onSurface: white, outline: silver),
  fontFamily: 'Space Grotesk',
);

/// A cut, not a slide: screens replace each other like slides in a deck.
Route<T> cut<T>(Widget screen) => PageRouteBuilder<T>(
      pageBuilder: (_, _, _) => screen,
      transitionDuration: const Duration(milliseconds: 90),
      reverseTransitionDuration: const Duration(milliseconds: 90),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    );

/// A plain page: title, scrolling body, optional back button.
class BarePage extends StatelessWidget {
  const BarePage({super.key, required this.title, required this.children, this.big = false});

  final String title;
  final List<Widget> children;
  final bool big;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                children: [
                  if (Navigator.canPop(context))
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        alignment: Alignment.centerLeft,
                        tooltip: 'back',
                        icon: const Icon(Icons.arrow_back, color: white),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                    ),
                  SizedBox(height: big ? 72 : 8),
                  Text(title, style: display(big ? 64 : 30)),
                  const SizedBox(height: 20),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      );
}

enum Look { primary, normal, quiet }

class BlockButton extends StatelessWidget {
  const BlockButton(this.label, {super.key, this.onPressed, this.look = Look.normal, this.sub});

  final String label;
  final String? sub;
  final VoidCallback? onPressed;
  final Look look;

  @override
  Widget build(BuildContext context) {
    final solid = look == Look.primary;
    final ink = onPressed == null ? silver : (solid ? black : (look == Look.quiet ? silver : white));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size.fromHeight(54),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          backgroundColor: solid ? (onPressed == null ? charcoal : white) : black,
          foregroundColor: ink,
          shape: RoundedRectangleBorder(
              side: BorderSide(color: look == Look.normal ? white : (solid ? Colors.transparent : const Color(0xFF3A3A40)), width: look == Look.normal ? 2 : 1)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink)),
          if (sub != null) Text(sub!, style: TextStyle(fontSize: 14, color: ink)),
        ]),
      ),
    );
  }
}

class KeyValue extends StatelessWidget {
  const KeyValue(this.label, this.value, {super.key});
  final String label;
  final Widget value;

  KeyValue.text(this.label, String text, {super.key})
      : value = Text(text, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w700));

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 48),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: charcoal))),
        child: Row(children: [
          Text(label, style: const TextStyle(fontSize: 16)),
          const SizedBox(width: 16),
          Expanded(child: Align(alignment: Alignment.centerRight, child: value)),
        ]),
      );
}

class PlainSwitch extends StatelessWidget {
  const PlainSwitch(this.value, this.onChanged, {super.key});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Switch(
      value: value,
      activeThumbColor: black,
      activeTrackColor: white,
      inactiveThumbColor: silver,
      inactiveTrackColor: black,
      onChanged: onChanged);
}

/// Asks once more in place before doing something that cannot be undone.
class ConfirmButton extends StatefulWidget {
  const ConfirmButton(this.label, this.question, {super.key, required this.onConfirmed});
  final String label, question;
  final VoidCallback onConfirmed;

  @override
  State<ConfirmButton> createState() => _ConfirmButtonState();
}

class _ConfirmButtonState extends State<ConfirmButton> {
  bool _asking = false;

  @override
  Widget build(BuildContext context) =>
      BlockButton(_asking ? widget.question : widget.label, look: _asking ? Look.normal : Look.quiet, onPressed: () {
        if (_asking) widget.onConfirmed();
        setState(() => _asking = !_asking);
      });
}

class Dim extends StatelessWidget {
  const Dim(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: silver, fontSize: 14, height: 1.4));
}

/// minus / value / plus
class NumberStepper extends StatelessWidget {
  const NumberStepper({super.key, required this.text, this.onLess, this.onMore});
  final String text;
  final VoidCallback? onLess, onMore;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(tooltip: 'less', onPressed: onLess, icon: const Icon(Icons.remove, size: 20)),
        SizedBox(width: 60, child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700))),
        IconButton(tooltip: 'more', onPressed: onMore, icon: const Icon(Icons.add, size: 20)),
      ]);
}
